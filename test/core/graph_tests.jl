using Test
using AMDGPU
using GPUArrays

@testset "HIP Graphs" begin
    @testset "+1" begin
        f!(o) = o .+= one(eltype(o))

        z = AMDGPU.zeros(Int, 4, 4)
        graph = AMDGPU.@captured f!(z)
        @test sum(z) == 16

        AMDGPU.launch(graph)
        @test sum(z) == 16 * 2
        AMDGPU.launch(graph)
        @test sum(z) == 16 * 3
    end

    @testset "malloc/free" begin
        function f!(o)
            x = AMDGPU.ones(eltype(o), size(o))
            o .+= x .+ one(eltype(o))
            AMDGPU.unsafe_free!(x)
        end

        z = AMDGPU.zeros(Int, 4, 4)
        graph = AMDGPU.@captured f!(z)
        @test sum(z) == 32

        AMDGPU.launch(graph)
        @test sum(z) == 32 * 2
        AMDGPU.launch(graph)
        @test sum(z) == 32 * 3
    end

    @testset "only malloc + alloc cache" begin
        function f!(o)
            x = AMDGPU.ones(eltype(o), size(o))
            y = AMDGPU.ones(eltype(o), size(o))
            o .+= (x * y) .+ one(eltype(o))
        end

        z = AMDGPU.zeros(Int, 4, 4)
        cache = GPUArrays.AllocCache()
        # Pre-populate alloc cache, to avoid malloc calls during capture.
        GPUArrays.@cached cache f!(z)
        # Capture with alloc cache.
        graph = GPUArrays.@cached cache AMDGPU.@captured f!(z)
        @test sum(z) == length(z) * 5 * 2

        AMDGPU.launch(graph)
        @test sum(z) == length(z) * 5 * 3
        AMDGPU.launch(graph)
        @test sum(z) == length(z) * 5 * 4
    end

    @testset "Update graph" begin
        f1!(o) = o .+= one(eltype(o))
        f2!(o) = o .+= eltype(o)(2)

        z = AMDGPU.zeros(Int, 4, 4)
        graph = AMDGPU.@captured f1!(z)
        @test sum(z) == 16

        g_new = AMDGPU.capture() do
            f2!(z)
        end
        @test AMDGPU.update(graph, g_new)
        AMDGPU.launch(graph)
        @test sum(z) == 16 * 3
    end

    @testset "finalizers left pending by a collection run during a capture" begin
        z = AMDGPU.zeros(Float32, 1024)
        for _ in 1:16
            AMDGPU.zeros(Float32, 1024)
        end
        AMDGPU.synchronize()
        freed = AMDGPU.alloc_stats.free_count
        # the collection leaves the arrays' finalizers pending; enabling finalizers again
        # (as leaving the outermost lock does) runs them inside the capture
        GC.disable_finalizers()
        GC.gc(true)
        graph = AMDGPU.capture() do
            z .+= 1.0f0
            GC.enable_finalizers()
            z .+= 1.0f0
        end
        exec = AMDGPU.instantiate(graph)
        AMDGPU.launch(exec)
        AMDGPU.synchronize()
        @test all(==(2.0f0), Array(z))
        # the 16 deferred frees succeed once the capture has ended
        timedwait(() -> AMDGPU.alloc_stats.free_count - freed >= 16, 10.0)
        @test AMDGPU.alloc_stats.free_count - freed >= 16
    end
end
