"""
    instantiate(graph::HIPGraph)::HIPGraphExec

Instantiate captured graph making it executable with [`launch`](@ref).
"""
instantiate

"""
    capture(f::Function; flags = hipStreamCaptureModeGlobal, throw_error::Bool = true)::Union{Nothing, HIPGraph}

Capture given function `f` to a graph.
If successful, returns a captured graph that needs to be [`instantiate`](@ref)'d to obtain executable graph.

Unless `flags` is `hipStreamCaptureModeRelaxed`, a capture has to end on the thread it began on:
the task is kept on its thread while `f` runs.

An exception thrown by `f` ends the capture and is rethrown.
With `throw_error=false`, `nothing` is returned instead when the capture was invalidated (e.g. by JIT compilation).
"""
capture

# number of captures in progress, on any stream. while there are any, memory is only freed
# if the capture of the current task allocated it, and retired otherwise (see
# `AMDGPU.retire!`). starting a capture and freeing memory exclude each other with
# `capture_lock`, so that no capture starts between checking the counter and freeing.
const active_captures = Threads.Atomic{Int}(0)
const capture_lock = ReentrantLock()

# number of tasks that are purging caches, protected by `capture_lock`. that also excludes
# captures, but can take a while and calls into packages, so doesn't hold the lock.
const active_purges = Ref(0)

function begin_capture()
    while true
        Base.@lock capture_lock begin
            if active_purges[] == 0
                Threads.atomic_add!(active_captures, 1)
                return
            end
        end
        yield()
    end
end

# call `f`, which purges caches, unless a capture is in progress
function purging(f::F) where {F}
    Base.@lock capture_lock begin
        active_captures[] > 0 && return
        active_purges[] += 1
    end
    try
        f()
    finally
        Base.@lock capture_lock active_purges[] -= 1
    end
    return
end

mutable struct HIPGraph
    handle::hipGraph_t

    function HIPGraph(flags = hipStreamCaptureModeGlobal)
        handle_ref = Ref{hipGraph_t}()
        hipGraphCreate(handle_ref, flags)

        obj = new(handle_ref[])
        finalizer(obj) do obj
            hipGraphDestroy(obj)
        end
        return obj
    end

    global function capture(f::Function; flags = hipStreamCaptureModeGlobal, throw_error::Bool = true)::Union{Nothing, HIPGraph}
        stream = AMDGPU.stream()
        # every mode but the relaxed one ties the capture to the thread it begins on:
        # `hipStreamEndCapture` fails on another thread and leaves the stream capturing.
        # tasks change thread when they yield, so keep this one on its thread.
        task = current_task()
        sticky = task.sticky
        flags == hipStreamCaptureModeRelaxed || (task.sticky = true)
        begin_capture()
        gc_state = GC.enable(false)
        handle_ref = Ref{hipGraph_t}(C_NULL)
        st = try
            hipStreamBeginCapture(stream, flags)
            # the capture has begun: from here on it has to be ended, also when `f` throws
            try
                f()
            catch
                res = unchecked_hipStreamEndCapture(stream, handle_ref)
                # the capture may have produced a graph all the same
                handle_ref[] == C_NULL || unchecked_hipGraphDestroy(handle_ref[])
                res == hipErrorStreamCaptureInvalidated && !throw_error && return nothing
                rethrow()
            end
            unchecked_hipStreamEndCapture(stream, handle_ref)
        finally
            task.sticky = sticky
            Threads.atomic_sub!(active_captures, 1)
            GC.enable(gc_state)
            # free the memory that was retired during the capture
            AMDGPU.drain_retired()
        end

        if st == hipErrorStreamCaptureInvalidated && !throw_error
            return nothing
        elseif st != hipSuccess
            throw(HIPError(st))
        end

        obj = new(handle_ref[])
        finalizer(hipGraphDestroy, obj)
        return obj
    end
end

Base.unsafe_convert(::Type{hipGraph_t}, graph::HIPGraph) = graph.handle

mutable struct HIPGraphExec
    handle::hipGraphExec_t

    global function instantiate(graph::HIPGraph)
        handle_ref = Ref{hipGraphExec_t}()
        hipGraphInstantiateWithFlags(handle_ref, graph, 0)
        obj = new(handle_ref[])

        finalizer(obj) do obj
            hipGraphExecDestroy(obj)
        end
        return obj
    end
end

Base.unsafe_convert(::Type{hipGraphExec_t}, exec::HIPGraphExec) = exec.handle

"""
    launch(exec::HIPGraphExec, stream::HIPStream = AMDGPU.stream())

Launch executable graph on a given stream.
"""
function launch(exec::HIPGraphExec, stream::HIPStream = AMDGPU.stream())
    hipGraphLaunch(exec, stream)
end

"""
    update(exec::HIPGraphExec, graph::HIPGraph; throw_error::Bool = true)::Bool

Given executable graph, perform update with graph.
Return `true` if successful, `false` otherwise.

If `throw_error=false` allows avoiding throwing an exception if update was not successful.
"""
function update(exec::HIPGraphExec, graph::HIPGraph; throw_error::Bool = true)::Bool
    error_node = Ref{hipGraphNode_t}()
    update_res_ref = Ref{hipGraphExecUpdateResult}()
    hipGraphExecUpdate(exec, graph, error_node, update_res_ref)

    update_res = update_res_ref[]
    if update_res != hipGraphExecUpdateSuccess
        throw_error && error("Failed to update HIPGraphExec: `$(update_res)`.")
        return false
    end
    return true
end

function capture_status(stream::HIPStream)
    status_ref = Ref{hipStreamCaptureStatus}()
    id_ref = Ref{Culonglong}()
    hipStreamGetCaptureInfo(stream, status_ref, id_ref)
    status = status_ref[]
    return (; status, id=(status == hipStreamCaptureStatusActive) ? id_ref[] : nothing)
end

"""
    is_capturing(stream::HIPStream = AMDGPU.stream())::Bool

For a given `stream` check if capturing for a graph is performed.
"""
@inline function is_capturing(stream::HIPStream = AMDGPU.stream())::Bool
    status = Ref{hipStreamCaptureStatus}()
    hipStreamIsCapturing(stream, status)
    return status[] != hipStreamCaptureStatusNone
end

"""
    graph = AMDGPU.@captured begin
        # code to capture in a graph.
    end

Macro to capture a given expression in a graph & execute it.
Returns captured graph, that can be relaunched with [`launch`](@ref) or updated with [`update`](@ref).

If capture fails (e.g. due to JIT), attempts recovery, compilation and re-capture.
"""
macro captured(ex)
    quote
        executed = false
        GC.enable(false)
        graph = try
            capture(; throw_error=false) do
                $(esc(ex))
            end
        finally
            GC.enable(true)
        end

        if graph === nothing
            # If the capture failed, this may have been due to JIT compilation.
            # execute the body out of capture, and try capturing again.
            $(esc(ex))

            # Don't tolerate capture failures now so that the user will be informed.
            GC.enable(false)
            graph = try
                capture() do
                    $(esc(ex))
                end
            catch
                rethrow()
            finally
                GC.enable(true)
            end
            executed = true
        end

        exec = instantiate(graph)
        executed || launch(exec)
        exec
    end
end
