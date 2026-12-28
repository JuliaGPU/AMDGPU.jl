# caches of GPU resources that are emptied when memory runs out

@public Reclaimable, purge!, register_reclaimable!

"""
    AMDGPU.Reclaimable

A cache of GPU resources that can be released when memory runs out. Subtypes implement
[`AMDGPU.purge!`](@ref), and are registered using [`AMDGPU.register_reclaimable!`](@ref).
"""
abstract type Reclaimable end

"""
    AMDGPU.purge!(cache::Reclaimable)

Release the resources in `cache` that aren't in use, on all devices. Resources are also in use
when work that was submitted to the GPU still needs them, or a graph that was captured.

This is called when an allocation runs out of memory, and by [`AMDGPU.reclaim`](@ref). That
can happen on any task, while other tasks are using the cache, but not while a graph is being
captured. Methods should restore the active context if they change it, and not allocate GPU
memory or capture graphs. If a method throws an error, it is logged, and other caches are still
purged.
"""
function purge! end

struct RegisteredReclaimable
    cache::Reclaimable
    purge::Callback     # `purge!(cache)`
end
const reclaimables = RegisteredReclaimable[]
const reclaimables_lock = ReentrantLock()

"""
    AMDGPU.register_reclaimable!(cache::Reclaimable) -> cache

Call [`AMDGPU.purge!`](@ref) on `cache` when memory runs out. Registering the same cache again
has no effect. The cache is kept alive until the process exits.

Packages should call this from their `__init__` function, as registrations are not saved when
precompiling.
"""
function register_reclaimable!(cache::Reclaimable)
    Base.@lock reclaimables_lock begin
        any(entry -> entry.cache === cache, reclaimables) ||
            push!(reclaimables, RegisteredReclaimable(cache, Callback(() -> purge!(cache))))
    end
    return cache
end

purge_reclaimables!() = HIP.purging() do
    # purging can take a while, and may reclaim memory itself, so don't hold the lock
    entries = Base.@lock reclaimables_lock copy(reclaimables)
    for entry in entries
        try
            entry.purge()
        catch err
            @error "Failed to purge a cache" type=typeof(entry.cache) exception=(err, catch_backtrace())
        end
    end
end
