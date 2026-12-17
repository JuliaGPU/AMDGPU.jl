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

@testset "Level 3" begin
    @testset for T in (Float16, Float32, Float64, ComplexF32, ComplexF64)
        @testset "mul! C = $f(A) *  $g(B) * $Ts(a) + C * $Ts(b)" for f in (
            identity, transpose, adjoint,
        ), g in (identity, transpose, adjoint), Ts in (Int, T)
            @test testf(
                (c, a, b) -> mul!(c, f(a), g(b), Ts(1), Ts(1)),
                rand(T, 5, 5), rand(T, 5, 5), rand(T, 5, 5))
        end
    end

    @testset "mul! 16-bit eltype" for T in (Float16, BFloat16)
        A, B = rand(T, 128, 64), rand(T, 64, 96)
        C = ROCArray(A) * ROCArray(B)
        @test Array(C) ≈ Float32.(A) * Float32.(B) rtol=max(sqrt(eps(Float32)), 2 * Float32(eps(T)))
        @test testf((c, a, b) -> mul!(c, transpose(a), b, T(2), T(1)),
                    rand(T, 64, 96), rand(T, 128, 64), rand(T, 128, 96))
    end

    @testset "gemm_ex! direct" for T in (Float16, BFloat16, Float32)
        A, B = ROCArray(rand(T, 32, 48)), ROCArray(rand(T, 48, 40))
        C = ROCArray(zeros(T, 32, 40))
        rocBLAS.gemm_ex!('N', 'N', 1, A, B, 0, C)
        @test Array(C) ≈ Float32.(Array(A)) * Float32.(Array(B)) rtol=max(sqrt(eps(Float32)), 2 * Float32(eps(T)))
    end

    @testset for T in (Float32, Float64, ComplexF32, ComplexF64)
        @testset "hermitian" begin
            @test testf(
                (c, a, b) -> mul!(c, Hermitian(a), b),
                rand(T, 5, 5), Hermitian(rand(T, 5, 5)), rand(T, 5, 5))
            A_ = rand(T, m, m)
            A = A_ + A_'
            B = rand(T, m, n)
            dA, dB = ROCArray.((A, B))
            α = rand(T)
            if T <: Real
                dC = rocBLAS.symm('L', 'U', α, dA, dB)
                @test α * A * B ≈ Array(dC)
                dC = rocBLAS.symm('L', 'U', dA, dB)
                @test A * B ≈ Array(dC)
            else
                dC = rocBLAS.hemm('L', 'U', α, dA, dB)
                @test α * A * B ≈ Array(dC)
                dC = rocBLAS.hemm('L', 'U', dA, dB)
                @test A * B ≈ Array(dC)
            end
        end

        @testset "trsm ($T, $adjtype, $uplotype)" for adjtype in (
            identity, adjoint, transpose,
        ), uplotype in (
            UpperTriangular, LowerTriangular,
            UnitUpperTriangular, UnitLowerTriangular,
        )
            @test testf(
                (a, b) -> adjtype(uplotype(a)) \ b,
                triu(rand(T, m, m)), rand(T, m, n))
            @test testf(
                (a, b) -> b / adjtype(uplotype(a)),
                triu(rand(T, m, m)), rand(T, n, m))
        end
        @testset "trsm" begin
            A  = rand(T, m, m)
            dA = ROCArray(A)
            B  = rand(T, m, m)
            dB = ROCArray(B)
            dC = rocBLAS.trsm('L', 'U', 'N', 'N', one(T), dA, dB)
            @test collect(dC) ≈ triu(A) \ B
        end
        @testset "trsm strided" begin
            A  = rand(T, 2m, 2m)
            dA = view(ROCArray(A),1:m,1:m)
            B  = rand(T, 2m, 2m)
            dB = view(ROCArray(B),1:m,1:m)
            dC = rocBLAS.trsm('L', 'U', 'N', 'N', one(T), dA, dB)
            @test collect(dC) ≈ triu(view(A,1:m,1:m)) \ view(B,1:m,1:m)
        end

        @testset "trsm_batched" begin
            batch_count = 3
            A  = [rand(T, m, m) for ix in 1:batch_count]
            dA = [ROCArray(A_) for A_ in A]
            B  = [rand(T, m, m) for ix in 1:batch_count]
            dB = [ROCArray(B_) for B_ in B]
            dC = rocBLAS.trsm_batched('L', 'U', 'N', 'N', one(T), dA, dB)
            for ix in 1:batch_count
                @test collect(dC[ix]) ≈ triu(A[ix]) \ B[ix]
            end
        end

        @testset "triangular-dense mul ($T, $adjtype, $uplotype)" for adjtype in (
            identity, adjoint, transpose,
        ), uplotype in (
            UpperTriangular, LowerTriangular,
            UnitUpperTriangular, UnitLowerTriangular,
        )
            A = rand(T, m, m)
            A = A + transpose(A)

            @test testf(
                (c, a, b) -> mul!(c, adjtype(uplotype(a)), b),
                zeros(T, m, n), A, rand(T, m, n))
            @test testf(
                (c, a, b) -> mul!(c, b, adjtype(uplotype(a))),
                zeros(T, n, m), A, rand(T, n, m))
        end
        @testset "trmm" begin
            A  = rand(T, m, m)
            dA = ROCArray(A)
            B  = rand(T, m, m)
            dB = ROCArray(B)
            dC = rocBLAS.trmm('L', 'U', 'N', 'N', one(T), dA, dB)
            @test collect(dC) ≈ triu(A) * B
        end

        # the blocked fallback of `rocSOLVER.ormqr!` and `orgqr!` relies on in-place TRMM (C === B)
        @testset "trmm! in place" begin
            alpha = rand(T)
            A = triu(rand(T, m, m))
            dA = ROCArray(A)
            for (side, trans) in Iterators.product(('L', 'R'), ('N', 'T', 'C'))
                B = side == 'L' ? rand(T, m, n) : rand(T, n, m)
                opA = trans == 'N' ? A : trans == 'T' ? transpose(A) : adjoint(A)
                dB = ROCArray(B)
                dC = rocBLAS.trmm!(side, 'U', trans, 'N', alpha, dA, dB, dB)
                @test dC === dB
                @test Array(dB) ≈ (side == 'L' ? alpha * opA * B : alpha * B * opA)
            end
        end

         @testset "trmm strided" begin
            A  = rand(T, 2m, 2m)
            dA = view(ROCArray(A),1:m,1:m)
            B  = rand(T, 2m, 2m)
            dB = view(ROCArray(B),1:m,1:m)
            dC = rocBLAS.trmm('L', 'U', 'N', 'N', one(T), dA, dB)
            @test collect(dC) ≈ triu(view(A,1:m,1:m)) * view(B,1:m,1:m)
        end

        @testset "triangular-triangular mul"  for (TRa, ta, TRb, tb) in (
            (UpperTriangular, identity,  LowerTriangular, identity),
            (LowerTriangular, identity,  UpperTriangular, identity),
            (UpperTriangular, identity,  UpperTriangular, transpose),
            (UpperTriangular, transpose, UpperTriangular, identity),
            (LowerTriangular, identity,  LowerTriangular, transpose),
            (LowerTriangular, transpose, LowerTriangular, identity),
        )
            A = rand(T, m, m)
            A = A + transpose(A)
            B = rand(T, m, m)
            B = B + transpose(B)

            @test testf(
                (c, a, b) -> mul!(c, ta(TRa(a)), tb(TRb(b))),
                rand(T, m, m), A, B)
        end

        @testset "Diagonal mul" begin
            @test testf(
                (c, a, b) -> mul!(c, Diagonal(a), b),
                zeros(T, m, m), rand(T, m, m), rand(T, m, m))
            @test testf(
                (c, a, b) -> mul!(c, a, Diagonal(b)),
                zeros(T, m, m), rand(T, m, m), rand(T, m, m))
            @test testf(
                (c, a, b) -> mul!(Diagonal(c), a, b),
                zeros(T, m), diagm(rand(T, m)), diagm(rand(T, m)))
        end
    end

    @testset "gemm()" begin
        for T in (Float16, Float32, Float64, ComplexF32, ComplexF64)
            for at in ('N', 'T'), bt in ('N', 'T')
                A = rand(T, 4, 4)
                B = rand(T, 4, 4)
                RA = ROCArray(A)
                RB = ROCArray(B)

                RC = rocBLAS.gemm(at, bt, RA, RB)
                C =
                    (at == 'T' ? transpose(A) : A) *
                    (bt == 'T' ? transpose(B) : B)
                @test Array(RC) ≈ C
            end
        end
    end

    @testset "gemm_batched()" begin
        batch_count = 3
        for T in (Float16, Float32, Float64, ComplexF32, ComplexF64)
            for at in ('N', 'T'), bt in ('N', 'T')
                A = rand(T, 4, 4, batch_count)
                B = rand(T, 4, 4, batch_count)
                RA = ROCArray(A)
                RB = ROCArray(B)

                RC = rocBLAS.gemm_batched(at, bt, RA, RB)
                C = Array(RC)
                for i in 1:batch_count
                    c =
                        (at == 'T' ? transpose(A[:, :, i]) : A[:, :, i]) *
                        (bt == 'T' ? transpose(B[:, :, i]) : B[:, :, i])
                    @test C[:, :, i] ≈ c
                end
                A  = [rand(T, 4, 4) for ix in 1:batch_count]
                B  = [rand(T, 4, 4) for ix in 1:batch_count]
                RA = [ROCArray(A_) for A_ in A]
                RB = [ROCArray(B_) for B_ in B]

                RC = rocBLAS.gemm_batched(at, bt, RA, RB)
                @test length(RC) == batch_count
                C  = [Array(RC_) for RC_ in RC]
                for i in 1:batch_count
                    c =
                    (at == 'T' ? transpose(A[i]) : A[i]) *
                    (bt == 'T' ? transpose(B[i]) : B[i])
                    @test C[i] ≈ c
                end
            end
        end
    end

    @testset "2D * 3D batched gemm" begin
        batch_count = 5

        for at in ('N', 'T'), bt in ('N', 'T')
            hA = rand(Float32, 4, 4, 1)
            hB = rand(Float32, 4, 4, batch_count)
            A, B = ROCArray(hA), ROCArray(hB)
            C = rocBLAS.gemm_batched(at, bt, A, B)
            @test size(C) == (4, 4, 5)
            hC = Array(C)
            for i in 1:batch_count
                c =
                    (at == 'T' ? transpose(hA[:, :, 1]) : hA[:, :, 1]) *
                    (bt == 'T' ? transpose(hB[:, :, i]) : hB[:, :, i])
                @test hC[:, :, i] ≈ c
            end

            hA = rand(Float32, 4, 4, batch_count)
            hB = rand(Float32, 4, 4, 1)
            A, B = ROCArray(hA), ROCArray(hB)
            C = rocBLAS.gemm_batched(at, bt, A, B)
            @test size(C) == (4, 4, 5)
            hC = Array(C)
            for i in 1:batch_count
                c =
                    (at == 'T' ? transpose(hA[:, :, i]) : hA[:, :, i]) *
                    (bt == 'T' ? transpose(hB[:, :, 1]) : hB[:, :, 1])
                @test hC[:, :, i] ≈ c
            end
        end
    end
    @testset "syrk T=$T" for T in (Float32, Float64, ComplexF32, ComplexF64)
        # generate parameters
        α = rand(T)
        β = rand(T)
        A = rand(T, m, m)
        Abad = rand(T, m + 1, m + 1)
        C = rand(T, m, m)
        # move to device
        d_A, d_Abad = ROCArray(A), ROCArray(Abad)
        C   = C + transpose(C)
        d_C = ROCArray(C)
        C   = α*(A*transpose(A)) + β*C
        rocBLAS.syrk!('U','N',α,d_A,β,d_C)
        # move back to host and compare
        C   = triu(C)
        h_C = Array(d_C)
        h_C = triu(h_C)
        @test C ≈ h_C
        @test_throws DimensionMismatch rocBLAS.syrk!('U','N',α,d_Abad,β,d_C)

        d_C = rocBLAS.syrk('U','N',d_A)
        C   = triu(A*transpose(A))
        h_C = Array(d_C)
        h_C = triu(h_C)
        @test C ≈ h_C
    end
    @testset "syrk strided T=$T" for T in (Float32, Float64, ComplexF32, ComplexF64)
        # generate parameters
        α = rand(T)
        β = rand(T)
        A = rand(T, 2m, 2m)
        Abad = rand(T, 2m + 1, 2m + 1)
        C = rand(T, 2m, 2m)
        # move to device
        d_A, d_Abad = ROCArray(A), ROCArray(Abad)
        C   = C + transpose(C)
        d_C = ROCArray(C)
        A_view = view(A,1:m,1:m)
        C   = α*(A_view*transpose(A_view)) + β*view(C,1:m,1:m)
        rocBLAS.syrk!('U','N',α,view(d_A,1:m,1:m),β,view(d_C,1:m,1:m))
        # move back to host and compare
        C   = triu(C)
        h_C = Array(view(d_C,1:m,1:m))
        h_C = triu(h_C)
        @test C ≈ h_C
    end
    @testset "syr2k T=$T" for T in (Float32, Float64, ComplexF32, ComplexF64)
        # generate parameters
        α = rand(T)
        β = rand(T)
        A = rand(T, m, k)
        B = rand(T, m, k)
        Bbad = rand(T, m + 1, k + 1)
        C = rand(T, m, m)
        # move to device
        d_A, d_B, d_Bbad = ROCArray(A), ROCArray(B), ROCArray(Bbad)
        C = C + transpose(C)
        d_C = ROCArray(C)
        C = α*(A*transpose(B) + B*transpose(A)) + β*C
        rocBLAS.syr2k!('U','N',α,d_A,d_B,β,d_C)
        # move back to host and compare
        C   = triu(C)
        h_C = Array(d_C)
        h_C = triu(h_C)
        @test C ≈ h_C
        @test_throws DimensionMismatch rocBLAS.syr2k!('U','N',α,d_A,d_Bbad,β,d_C)
        Bbad   = rand(T, m, k + 1)
        d_Bbad = ROCArray(Bbad)
        @test_throws DimensionMismatch rocBLAS.syr2k!('U','N',α,d_A,d_Bbad,β,d_C)

        d_C = rocBLAS.syr2k('U','N',d_A,d_B)
        C   = triu((A*transpose(B)) + (B*transpose(A)))
        h_C = Array(d_C)
        h_C = triu(h_C)
        @test C ≈ h_C
    end
    @testset "herk T=$T" for T in (ComplexF32, ComplexF64)
        T1 = T
        T2 = real(T)
        # generate parameters
        α = rand(T2)
        β = rand(T2)
        A = rand(T, m, m)
        Abad = rand(T, m + 1, m + 1)
        C = rand(T, m, m)
        # move to device
        d_A, d_Abad = ROCArray(A), ROCArray(Abad)
        C   = C + C'
        d_C = ROCArray(C)
        C   = α*(A*A') + β*C
        rocBLAS.herk!('U','N',α,d_A,β,d_C)
        # move back to host and compare
        C   = triu(C)
        h_C = Array(d_C)
        h_C = triu(h_C)
        @test C ≈ h_C
        @test_throws DimensionMismatch rocBLAS.herk!('U','N',α,d_Abad,β,d_C)

        d_C = rocBLAS.herk('U','N',d_A)
        C   = triu(A*A')
        h_C = Array(d_C)
        h_C = triu(h_C)
        @test C ≈ h_C
    end
    @testset "her2k T=$T" for T in (ComplexF32, ComplexF64)
        T1 = T
        T2 = real(T)
        # generate parameters
        α = rand(T1)
        β = rand(T2)
        A = rand(T, m, k)
        B = rand(T, m, k)
        Bbad = rand(T, m + 1, k + 1)
        C = rand(T, m, m)
        # move to device
        d_A, d_B, d_Bbad = ROCArray(A), ROCArray(B), ROCArray(Bbad)
        C = C + C'
        d_C = ROCArray(C)
        C = α*(A*B') + conj(α)*(B*A') + β*C
        rocBLAS.her2k!('U','N',α,d_A,d_B,β,d_C)
        # move back to host and compare
        C   = triu(C)
        h_C = Array(d_C)
        h_C = triu(h_C)
        @test C ≈ h_C
        @test_throws DimensionMismatch rocBLAS.her2k!('U','N',α,d_A,d_Bbad,β,d_C)
        Bbad   = rand(T, m, k + 1)
        d_Bbad = ROCArray(Bbad)
        @test_throws DimensionMismatch rocBLAS.her2k!('U','N',α,d_A,d_Bbad,β,d_C)

        d_C = rocBLAS.her2k('U','N',d_A,d_B)
        C   = triu((A*B') + (B*A'))
        h_C = Array(d_C)
        h_C = triu(h_C)
        @test C ≈ h_C
    end
end
