using Test
using AMDGPU
using AMDGPU: HIP

@testset "Memory pool" begin
    dev = AMDGPU.device()

    @testset "HIPMemoryPool with default keywords" begin
        pool = HIP.HIPMemoryPool(dev)
        @test pool.handle != C_NULL
        HIP.hipMemPoolDestroy(pool)
    end

    @testset "Exportable (IPC-capable) device memory" begin
        if AMDGPU.memory_pool_handle_type() == "posix_fd"
            @test AMDGPU.memory_pool_exportable(dev)
            x = AMDGPU.zeros(UInt8, 1 << 20)
            handle = Ref{HIP.hipIpcMemHandle_t}()
            @test (HIP.hipIpcGetMemHandle(handle, pointer(x)); true)
            AMDGPU.unsafe_free!(x)
        else
            @test !AMDGPU.memory_pool_exportable(dev)
        end
    end

    @testset "memory_pool_handle_type! argument check" begin
        @test_throws ArgumentError AMDGPU.memory_pool_handle_type!("cuda_ipc")
    end
end

struct TestCache <: AMDGPU.Reclaimable
    idle::Vector{ROCVector{UInt8}}
    purged::Base.RefValue{Int}
end
TestCache() = TestCache([], Ref(0))
function AMDGPU.purge!(cache::TestCache)
    cache.purged[] += 1
    foreach(AMDGPU.unsafe_free!, splice!(cache.idle, eachindex(cache.idle)))
end

# a cache that calls a function when it's purged
struct HookCache <: AMDGPU.Reclaimable
    f::Base.RefValue{Any}
end
AMDGPU.purge!(cache::HookCache) = cache.f[]()

@testset "Reclaimable caches" begin
    cache = TestCache()
    @test AMDGPU.register_reclaimable!(cache) === cache
    AMDGPU.register_reclaimable!(cache)
    AMDGPU.reclaim()
    @test cache.purged[] == 1

    # memory that a cache releases is returned by the pool
    push!(cache.idle, ROCVector{UInt8}(undef, 32 << 20))
    AMDGPU.synchronize()
    @test AMDGPU.reclaim() >= 32 << 20
    @test isempty(cache.idle)

    # allocations that fail are retried after purging
    purged = cache.purged[]
    attempts = AMDGPU.Mem.alloc_or_retry!(==(0); stream=AMDGPU.stream()) do
        cache.purged[] - purged
    end
    @test attempts == 1

    # nothing is purged during a capture
    purged = cache.purged[]
    z = AMDGPU.zeros(Float32, 4)
    z .+= 1
    AMDGPU.synchronize()
    AMDGPU.capture() do
        AMDGPU.purge_reclaimables!()
        z .+= 1
    end
    @test cache.purged[] == purged

    # ... and captures wait for caches that are being purged
    hook = AMDGPU.register_reclaimable!(HookCache(Ref{Any}()))
    purging, finish = Base.Event(), Base.Event()
    hook.f[] = () -> (notify(purging); wait(finish))
    reclaimer = @async AMDGPU.reclaim()
    wait(purging)
    started, captured = Base.Event(), Ref(false)
    capturer = @async (notify(started); AMDGPU.capture(() -> (captured[] = true)))
    try
        wait(started)
        foreach(_ -> yield(), 1:100)
        @test !captured[]
    finally
        notify(finish)
    end
    wait(reclaimer)
    wait(capturer)
    @test captured[]

    # a cache that fails doesn't keep others from being purged
    last_cache = AMDGPU.register_reclaimable!(TestCache())
    hook.f[] = () -> error("purging failed")
    @test_logs (:error, r"Failed to purge a cache") match_mode=:any AMDGPU.reclaim()
    @test last_cache.purged[] == 1
    hook.f[] = Returns(nothing)
end
