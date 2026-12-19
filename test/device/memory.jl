using Test
using AMDGPU
using AMDGPU: Device, ROCArray, @roc, @ROCStaticLocalArray, @ROCDynamicLocalArray
using AMDGPU.Device: workitemIdx, workgroupIdx, workgroupDim
using StaticArrays: MVector

@testset "Memory: Static" begin
    @testset "Fixed-size Allocation" begin
        function memory_static_kernel(A, B, C)
            idx = workitemIdx().x

            # Local
            dims = 8
            arr_local = @ROCStaticLocalArray(eltype(C), dims)
            C[idx] = arr_local[idx]
            arr_local[idx] = A[idx]
            B[idx] = arr_local[idx]

            # Private
            #= TODO
            ptr_private = alloc_special(Val(:private), Float32, Val(AS.Private), Val(1))
            unsafe_store!(ptr_private, a[3])
            b[3] = unsafe_load(ptr_private)
            =#

            nothing
        end

        RA = ROCArray(ones(Float32, 8))
        RB = ROCArray(zeros(Float32, 8))
        RC = ROCArray(ones(Float32, 8))

        @roc groupsize=8 memory_static_kernel(RA, RB, RC)
        @test Array(RA) ≈ Array(RB)
        # Test zero-initialization
        @test all(iszero, Array(RC))
    end

    @testset "Dynamic-size Local Allocation" begin
        function dynamic_localmem_kernel(A, C)
            B = @ROCDynamicLocalArray(eltype(C), length(A))
            for i in 1:length(A)
                @inbounds C[i] = B[i]
                @inbounds B[i] = A[i] + 1f0
            end
            for i in 1:length(A)
                @inbounds A[i] = B[i]
            end
        end

        N = 2^10
        A = rand(Float32, N)
        RA = ROCArray(A)
        RC = ROCArray(ones(Float32, N))

        shmem = N * sizeof(Float32)
        @roc shmem=shmem dynamic_localmem_kernel(RA, RC)

        @test Array(RA) ≈ A .+ 1f0
        # Test zero-initialization
        @test all(iszero, Array(RC))
    end

    @testset "Dynamic-size Local Allocation, unsigned length" begin
        # `workgroupDim().x` is a `UInt32`
        function dynamic_localmem_unsigned_kernel(A)
            i = workitemIdx().x
            B = @ROCDynamicLocalArray(eltype(A), workgroupDim().x, false)
            @inbounds B[i] = A[i]
            sync_workgroup()
            @inbounds A[i] = B[length(B) - i + 1]
            return
        end

        N = 64
        A = rand(Float32, N)
        RA = ROCArray(A)
        @roc groupsize=N shmem=N * sizeof(Float32) dynamic_localmem_unsigned_kernel(RA)
        @test Array(RA) == reverse(A)
    end
end

struct ScratchArrays
    a::MVector{4,Float32}
    b::MVector{4,Float32}
    c::MVector{4,Float32}
end
@noinline scratch_sum(s::ScratchArrays, i::Int) = @inbounds s.a[i] + s.b[i] + s.c[i]
@noinline scratch_array(x::Float32) = MVector{4,Float32}(x, x + 1f0, x + 2f0, x + 3f0)
@noinline scratch_first(v::MVector{4,Float32}) = @inbounds v[1]
@noinline scratch_ref(r::Base.RefValue{Float32}) = r[]

@testset "Objects in thread memory" begin
    n = 256
    src = ROCArray(Float32.(1:n))
    dst = AMDGPU.zeros(Float32, n)
    index() = (workgroupIdx().x - 1) * workgroupDim().x + workitemIdx().x

    # Objects that survive optimization used to go through the malloc hostcall,
    # which was never started for them (#1279).
    function ref!(dst, src)
        i = index()
        @inbounds dst[i] = scratch_ref(Ref(src[i]))
        return
    end
    kernel = @roc launch=false ref!(dst, src)
    @test isempty(kernel.fun.global_hostcalls)
    kernel(dst, src; groupsize=64, gridsize=4)
    @test Array(dst) == Array(src)

    function aggregate!(dst, src)
        i = index()
        x = @inbounds src[i]
        s = ScratchArrays(scratch_array(x), scratch_array(2x), scratch_array(3x))
        @inbounds dst[i] = scratch_sum(s, (i - 1) % 4 + 1)
        return
    end
    @roc groupsize=64 gridsize=4 aggregate!(dst, src)
    @test Array(dst) == Float32[6i + 3((i - 1) % 4) for i in 1:n]

    # returned from a function, both live at once, and selected at run time
    function select!(dst, src)
        i = index()
        x = @inbounds src[i]
        a = scratch_array(x)
        b = scratch_array(1000x)
        t = (a, b)
        @inbounds t[i % 2 + 1][1] = 0f0
        @inbounds dst[i] = a[1] + b[1]
        return
    end
    @roc groupsize=64 gridsize=4 select!(dst, src)
    @test Array(dst) == Float32[isodd(i) ? i : 1000i for i in 1:n]

    # a fresh object per loop iteration
    function loop!(dst, src)
        i = index()
        x = @inbounds src[i]
        acc = 0f0
        for k in 1:100
            acc += scratch_first(scratch_array(x + k))
        end
        @inbounds dst[i] = acc
        return
    end
    @roc groupsize=64 gridsize=4 loop!(dst, src)
    @test Array(dst) == Float32[sum(i + k for k in 1:100) for i in 1:n]

    # The previous iteration's object is still live when the next one is allocated.
    function carried!(dst, src)
        i = index()
        v = scratch_array(@inbounds src[i])
        for k in 1:i
            w = scratch_array(Float32(k))
            @inbounds w[1] += v[1]
            v = w
        end
        @inbounds dst[i] = v[1]
        return
    end
    @test_throws "may outlive the loop iteration" @roc launch=false carried!(dst, src)
end

@testset "Memory: Dynamic" begin
    function malloc_kernel(X)
        ptr = AMDGPU.Device.malloc(Csize_t(4))
        X[1] = reinterpret(UInt64, ptr)
        AMDGPU.Device.free(ptr)
        nothing
    end
    RA = ROCArray(zeros(UInt64, 1))
    # only compiled: running it would start the hostcall tasks
    kernel = @roc launch=false malloc_kernel(RA)
    @test issetequal(kernel.fun.global_hostcalls, [:malloc_hostcall, :free_hostcall])
end

@testset "Memcpy/Memset" begin
    function memcpy_kernel(X, Y)
        AMDGPU.Device.memcpy!(Y.ptr, X.ptr, sizeof(Float32) * length(X))
        nothing
    end

    A = rand(Float32, 4)
    B = zeros(Float32, 4)
    RA, RB = ROCArray.((A, B))
    @roc memcpy_kernel(RA, RB)
    @test A == collect(RA) == collect(RB)

    function memset_kernel(X, y)
        AMDGPU.Device.memset!(X.ptr, y, length(X) ÷ 2)
        nothing
    end

    A = zeros(UInt8, 4)
    RA = ROCArray(A)
    @roc memset_kernel(RA, 0x3)
    @test all(collect(RA)[1:2] .== 0x3)
    @test all(collect(RA)[3:4] .== 0x0)
end
