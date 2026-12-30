using Test
using AMDGPU
using GPUArrays
using LinearAlgebra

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

    @testset "copy between device arrays" begin
        x = AMDGPU.rand(Float32, 4, 16)
        y = AMDGPU.zeros(Float32, 4, 16)
        # arrays of bits unions hold their type tags in a second range of memory
        u = ROCArray(Union{Int32, Float32}[isodd(i) ? Int32(i) : Float32(i) for i in 1:16])
        v = ROCArray{Union{Int32, Float32}}(undef, 16)
        AMDGPU.synchronize()
        graph = AMDGPU.capture() do
            copyto!(y, x)
            copyto!(v, 9, u, 1, 8)
            copyto!(v, 1, u, 9, 8)
        end
        exec = AMDGPU.instantiate(graph)
        # a launch copies what the arrays hold then
        for _ in 1:2
            x .+= 1.0f0
            AMDGPU.launch(exec)
            @test Array(y) == Array(x)
        end
        w = circshift(Array(u), 8)
        @test Array(v) == w
        @test typeof.(Array(v)) == typeof.(w)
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

    @testset "handles of libraries used by a graph" begin
        n = 256
        A = UpperTriangular(ROCArray(Matrix(UpperTriangular(rand(Float32, n, n) + n * I))))
        B = ROCArray(rand(Float32, n, n))
        expected = Array(ldiv!(A, copy(B)))
        x = copy(B)
        AMDGPU.synchronize()
        task = @async begin
            ldiv!(A, x)     # creates the handle, which isn't possible during a capture
            AMDGPU.synchronize()
            AMDGPU.capture(() -> ldiv!(A, x))
        end
        exec = AMDGPU.instantiate(fetch(task))

        # the task that captured the graph is gone, but its handle isn't destroyed
        finalize(task)
        AMDGPU.reclaim()
        copyto!(x, B)
        AMDGPU.launch(exec)
        AMDGPU.synchronize()
        @test Array(x) ≈ expected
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

    @testset "exception thrown while capturing" begin
        z = AMDGPU.zeros(Float32, 16)
        z .+= 1.0f0    # compile the kernel outside of the capture
        AMDGPU.synchronize()
        # also with `throw_error=false`, which is about captures that were invalidated
        for throw_error in (true, false)
            @test_throws "thrown while capturing" AMDGPU.capture(; throw_error) do
                z .+= 1.0f0
                error("thrown while capturing")
            end
            # the capture has ended
            @test !AMDGPU.is_capturing()
            @test AMDGPU.HIP.active_captures[] == 0
        end
        @test all(==(1.0f0), Array(z))
    end

    @testset "capture inside a capture" begin
        z = AMDGPU.zeros(Float32, 16)
        z .+= 1.0f0    # compile the kernel outside of the capture
        AMDGPU.synchronize()
        inner = Ref{Any}(nothing)
        graph = AMDGPU.capture() do
            z .+= 1.0f0
            # the stream is capturing already. this fails, and leaves the outer capture alone
            inner[] = try
                AMDGPU.capture(() -> z .+= 1.0f0)
            catch err
                err
            end
            z .+= 1.0f0
        end
        @test inner[] isa AMDGPU.HIP.HIPError
        @test inner[].code == AMDGPU.HIP.hipErrorIllegalState
        @test !AMDGPU.is_capturing()
        @test AMDGPU.HIP.active_captures[] == 0
        AMDGPU.launch(AMDGPU.instantiate(graph))
        @test all(==(3.0f0), Array(z))
    end

    @testset "capture in a task that changes thread when it yields" begin
        # the test workers have a single thread, so the captures run in a process with two
        code = raw"""
        using AMDGPU

        # keep thread `tid` busy, so that a task that yields on it continues on another one
        function keep_busy(tid, seconds)
            t = Task(() -> (t0 = time(); while time() - t0 < seconds; end))
            t.sticky = true
            ccall(:jl_set_task_tid, Cint, (Any, Cint), t, tid - 1)
            return schedule(t)
        end

        # whether the task could be made to continue on another thread
        function changes_thread()
            tid = Threads.threadid()
            for _ in 1:10
                busy = keep_busy(tid, 0.02)
                yield()
                moved = Threads.threadid() != tid
                wait(busy)
                moved && return true
            end
            return false
        end

        function capture_yielding(flags)
            z = AMDGPU.zeros(Float32, 16)
            z .+= 1f0    # compile the kernel outside of the capture
            AMDGPU.synchronize()
            moved = false
            graph = AMDGPU.capture(; flags) do
                z .+= 1f0
                moved = changes_thread()
                z .+= 1f0
            end
            pinned = current_task().sticky
            capturing = AMDGPU.is_capturing()
            AMDGPU.launch(AMDGPU.instantiate(graph))
            return "moved=$moved pinned=$pinned capturing=$capturing z=$(sum(Array(z)) / 16)"
        end

        for mode in (:Global, :ThreadLocal, :Relaxed)
            flags = getfield(AMDGPU.HIP, Symbol(:hipStreamCaptureMode, mode))
            result = fetch(Threads.@spawn try
                capture_yielding(flags)
            catch err
                sprint(showerror, err)
            end)
            println(mode, ": ", result)
        end
        """
        cmd = `$(Base.julia_cmd()) --threads=2 --project=$(Base.active_project()) -e $code`
        @test readlines(cmd) == [
            # these captures have to end on the thread they began on: the task stays on it,
            # and is free to change thread again afterwards
            "Global: moved=false pinned=false capturing=false z=3.0",
            "ThreadLocal: moved=false pinned=false capturing=false z=3.0",
            # the control: a relaxed capture doesn't keep its task from changing thread
            "Relaxed: moved=true pinned=false capturing=false z=3.0",
        ]
    end
end
