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

@testset "Level 2" begin
    @testset for T in (Float32, Float64, ComplexF32, ComplexF64)
        alpha, beta = rand(T), rand(T)

        @testset "gemv" begin
            @test testf(*, rand(T, m, n), rand(T, n))
            @test testf(*, transpose(rand(T, m, n)), rand(T, m))
            @test testf(*, rand(T, m, n)', rand(T, m))

            x = rand(T, m)
            A = rand(T, m, m + 1)
            y = rand(T, m)
            dx = ROCArray(x)
            dA = ROCArray(A)
            dy = ROCArray(y)
            @test_throws DimensionMismatch mul!(dy, dA, dx)

            A = rand(T, m + 1, m)
            dA = ROCArray(A)
            @test_throws DimensionMismatch mul!(dy, dA, dx)

            A = rand(T, m, n)
            x = rand(T, n)
            y = zeros(T, m)
            dA, dx, dy = ROCArray.((A, x, y))
            α = rand(T)
            rocBLAS.gemv!('N', α, dA, dx, T(0), dy)
            @test α * A * x ≈ Array(dy)
            A = rand(T, m, n)
            x = rand(T, n)
            dA, dx = ROCArray.((A, x))
            dy = rocBLAS.gemv('N', α, dA, dx)
            @test α * A * x ≈ Array(dy)
            dy = rocBLAS.gemv('N', dA, dx)
            @test A * x ≈ Array(dy)
        end

        @testset "mul! y = $f(A) * x * $Ts(a) + y * $Ts(b)" for f in (
            identity, transpose, adjoint,
        ), Ts in (Int, T)
            @test testf(
                (y, a, b) -> mul!(y, f(a), b, Ts(1), Ts(2)),
                rand(T, 5), rand(T, 5, 5), rand(T, 5))
        end

        @testset "hermitian" begin
            @test testf(
                (a, b) -> Hermitian(a) * b,
                rand(T, 5, 5), rand(T, 5))
            @test testf(
                (y, a, b) -> mul!(y, Hermitian(a), b), rand(T, 5),
                rand(T, 5, 5), rand(T, 5))

            A_ = rand(T, m, m)
            A = A_ + A_'
            x = rand(T, m)
            y = zeros(T, m)
            dA, dx, dy = ROCArray.((A, x, y))
            α = rand(T)
            if T <: Real
                rocBLAS.symv!('U', α, dA, dx, T(0), dy)
                @test α * A * x ≈ Array(dy)
                dy = rocBLAS.symv('U', α, dA, dx)
                @test α * A * x ≈ Array(dy)
                dy = rocBLAS.symv('U', dA, dx)
                @test A * x ≈ Array(dy)
            else
                rocBLAS.hemv!('U', α, dA, dx, T(0), dy)
                @test α * A * x ≈ Array(dy)
                dy = rocBLAS.hemv('U', α, dA, dx)
                @test α * A * x ≈ Array(dy)
                dy = rocBLAS.hemv('U', dA, dx)
                @test A * x ≈ Array(dy)
            end
        end

        A = rand(T, m, m)
        x = rand(T, m)
        @testset "Triangular mul/lmul!" for TR in (
            UpperTriangular, LowerTriangular,
        ), f in (
            identity, adjoint, transpose,
        )
            @test testf((a, b) -> f(TR(a)) * b, A, x)
            @test testf((a, b) -> lmul!(f(TR(a)), b), A, copy(x))
        end
        @testset "trmv" begin
            A  = rand(T, m, m)
            dA = ROCArray(A)
            x  = rand(T, m)
            dx = ROCArray(x)
            dy = rocBLAS.trmv('U', 'N', 'N', dA, dx)
            @test collect(dy) ≈ triu(A) * x
        end

        A, x = rand(T, m, m), rand(T, m)
        @testset "Triangular ldiv" for TR in (
            UpperTriangular, LowerTriangular,
        ), f in (
            identity, adjoint, transpose,
        )
            @test testf((a, b) -> f(TR(a)) \ b, A, x)
            @test testf((a, b) -> ldiv!(f(TR(a)), b), A, copy(x))
        end
        @testset "trsv" begin
            A  = rand(T, m, m)
            dA = ROCArray(A)
            x  = rand(T, m)
            dx = ROCArray(x)
            dy = rocBLAS.trsv('U', 'N', 'N', dA, dx)
            @test collect(dy) ≈ triu(A) \ x
        end

        x = rand(T, m, m)
        @testset "inv($TR)" for TR in (
            UpperTriangular, LowerTriangular,
            UnitUpperTriangular, UnitLowerTriangular,
            Diagonal,
        )
            @test testf(a -> inv(TR(a)), x)
        end

        @testset "ger!" begin
            A  = rand(T, m, m)
            x  = rand(T, m)
            y  = rand(T, m)
            dA = ROCArray(A)
            dx = ROCArray(x)
            dy = ROCArray(y)
            # perform rank one update
            dB = copy(dA)
            rocBLAS.ger!(alpha,dx,dy,dB)
            B  = (alpha*x)*y' + A
            # move to host and compare
            hB = Array(dB)
            @test B ≈ hB
        end

        @testset "syr!" begin
            sA = rand(T, m, m)
            sA = sA + transpose(sA)
            x  = rand(T,m)
            dx = ROCArray(x)
            dB = ROCArray(sA)
            rocBLAS.syr!('U',alpha,dx,dB)
            B  = (alpha*x)*transpose(x) + sA
            # move to host and compare upper triangles
            hB = Array(dB)
            B  = triu(B)
            hB = triu(hB)
            @test B ≈ hB
        end

        if T <: Complex
            @testset "her" begin
                hA = rand(T,m,m)
                hA = hA + adjoint(hA)
                dB = ROCArray(hA)
                x  = rand(T,m)
                dx = ROCArray(x)
                # perform rank one update
                rocBLAS.her!('U',real(alpha),dx,dB)
                B = (real(alpha)*x)*x' + hA
                # move to host and compare upper triangles
                hB = Array(dB)
                B  = triu(B)
                hB = triu(hB)
                @test B ≈ hB
            end
            @testset "her2!" begin
                hA = rand(T,m,m)
                hA = hA + adjoint(hA)
                x  = rand(T, m)
                y  = rand(T,m)
                dB = ROCArray(hA)
                dx = ROCArray(x)
                dy = ROCArray(y)
                rocBLAS.her2!('U',alpha,dx,dy,dB)
                B = (alpha*x)*y' + y*(alpha*x)' + hA
                # move to host and compare upper triangles
                hB = Array(dB)
                B  = triu(B)
                hB = triu(hB)
                @test B ≈ hB
            end
        end
        @testset "Banded methods" begin
            ku = 3
            kl = 4
            A  = rand(T, m, n) # generate banded matrix
            A  = bandex(A, kl, ku)
            Ab = band(A, kl, ku) # get packed format
            d_Ab = ROCArray(Ab)
            x    = rand(T, n)
            d_x  = ROCArray(x)
            alpha = rand(T)
            beta  = rand(T)
            y     = rand(T, m)
            d_y   = ROCArray(y)
            @testset "gbmv!" begin
                @testset for (op, da1, da2, ha1, ha2)  in (('N',d_x,d_y,x,y), ('T',d_y,d_x,y,x), ('C',d_y,d_x,y,x))
                    # test y = alpha*A*x + beta*y
                    rocBLAS.gbmv!(op,m,kl,ku,alpha,d_Ab,da1,beta,da2)
                    BLAS.gbmv!(op,m,kl,ku,alpha,Ab,ha1,beta,ha2)
                    @test ha2 ≈ Array(da2)
                    d_y = ROCArray(y)
                end
            end
            @testset "gbmv" begin
                d_x = ROCArray(x)
                d_y = rocBLAS.gbmv('N',m,kl,ku,alpha,d_Ab,d_x)
                y   = BLAS.gbmv('N',m,kl,ku,alpha,Ab,x)
                @test y ≈ Array(d_y)
                # test alpha=1 version without y
                d_y = rocBLAS.gbmv('N',m,kl,ku,d_Ab,d_x)
                y   = BLAS.gbmv('N',m,kl,ku,Ab,x)
                @test y ≈ Array(d_y)
            end
            A = rand(T, m, m)
            A = A + A'
            nbands = 3
            @test m >= 1 + nbands
            A = bandex(A,nbands,nbands)
            # convert to 'upper' banded storage format
            AB = band(A, 0, nbands)
            # construct x
            x    = rand(T, m)
            d_AB = ROCArray(AB)
            d_x  = ROCArray(x)
            y    = rand(T, m)
            if T <: Real
                @testset "sbmv!" begin
                    d_y = ROCArray(y)
                    rocBLAS.sbmv!('U',nbands,alpha,d_AB,d_x,beta,d_y)
                    @test alpha*(A*x) + beta*y ≈ Array(d_y)
                end
                @testset "sbmv" begin
                    d_y = rocBLAS.sbmv('U',nbands,d_AB,d_x)
                    @test A*x ≈ Array(d_y)
                end
            else
                @testset "hbmv!" begin
                    d_y = ROCArray(y)
                    rocBLAS.hbmv!('U',nbands,alpha,d_AB,d_x,beta,d_y)
                    @test alpha*(A*x) + beta*y ≈ Array(d_y)
                end
                @testset "hbmv" begin
                    d_y = rocBLAS.hbmv('U',nbands,d_AB,d_x)
                    @test A*x ≈ Array(d_y)
                end
            end
            # generate banded triangular matrix
            A    = rand(T, m, m)
            nbands = 3 # restrict to 3 bands
            @test m >= 1 + nbands
            A    = bandex(A,0,nbands)
            AB   = band(A,0,nbands)
            d_AB = ROCArray(AB)
            @testset "tbmv!" begin
                d_y = ROCArray(y)
                rocBLAS.tbmv!('U','N','N',nbands,d_AB,d_y)
                @test A*y ≈ Array(d_y)
            end
            @testset "tbmv" begin
                d_y = rocBLAS.tbmv('U','N','N',nbands,d_AB,d_x)
                @test A*x ≈ Array(d_y)
            end
            @testset "tbsv!" begin
                d_y = copy(d_x)
                rocBLAS.tbsv!('U','N','N',nbands,d_AB,d_y)
                @test A\x ≈ Array(d_y)
            end
            @testset "tbsv" begin
                d_y = rocBLAS.tbsv('U','N','N',nbands,d_AB,d_x)
                @test A\x ≈ Array(d_y)
            end
        end
    end
end
