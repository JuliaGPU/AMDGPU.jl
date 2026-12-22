mutable struct TaskLocalState
    device::HIPDevice
    context::HIPContext
    streams::Vector{Union{HIPStream,Nothing}}
end

function TaskLocalState(
    dev::HIPDevice = default_device(),
    ctx::HIPContext = HIPContext(dev),
)
    streams = Union{Nothing, HIPStream}[nothing for _ in 1:HIP.ndevices()]
    TaskLocalState(dev, ctx, streams)
end

function Base.getproperty(state::TaskLocalState, field::Symbol)
    if field == :stream # Helpers to return active stream.
        return stream(state)
    else
        return getfield(state, field)
    end
end

task_local_state()::Union{Nothing, TaskLocalState} =
    get(task_local_storage(), :AMDGPU, nothing)

task_local_state!(args...)::TaskLocalState =
    get!(() -> TaskLocalState(args...), task_local_storage(), :AMDGPU)

Base.copy(state::TaskLocalState) = TaskLocalState(
    state.device, state.context, copy(state.streams))

function Base.show(io::IO, state::TaskLocalState)
    println(io, "TaskLocalState:")
    println(io, "  Device: $(state.device)")
    println(io, "  HIP Context: $(state.context)")
    println(io, "  HIP Stream: $(state.stream)")
end

"""
    device()::HIPDevice

Get currently active device.
This device is used when launching kernels via `@roc`.
"""
device() = task_local_state!().device

"""
    device!(device::HIPDevice)
    device!(f::Function, device::HIPDevice)

Switch the calling task to `device`, and make it the [`default_device`](@ref),
so that tasks which have not used AMDGPU yet start on it too. Use
[`default_device!`](@ref) to change only the default.

With `f`, switch the calling task to `device` only while `f` runs.
This leaves the default device unchanged.
"""
function device!(dev::HIPDevice)
    default_device!(dev)

    ctx = HIPContext(dev)
    state = task_local_state()
    if state ≡ nothing
        task_local_state!(dev, ctx)
    else
        state.device = dev
        state.context = ctx
    end
    HIP.context!(ctx)
    return dev
end

device!(f::F, dev::HIPDevice) where {F<:Function} = context!(f, HIPContext(dev))

"""
    default_device()::HIPDevice

Device that a task starts on, the first time it uses AMDGPU.
This is the first device, until changed with [`default_device!`](@ref)
or [`device!`](@ref).
"""
default_device() = something(HIP.DEFAULT_DEVICE[], HIPDevice(1))

"""
    default_device!(device::HIPDevice)

Make `device` the one that tasks start on, the first time they use AMDGPU.
Unlike [`device!`](@ref), this does not switch the calling task, nor any
other task that already uses AMDGPU.
"""
function default_device!(dev::HIPDevice)
    HIP.DEFAULT_DEVICE[] = dev
    return dev
end

function stream(state::TaskLocalState)::HIPStream
    i = device_id(state.device)
    if state.streams[i] ≡ nothing
        state.streams[i] = HIP.task_stream(:normal)
    else
        state.streams[i]
    end
end

"""
    stream()::HIPStream

Get the HIP stream that should be used as the default one
for the currently executing task.

Each task gets its own stream, which may be handed to another task once the task has
finished and all work on the stream has completed. If you need a stream that outlives the
task, or that is never shared, create one with `HIPStream()` and activate it using
[`AMDGPU.stream!`](@ref).
"""
stream()::HIPStream = stream(task_local_state!())

"""
    stream!(s::HIPStream)

Change the default stream to be used **within the same Julia task**.
"""
function stream!(s::HIPStream)
    state = task_local_state!()
    state.streams[device_id(state.device)] = s
    return s
end

"""
    stream!(f::Base.Callable, stream::HIPStream)

Change the default stream to be used **within the same Julia task**,
execute `f` and revert to the original stream.

# Returns:

Return value of the function `f`.
"""
function stream!(f::Function, s::HIPStream)
    state = task_local_state!()
    idx = device_id(state.device)

    old_s = state.stream
    state.streams[idx] = s
    return try
        f()
    finally
        state.streams[idx] = old_s
    end
end

context() = task_local_state!().context

function context!(ctx::HIPContext)
    # Start from the default state, so that `context!(f, ctx)` has a context
    # to switch back to even on a task that had no state yet.
    state = task_local_state!()
    old_ctx = state.context
    if old_ctx != ctx
        HIP.context!(ctx)
        state.device = HIP.device()
        state.context = ctx
    end
    return old_ctx
end

function context!(f::Function, ctx::HIPContext)
    # GC runs finalizers on whichever task it interrupts, so switch only the
    # thread there and leave that task's state alone. `prepare_state` skips
    # finalizers, so the switch holds for the calls inside `f`.
    GC.in_finalizer() && return HIP.context!(f, ctx)
    old_ctx = context!(ctx)
    return try
        f()
    finally
        old_ctx != ctx && context!(old_ctx)
    end
end

priority() = task_local_state!().stream.priority

"""
    priority!(p::Symbol)

Change the priority of the default stream.
Accepted values are `:normal` (the default), `:low` and `:high`.
"""
function priority!(p::Symbol)
    state = task_local_state!()
    state.stream.priority == p && return p

    state.streams[device_id(state.device)] = HIP.task_stream(p)
    return p
end

"""
    priority!(f::Base.Callable, priority::Symbol)

Change the priority of default stream, execute `f` and
revert to the original priority.
Accepted values are `:normal` (the default), `:low` and `:high`.

# Returns:

Return value of the function `f`.
"""
function priority!(f::Function, p::Symbol)
    state = task_local_state!()
    idx = device_id(state.device)

    old_s = state.stream
    swap = p != old_s.priority
    swap && (state.streams[idx] = HIP.task_stream(p);)

    return try
        f()
    finally
        swap && (state.streams[idx] = old_s;)
    end
end

@inline function prepare_state(state = nothing)
    # Finalizers run on whichever task GC interrupted and pick their own context
    # with `context!(f, ctx)`, so leave that task's state and sticky error alone.
    GC.in_finalizer() && return
    isnothing(state) && (state = task_local_state!())
    HIP.clear_last_error() # Drain any sticky HIP error left by a prior kernel failure
    hip_ctx = Ref{HIP.hipCtx_t}()
    HIP.hipCtxGetCurrent(hip_ctx)
    state.context.context != hip_ctx[] &&
        HIP.context!(state.context)
    return
end
