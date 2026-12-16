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
        # in a function, so that none of the arrays stays rooted in the testset's frame
        @noinline function garbage()
            for _ in 1:16
                AMDGPU.zeros(Float32, 1024)
            end
        end
        # free what earlier tests left behind, so that the live bytes only change with
        # the arrays allocated below
        GC.gc(true)
        AMDGPU.synchronize()
        stats = AMDGPU.memory_stats()
        live = stats.live
        garbage()
        AMDGPU.synchronize()
        # the collection leaves the arrays' finalizers pending; enabling finalizers again
        # (as leaving the outermost lock does) runs them inside the capture
        GC.enable_finalizers(false)
        GC.gc(true)
        graph = AMDGPU.capture() do
            z .+= 1.0f0
            GC.enable_finalizers(true)
            z .+= 1.0f0
        end
        exec = AMDGPU.instantiate(graph)
        AMDGPU.launch(exec)
        AMDGPU.synchronize()
        @test all(==(2.0f0), Array(z))
        # the 16 deferred frees happen once the capture has ended. the live bytes only
        # drop when hipFreeAsync has succeeded
        timedwait(() -> stats.live <= live, 10.0)
        @test stats.live <= live
    end

    @testset "freeing memory allocated by an earlier capture" begin
        z = AMDGPU.zeros(Float32, 16)
        AMDGPU.synchronize()
        x = Ref{Any}()
        graph = AMDGPU.capture() do
            x[] = AMDGPU.ones(Float32, 16)
            z .+= x[]
        end
        # the allocation is part of the graph: the memory exists once the graph has run
        AMDGPU.launch(AMDGPU.instantiate(graph))
        AMDGPU.synchronize()
        stats = AMDGPU.memory_stats()
        live = stats.live
        graph = AMDGPU.capture() do
            AMDGPU.unsafe_free!(x[])
            z .+= 1.0f0
        end
        # freed after the capture, not into its graph
        @test stats.live <= live - 16 * sizeof(Float32)
        exec = AMDGPU.instantiate(graph)
        AMDGPU.launch(exec)
        AMDGPU.launch(exec)
        AMDGPU.synchronize()
        @test all(==(3.0f0), Array(z))
    end

    @testset "draining leaves what a release retires again" begin
        calls = Ref(0)
        again() = (calls[] += 1; calls[] < 100 && AMDGPU.retire!(again); nothing)
        AMDGPU.retire!(again)
        AMDGPU.drain_retired()
        @test calls[] == 1
        for _ in 1:100
            AMDGPU.drain_retired()
        end
        @test calls[] == 100
    end
end
