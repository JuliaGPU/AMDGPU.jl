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

@testset "Extension" begin
    for TA in (Float32, Float64, ComplexF32, ComplexF64), TB in (Float32, Float64)
        x    = rand(TB, m)
        d_x  = ROCArray(x)
        XA   = rand(TA, m, n)
        d_XA = ROCArray(XA)
        d_X  = Diagonal(d_x)
        lmul!(d_X, d_XA)
        @test Array(d_XA) ≈ Diagonal(x) * XA

        x    = rand(TB, m)
        d_x  = ROCArray(x)
        XA   = rand(TA, n, m)
        d_AX = transpose(ROCArray(XA))
        d_X  = Diagonal(d_x)
        lmul!(d_X, d_AX)
        @test Array(d_AX) ≈ Diagonal(x) * transpose(XA)

        x    = rand(TB, m)
        d_x  = ROCArray(x)
        XA   = rand(TA, n, m)
        d_AX = adjoint(ROCArray(XA))
        d_X  = Diagonal(d_x)
        lmul!(d_X, d_AX)
        @test Array(d_AX) ≈ Diagonal(x) * adjoint(XA)

        y    = rand(TB, n)
        d_y  = ROCArray(y)
        AY   = rand(TA, m, n)
        d_AY = ROCArray(AY)
        d_Y  = Diagonal(d_y)
        rmul!(d_AY, d_Y)
        @test Array(d_AY) ≈ AY * Diagonal(y)

        y    = rand(TB, n)
        d_y  = ROCArray(y)
        AY   = rand(TA, n, m)
        d_YA = transpose(ROCArray(AY))
        d_Y  = Diagonal(d_y)
        d_YA = rmul!(d_YA, d_Y)
        @test Array(d_YA) ≈ transpose(AY) * Diagonal(y)

        y    = rand(TB, n)
        d_y  = ROCArray(y)
        AY   = rand(TA, n, m)
        d_YA = adjoint(ROCArray(AY))
        d_Y  = Diagonal(d_y)
        d_YA = rmul!(d_YA, d_Y)
        @test Array(d_YA) ≈ adjoint(AY) * Diagonal(y)
    end
    @testset "geam" begin
        m = 4
        for T in (Float32, Float64, ComplexF32, ComplexF64)
            for at in ('N', 'T'), bt in ('N', 'T')
                A = rand(T, m, m)
                B = rand(T, m, m)
                RA = ROCArray(A)
                RB = ROCArray(B)
                α = rand(T)
                β = rand(T)
                RC = rocBLAS.geam(at, bt, α, RA, β, RB)
                C =
                    α * (at == 'T' ? transpose(A) : A) +
                    β * (bt == 'T' ? transpose(B) : B)
                @test Array(RC) ≈ C
            end
        end
    end
end

@testset "Givens rotations" begin
    @testset "rotg $T" for T in (Float32, Float64, ComplexF32, ComplexF64)
        a, b = rand(T), rand(T)
        r, z, c, s = rocBLAS.rotg(a, b)
        @test [c s; -conj(s) c] * [a, b] ≈ [r, 0] atol=sqrt(eps(real(T)))

        # on the device, in place
        da, db, dc, ds = ROCRef(a), ROCRef(b), ROCRef{real(T)}(), ROCRef{T}()
        @test rocBLAS.rotg!(da, db, dc, ds) === (da, db, dc, ds)
        @test da[] ≈ r
        @test dc[] ≈ c
        @test ds[] ≈ s
        T <: Real && @test db[] ≈ z

        # one-element arrays, feeding the rotation into `rot!` without leaving the device
        abcs = ROCArray([a, b, zero(T)])
        cs = ROCArray([zero(real(T))])
        rocBLAS.rotg!(view(abcs, 1:1), view(abcs, 2:2), cs, view(abcs, 3:3))
        x, y = rand(T, m), rand(T, m)
        dx, dy = ROCArray(x), ROCArray(y)
        rocBLAS.rot!(m, dx, 1, dy, 1, cs, view(abcs, 3:3))
        rotate!(x, y, c, s)
        @test Array(dx) ≈ x
        @test Array(dy) ≈ y

        @test_throws ArgumentError rocBLAS.rotg!(Ref(a), db, dc, ds)
        @test_throws DimensionMismatch rocBLAS.rotg!(ROCArray([a, a]), db, dc, ds)
    end

    @testset "rotmg/rotm $T" for T in (Float32, Float64)
        # the modified Givens rotation, from the flag and the elements of param
        function rotm_matrix(param)
            flag, h11, h21, h12, h22 = param
            flag == -1 ? [h11 h12; h21 h22] :
            flag ==  0 ? [one(T) h12; h21 one(T)] :
            flag ==  1 ? [h11 one(T); -one(T) h22] :
                         [one(T) zero(T); zero(T) one(T)]
        end

        d1, d2, x1, y1 = rand(T) + 1, rand(T) + 1, rand(T), rand(T)
        d1′, d2′, x1′, param = rocBLAS.rotmg(d1, d2, x1, y1)
        H = rotm_matrix(param)
        @test H * [x1, y1] ≈ [x1′, 0] atol=sqrt(eps(T))

        # on the device, with y1 a number (it's only read)
        dd1, dd2, dx1 = ROCRef(d1), ROCRef(d2), ROCRef(x1)
        dparam = ROCVector{T}(undef, 5)
        rocBLAS.rotmg!(dd1, dd2, dx1, y1, dparam)
        @test dd1[] ≈ d1′
        @test dd2[] ≈ d2′
        @test dx1[] ≈ x1′
        # rotmg leaves the entries of param that the flag doesn't use unspecified
        @test rotm_matrix(Array(dparam)) ≈ H

        @test_throws ArgumentError rocBLAS.rotmg!(Ref(d1), dd2, dx1, y1, dparam)
        @test_throws ArgumentError rocBLAS.rotmg!(dd1, dd2, dx1, y1, param)
        @test_throws DimensionMismatch rocBLAS.rotmg!(dd1, dd2, dx1, y1, ROCVector{T}(undef, 4))

        # apply the rotation with a host- or device-side param
        x, y = rand(T, m), rand(T, m)
        expected = H * [x'; y']
        @testset "rotm! with $(typeof(p))" for p in (param, dparam)
            dx, dy = ROCArray(x), ROCArray(y)
            rocBLAS.rotm!(m, dx, 1, dy, 1, p)
            @test Array(dx) ≈ expected[1, :]
            @test Array(dy) ≈ expected[2, :]
        end
    end
end
