"""
    info()

Returns a tuple of two integers, indicating respectively the free and total
amount of memory (in bytes) available for allocation on the device.
"""
function info()
    free_ref = Ref{Csize_t}()
    total_ref = Ref{Csize_t}()
    HIP.hipMemGetInfo(free_ref, total_ref)
    return convert(Int, free_ref[]), convert(Int, total_ref[])
end

"""
    free()

Returns the free amount of memory (in bytes),
available for allocation on the device.
"""
free() = info()[1]

"""
    total()

Returns the total amount of memory (in bytes),
available for allocation on the device.
"""
total() = info()[2]

"""
    used()

Returns the used amount of memory (in bytes), allocated on the device.
"""
used() = total() - free()

function parse_memory_limit(limit_str::String)::UInt64
    limit_str == "none" && return typemax(UInt64)

    units = ("%", "MiB", "GiB")

    value, unit = split(limit_str) # TODO check length 2 before split
    unit in units || throw(ArgumentError("""
    Memory limit must be specified in `$units` units, but `$unit` was given.
    """))

    total_memory = total()
    limit = if unit == "%"
        v = parse(Int, value)
        0 < v ≤ 100 || throw(ArgumentError("""
        Invalid percentage value for memory limit `$v`.
        Must be in (0, 100] range or 'none'.
        """))
        floor(UInt64, total_memory * (v / 100))
    else
        scale = unit == "MiB" ? (1024^2) : (1024^3)
        parse(UInt64, value) * scale
    end

    limit > total_memory && throw(ArgumentError("""
    Memory limit `$(Base.format_bytes(limit))` is bigger than the actual memory `$(Base.format_bytes(total_memory))`.
    Set to `none` to disable memory limit.
    """))
    return limit
end

"""
Set a hard limit for total GPU memory allocations.
"""
hard_memory_limit!(limit::String) =
    @set_preferences!("hard_memory_limit" => limit)

soft_memory_limit!(limit::String) =
    @set_preferences!("soft_memory_limit" => limit)

const HARD_MEMORY_LIMIT = Ref{Union{Nothing, UInt64}}(nothing)
function hard_memory_limit()
    hard_limit = HARD_MEMORY_LIMIT[]
    hard_limit ≢ nothing && return hard_limit

    hard_limit = parse_memory_limit(
        @load_preference("hard_memory_limit", "none"))

    @debug "Setting hard memory limit: $(Base.format_bytes(hard_limit))"
    HARD_MEMORY_LIMIT[] = hard_limit
end

const SOFT_MEMORY_LIMIT = Ref{Union{Nothing, UInt64}}(nothing)
function soft_memory_limit()
    soft_limit = SOFT_MEMORY_LIMIT[]
    soft_limit ≢ nothing && return soft_limit

    soft_limit = parse_memory_limit(
        @load_preference("soft_memory_limit", "none"))

    @debug "Setting soft memory limit: $(Base.format_bytes(soft_limit))"
    SOFT_MEMORY_LIMIT[] = soft_limit
end

"""
    memory_pool_handle_type!(type::String)

Set the export handle type of the memory pools from which device memory (`ROCArray`s) is allocated:

- `"posix_fd"` (default on Linux): the pools are created with `hipMemHandleTypePosixFileDescriptor` and are
  IPC-capable, i.e. their memory can be shared with other processes via `hipIpcGetMemHandle`, as GPU-aware MPI
  implementations do when `ROCArray`s are passed to MPI.
- `"none"` (default on Windows): the pools are created without export handle type. On ROCm 7.1 and later, their memory
  is backed by a virtual-memory heap that cannot be exported.

The setting is persisted via Preferences.jl and takes effect in new Julia sessions.
See also [`AMDGPU.memory_pool_exportable`](@ref).
"""
function memory_pool_handle_type!(type::String)
    type in ("posix_fd", "none") || throw(ArgumentError(
        "Invalid memory pool handle type `$type`. Valid values are \"posix_fd\" and \"none\"."))
    @set_preferences!("memory_pool_handle_type" => type)
end

memory_pool_handle_type()::String = @load_preference(
    "memory_pool_handle_type", Sys.iswindows() ? "none" : "posix_fd")

"""
    memory_pool_exportable(dev::HIPDevice = AMDGPU.device())::Bool

Whether device memory (`ROCArray`s) on `dev` is allocated from an exportable (IPC-capable) memory pool, i.e. whether it
can be passed to GPU-aware MPI. This is the case with the default [`AMDGPU.memory_pool_handle_type!`](@ref) setting,
unless the exportable pool could not be created on the platform.
"""
function memory_pool_exportable(dev::HIPDevice = AMDGPU.device())
    Mem.pool_create(dev)
    Base.@lock Mem.MEMORY_POOLS.lock Mem.MEMORY_POOLS_EXPORTABLE[HIP.device_id(dev)]
end


## allocation statistics

mutable struct AllocStats
    Base.@atomic alloc_count::Int
    Base.@atomic alloc_bytes::Int

    Base.@atomic free_count::Int
    Base.@atomic free_bytes::Int

    Base.@atomic total_time::Float64
end

AllocStats() = AllocStats(0, 0, 0, 0, 0.0)

Base.copy(s::AllocStats) =
    AllocStats(s.alloc_count, s.alloc_bytes,
               s.free_count, s.free_bytes, s.total_time)

Base.:(-)(a::AllocStats, b::AllocStats) = (;
    alloc_count = a.alloc_count - b.alloc_count,
    alloc_bytes = a.alloc_bytes - b.alloc_bytes,
    free_count  = a.free_count  - b.free_count,
    free_bytes  = a.free_bytes  - b.free_bytes,
    total_time  = a.total_time  - b.total_time)

const alloc_stats = AllocStats()


## memory accounting

mutable struct MemoryStats
    # Maximum size of the heap.
    # Estimated during `maybe_collect` stage.
    Base.@atomic size::Int
    Base.@atomic last_updated::Float64

    # Live bytes.
    Base.@atomic live::Int

    # Last `maybe_collect` update.
    Base.@atomic last_time::Float64
    # Amount of time last GC call took.
    Base.@atomic last_gc_time::Float64
    # Amount of freed memory during last `maybe_collect`.
    Base.@atomic last_freed::Int
end

MemoryStats() = MemoryStats(0, 0.0, 0, 0.0, 0.0, 0)

const MEMORY_STATS = AMDGPU.LockedObject(Dict{Int, MemoryStats}())

function memory_stats(dev::HIPDevice = AMDGPU.device())
    ms = MEMORY_STATS.payload
    did = HIP.device_id(dev)

    stats = get(ms, did, nothing)
    stats ≡ nothing || return stats

    Base.@lock MEMORY_STATS.lock begin
        get!(() -> MemoryStats(), ms, did)
    end
end

function account!(stats::MemoryStats, bytes::Integer)
    Base.@atomic stats.live += bytes
end

const EAGER_GC::Ref{Bool} = Ref{Bool}(@load_preference("eager_gc", true))

function eager_gc!(flag::Bool)
    global EAGER_GC[] = flag
    @set_preferences!("eager_gc" => flag)
end

function maybe_collect(; blocking::Bool = false)
    EAGER_GC[] || return

    stats = memory_stats()
    current_time = time()

    if current_time - stats.last_updated > 10
        # Use hard memory limit if set.
        max_size = hard_memory_limit()
        # Otherwise estimate from current usage.
        if max_size == typemax(UInt64)
            dev = device()
            pool = Mem.pool_create(dev)
            free_mem = try
                free()
            catch e
                if e isa HIPError
                    @warn "Failed to query amount of `free()` memory. Disabling eager GC."
                    EAGER_GC[] = false
                    return
                else
                    rethrow(e)
                end
            end
            max_size = free_mem + stats.live +
                (HIP.reserved_memory(pool) - HIP.used_memory(pool))
        end

        Base.@atomic stats.size = max_size
        Base.@atomic stats.last_updated = current_time
    end

    # Check if we are under memory pressure.
    pressure = stats.live / stats.size
    min_pressure = blocking ? 0.5 : 0.75
    pressure < min_pressure && return

    # TODO take allocations into account
    #   if pressure is high but we didn't allocate - don't collect
    #   otherwise try hard

    # Check that we don't collect too often.
    gc_rate = stats.last_gc_time / (current_time - stats.last_time)
    # Tolerate 5% GC time.
    max_gc_rate = 0.05
    # If freed a lot of memory last time, double max GC rate.
    (stats.last_freed > 0.1 * stats.size) && (max_gc_rate *= 2;)
    # Be more aggressive if we are going to block.
    blocking && (max_gc_rate *= 2;)

    # And even more if the pressure is high.
    pressure > 0.9 && (max_gc_rate *= 2;)
    pressure > 0.95 && (max_gc_rate *= 2;)
    gc_rate > max_gc_rate && return

    Base.@atomic stats.last_time = current_time

    # Call the GC.
    pre_gc_live = stats.live
    gc_time = Base.@elapsed GC.gc(false)
    # the collection only retired the memory
    drain_retired()
    post_gc_live = stats.live

    # Update stats.
    freed = pre_gc_live - post_gc_live
    Base.@atomic stats.last_freed = freed
    Base.@atomic stats.last_gc_time = 0.75 * stats.last_gc_time + 0.25 * gc_time
    return
end


## pool activity tracking

const POOL_STATUS = AMDGPU.LockedObject(Dict{Int, Ref{Bool}}())

function pool_mark(dev::HIPDevice)
    ps = POOL_STATUS.payload
    did = HIP.device_id(dev)
    status = get(ps, did, nothing)
    status === nothing && return nothing
    return status[]
end

function pool_mark!(dev::HIPDevice, val::Bool)
    ps = POOL_STATUS.payload
    did = HIP.device_id(dev)
    box = get(ps, did, nothing)
    if box === nothing
        Base.@lock POOL_STATUS.lock begin
            box = get!(ps, did) do
                Ref{Bool}(val)
            end
        end
    end
    box[] = val
    return
end


## reclaim hooks

"""
    reclaim_hooks

A list of callables that are invoked when memory needs to be reclaimed.
Downstream packages can push functions into this list to free cached resources
(e.g., workspace buffers, FFT plans, etc.) when GPU memory is scarce.
"""
const reclaim_hooks = Any[]


## pool cleanup

const _pool_cleanup_task = Ref{Task}()

function pool_cleanup()
    idle_counters = Dict{Int, Int}()
    while true
        try
            sleep(60)
        catch ex
            if ex isa EOFError
                break
            else
                rethrow()
            end
        end

        for dev in HIP.devices()
            did = HIP.device_id(dev)
            status = pool_mark(dev)
            status === nothing && continue

            if status
                idle_counters[did] = 0
            else
                idle_counters[did] = get(idle_counters, did, 0) + 1
            end
            pool_mark!(dev, false)

            if get(idle_counters, did, 0) >= 5
                # `reclaim` trims the pool of the task-local device.
                AMDGPU.device!(dev) do
                    reclaim()
                end
            end
        end
    end
end


## reclaim

"""
    reclaim([sz=typemax(Int)])

Reclaims `sz` bytes of cached memory. Use this to free GPU memory before
calling into functionality that does not use the memory pool. Returns the
number of bytes actually reclaimed.
"""
function reclaim(sz::Int=typemax(Int))
    dev = AMDGPU.device()
    for hook in reclaim_hooks
        hook()
    end
    drain_retired()
    HIP.device_synchronize()
    pool = Mem.pool_create(dev)
    before = HIP.reserved_memory(pool)
    HIP.trim(pool)
    after = HIP.reserved_memory(pool)
    return Int(before - after)
end


## pool status & queries

"""
    used_memory()

Returns the amount of memory from the HIP memory pool that is currently
in use by the application.
"""
function used_memory()
    pool = Mem.pool_create(AMDGPU.device())
    Int(HIP.used_memory(pool))
end

"""
    cached_memory()

Returns the amount of backing memory currently allocated (reserved) for the
HIP memory pool.
"""
function cached_memory()
    pool = Mem.pool_create(AMDGPU.device())
    Int(HIP.reserved_memory(pool))
end

"""
    pool_status([io=stdout])

Report to `io` on the memory status of the current GPU and the active memory pool.
"""
function pool_status(io::IO=stdout)
    free_bytes, total_bytes = info()
    used_bytes = total_bytes - free_bytes
    used_ratio = used_bytes / total_bytes
    @printf(io, "Effective GPU memory usage: %.2f%% (%s/%s)\n",
            100*used_ratio, Base.format_bytes(used_bytes),
            Base.format_bytes(total_bytes))

    pool = Mem.pool_create(AMDGPU.device())
    pool_used = HIP.used_memory(pool)
    pool_reserved = HIP.reserved_memory(pool)
    @printf(io, "Memory pool usage: %s (%s reserved)\n",
            Base.format_bytes(pool_used),
            Base.format_bytes(pool_reserved))

    hard_limit = hard_memory_limit()
    soft_limit = soft_memory_limit()
    if hard_limit != typemax(UInt64) || soft_limit != typemax(UInt64)
        print(io, "Memory limit: ")
        parts = String[]
        if soft_limit != typemax(UInt64)
            push!(parts, "soft = $(Base.format_bytes(soft_limit))")
        end
        if hard_limit != typemax(UInt64)
            push!(parts, "hard = $(Base.format_bytes(hard_limit))")
        end
        println(io, join(parts, ", "))
    end
end


mutable struct Managed{M}
    const mem::M
    const lock::ReentrantLock
    # which stream is currently using the memory, and the generation of that stream
    stream::HIPStream
    generation::Int
    dirty::Bool
    # id of the graph capture that allocated the memory, if any
    capture_id::Union{Nothing, Culonglong}
    synchronizing::Bool

    function Managed(mem; stream=AMDGPU.stream(), dirty=true, capture_id=nothing)
        new{typeof(mem)}(mem, ReentrantLock(), stream, HIP.generation(stream),
                         dirty, capture_id, true)
    end
end

# if the stream has been handed to another task since it last used the memory, that work
# has finished, and waiting for the stream would only wait for the new task's work.
recycled(m::Managed) = m.generation != HIP.generation(m.stream)

function synchronize(m::Managed)
    Base.@lock m.lock begin
        m.dirty || return
        if recycled(m)
            # the work has finished, but may have raised an exception
            throw_if_exception(m.stream.device)
        else
            synchronize(m.stream)
        end
        m.dirty = false
        return
    end
end

Base.sizeof(m::Managed) = sizeof(m.mem)

function take_ownership!(managed::Managed; stream::HIPStream=AMDGPU.stream())
    # TODO handle stream capture

    # TODO handle access on another device
    # if M == Mem.HIPBuffer && managed.mem.ctx != tls.ctx
    #     # Enable peer-to-peer access.
    # end

    if managed.stream != stream
        managed.synchronizing && synchronize(managed)
        managed.stream = stream
    end
    managed.generation = HIP.generation(managed.stream)

    managed.dirty = true
    return managed
end

# Fast-path ownership transfer for the kernel-launch path
@inline function take_ownership_fast!(managed::Managed, stream::HIPStream)
    (managed.stream === stream && managed.dirty &&
     managed.generation == HIP.generation(stream)) && return
    Base.@lock managed.lock take_ownership!(managed; stream)
    return
end

function lock_managed(managed::AbstractVector{<:Managed})
    locked = unique(managed)
    sort!(locked; by=m -> objectid(m.lock))
    foreach(m -> lock(m.lock), locked)
    return locked
end

function unlock_managed(locked::AbstractVector{<:Managed})
    foreach(m -> unlock(m.lock), Iterators.reverse(locked))
    return
end

function with_managed(f::F, managed::AbstractVector{<:Managed};
                      stream::HIPStream=AMDGPU.stream()) where {F}
    locked = lock_managed(managed)
    try
        foreach(m -> take_ownership!(m; stream), locked)
        return f()
    finally
        unlock_managed(locked)
    end
end

function Base.convert(::Type{Ptr{T}}, managed::Managed{M}) where {T, M}
    Base.@lock managed.lock begin
        take_ownership!(managed)
        # TODO introduce HIPPtr to differentiate
        if M <: Mem.HIPBuffer
            convert(Ptr{T}, managed.mem)
        else
            convert(Ptr{T}, managed.mem.dev_ptr)
        end
    end
end

# TODO workaround until we have HIPPtr
function Base.convert(::Type{Mem.AbstractAMDBuffer}, managed::Managed{M}) where M
    Base.@lock managed.lock begin
        take_ownership!(managed)
        return managed.mem
    end
end

## retired memory
#
# memory can't be freed on a stream that is capturing a graph, unless that capture allocated
# it: HIP either rejects the free or records it into the graph (#1123). finalizers can't
# rule out a capture: they run on whichever thread triggers a collection or leaves its
# outermost lock, also in the middle of a capture, and can't wait for `HIP.capture_lock`.
# so finalizers, and frees while a capture is active, only push onto a lock-free list, and
# regular tasks free what is on it while no stream is capturing (see `drain_retired`).

mutable struct Retired
    const release::Any
    next::Union{Nothing, Retired}
end

mutable struct RetiredList
    Base.@atomic head::Union{Nothing, Retired}
end

const retired = RetiredList(nothing)

# can be called from a finalizer: takes no lock, doesn't switch tasks or call into HIP.
# `release()` is called later on, by a regular task, while no stream is capturing.
function retire!(release)
    node = Retired(release, nothing)
    head = Base.@atomic :monotonic retired.head
    while true
        node.next = head
        head, ok = Base.@atomicreplace :release :monotonic retired.head head => node
        ok && return
    end
end

# release what has been retired, unless a capture is active. called when a capture ends,
# when allocating, and after collecting garbage to free memory.
function drain_retired()
    isnothing(Base.@atomic :monotonic retired.head) && return
    (GC.in_finalizer() || HIP.active_captures[] > 0) && return
    Base.@lock HIP.capture_lock begin
        HIP.active_captures[] > 0 && return
        while true
            node = Base.@atomic :acquire retired.head
            isnothing(node) && break
            # only the holder of the lock removes nodes, so `node.next` is the new head
            # unless a node was pushed in the meantime
            _, ok = Base.@atomicreplace :release :monotonic retired.head node => node.next
            ok && node.release()
        end
    end
    return
end

function pool_alloc(::Type{B}, bytesize) where B
    drain_retired()
    maybe_collect()
    time = Base.@elapsed begin
        s = AMDGPU.stream()
        managed = Managed(B(bytesize; stream=s); stream=s,
                          capture_id=HIP.capture_status(s).id)
    end

    Base.@atomic alloc_stats.alloc_count += 1
    Base.@atomic alloc_stats.alloc_bytes += bytesize
    Base.@atomic alloc_stats.total_time += time

    pool_mark!(AMDGPU.device(), true)

    if isinteractive() && !isassigned(_pool_cleanup_task)
        _pool_cleanup_task[] = errormonitor(Threads.@spawn pool_cleanup())
    end

    return managed
end

function pool_free(managed::Managed{M}) where M
    iszero(sizeof(managed.mem)) && return

    if GC.in_finalizer()
        retire!(() -> pool_release(managed))
    elseif allocated_by_current_capture(managed)
        # freed into the graph, like it was allocated
        pool_release(managed)
    else
        # a capture can't start between the check and the free
        Base.@lock HIP.capture_lock begin
            if HIP.active_captures[] > 0
                retire!(() -> pool_release(managed))
            else
                pool_release(managed)
            end
        end
    end
    return
end

# whether the current task is capturing its stream, and that capture allocated the memory
function allocated_by_current_capture(managed::Managed)
    isnothing(managed.capture_id) && return false
    HIP.active_captures[] > 0 || return false
    stream = AMDGPU.stream()
    return managed.stream === stream && !recycled(managed) &&
        HIP.capture_status(stream).id == managed.capture_id
end

function pool_release(managed::Managed)
    sz = Int(sizeof(managed.mem))
    try
        time = Base.@elapsed Base.@lock managed.lock begin
            _pool_free(managed)
        end
        Base.@atomic alloc_stats.free_count += 1
        Base.@atomic alloc_stats.free_bytes += sz
        Base.@atomic alloc_stats.total_time += time
    catch ex
        Base.showerror_nostdio(ex,
            "WARNING: Error while freeing $(Base.format_bytes(sz)) of GPU memory")
        Base.show_backtrace(Core.stdout, catch_backtrace())
        Core.println()
    end
    return
end

function _pool_free(managed::Managed)
    buf = managed.mem
    AMDGPU.context!(() -> Mem.free(buf; stream=free_stream(managed)), buf.ctx)
end

function free_stream(managed::Managed)
    if !HIP.isvalid(managed.stream)
        return AMDGPU.default_stream()
    elseif recycled(managed)
        # the stream now belongs to another task, and its work on the memory has finished
        return AMDGPU.stream()
    else
        return managed.stream
    end
end
