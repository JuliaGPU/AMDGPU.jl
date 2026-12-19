using Test
using AMDGPU
using AMDGPU: ROCArray, ROCVector, ROCMatrix
using AMDGPU.rocBLAS
using AMDGPU.HIP
import .rocBLAS: rocblas_int, bandex, band
using LinearAlgebra
using BFloat16s: BFloat16

@assert AMDGPU.functional(:rocblas)

m = 20
n = 35
k = 13

@testset "Build Information" begin
    ver = rocBLAS.version()
    @test ver isa VersionNumber
end

@testset "Highlevel" begin
    for T in (Float32, Float64)
        # View into array
        A = rand(T, 8, 8, 2)
        x = rand(T, 8, 2)
        A_d = ROCArray(A)
        x_d = ROCArray(x)
        # Perform multiplication with contiguous view with non-zero offsets
        # This ensures that the offsets are properly being passed to rocBLAS
        Ax = view(A, :, :, 2) * view(x, :, 2)
        Ax_d = view(A_d, :, :, 2) * view(x_d, :, 2)
        @test Ax ≈ Array(Ax_d)
    end

    @testset "Strided matmul" begin
        for T in (Float16, Float32, Float64, ComplexF32, ComplexF64)
            x = AMDGPU.rand(T, 10, 10)
            v1 = @view(x[:, 1:5])
            v2 = @view(x[1:5, :])
            @test Array(v1) * Array(v2) ≈ Array(v1 * v2)
        end
    end
end

@testset "Level 1" begin
    @testset for T in (Float32, Float64, ComplexF32, ComplexF64)
        A = AMDGPU.rand(T, m)
        B = ROCArray{T}(undef, m)
        rocBLAS.blascopy!(m, A, 1, B, 1)
        @test Array(A) == Array(B)

        @test testf(rmul!, rand(T, 2, 3), Ref(rand()))
        @test testf(dot, rand(T, m), rand(T, m))
        @test testf(*, transpose(rand(T, m)), rand(T, m))
        @test testf(*, rand(T, m)', rand(T, m))
        @test testf(norm, rand(T, m))
        @test testf(BLAS.asum, rand(T, m))
        @test testf(axpy!, Ref(rand()), rand(T, m), rand(T, m))
        @test testf(axpby!, Ref(rand()), rand(T, m), Ref(rand()), rand(T, m))

        @test testf(rotate!, rand(T, m), rand(T, m), rand(real(T)), rand(real(T)))
        @test testf(rotate!, rand(T, m), rand(T, m), rand(real(T)), rand(T))

        @test testf(reflect!, rand(T, m), rand(T, m), rand(real(T)), rand(real(T)))
        @test testf(reflect!, rand(T, m), rand(T, m), rand(real(T)), rand(T))

        # norm of Diagonal
        x = rand(T, m)
        dDx = Diagonal(ROCArray(x))
        Dx = Diagonal(x)
        @test norm(dDx, 1)   ≈ norm(Dx, 1)
        @test norm(dDx, 2)   ≈ norm(Dx, 2)
        @test norm(dDx, Inf) ≈ norm(Dx, Inf)
    end
end

@testset "Handling size zero arrays correctly" begin
    for T in (Float32, Float64, ComplexF32, ComplexF64)
        m, n, k = (12, 6, 0)
        # matrix * matrix
        C0 = rand(T, m, n)
        A0 = rand(T, m, k)
        B0 = rand(T, k, n)
        for (α, β) in ( (-one(T), one(T)), (one(T), 2*one(T)), (one(T), zero(T))) 
            Ccpu = copy(C0)
            mul!(Ccpu, A0, B0, α, β)
            Cgpu = ROCArray(copy(C0))
            mul!(Cgpu, ROCArray(A0), ROCArray(B0), α, β)
            @test Ccpu ≈ Array(Cgpu)
        end
        # C0 is NaN and beta is zero to test beta is applied
        C0 = fill(T(NaN), m, n)
        A0 = rand(T, m, k)
        B0 = rand(T, k, n)
        for (α, β) in ( (one(T), zero(T)), )
            Ccpu = copy(C0)
            mul!(Ccpu, A0, B0, α, β)
            Cgpu = ROCArray(copy(C0))
            mul!(Cgpu, ROCArray(A0), ROCArray(B0), α, β)
            @test Ccpu ≈ Array(Cgpu)
        end
        # matrix * vector 
        C0 = rand(T, m)
        A0 = rand(T, m, k)
        B0 = rand(T, k)
        for (α, β) in ( (-one(T), one(T)), (one(T), 2*one(T)), (one(T), zero(T))) 
            Ccpu = copy(C0)
            mul!(Ccpu, A0, B0, α, β)
            Cgpu = ROCArray(copy(C0))
            mul!(Cgpu, ROCArray(A0), ROCArray(B0), α, β)
            @test Ccpu ≈ Array(Cgpu)
        end
    end
end
