using Test
using AMDGPU
using AMDGPU: ROCArray, @allowscalar
using AMDGPU.rocSOLVER
using LinearAlgebra

@assert AMDGPU.functional(:rocsolver)

m, n = 15, 10
p = 5

@testset "elty=$elty" for elty in (Float32, Float64, ComplexF32, ComplexF64)
    @testset "qr" begin
        tol = min(m, n) * eps(real(elty)) * (1 + (elty <: Complex))

        A = rand(elty, m, n)
        F = qr(A)

        dA = ROCArray(A)
        dF = qr(dA)

        dRR = dF.Q' * dA
        @test collect(dRR[1:n, :]) ≈ collect(dF.R) atol=tol * norm(A)
        @test norm(dRR[n + 1:end, :]) < tol * norm(A)

        dRRt = dA' * dF.Q
        @test collect(dRRt[:, 1:n]) ≈ collect(dF.R') atol=tol * norm(A)
        @test norm(dRRt[:, n + 1:end]) < tol * norm(A)

        @test size(dF) == size(A)
        @test size(dF.Q) == (m, m)
        @test size(dF.R) == (n, n)
        @test size(dRR) == size(dA)
        @test size(dRRt) == size(dA')

        dI = ROCMatrix{elty}(I, size(dF.Q))
        @test det(dF.Q) ≈ det(collect(dF.Q * ROCMatrix{elty}(I, size(dF.Q)))) atol=tol * norm(A)
        @test collect((dF.Q' * dI) * dF.Q) ≈ collect(dI)
        @test collect(dF.Q * (dI * dF.Q')) ≈ collect(dI)

        dI = ROCMatrix{elty}(I, size(dF.R))
        @test collect(dF.R * dI) ≈ collect(dF.R)
        @test collect(dI * dF.R) ≈ collect(dF.R)

        Q, R = F
        dQ, dR = dF
        @test collect(dQ * dR) ≈ A
        @test collect(dR * dQ') ≈ (R * Q')

        # Explicit lmul!/rmul! coverage for AdjointQ paths (Julia 1.10+).
        dC = ROCMatrix{elty}(I, m, m)
        @test collect(lmul!(dF.Q, copy(dC)))  ≈ lmul!(F.Q, Matrix{elty}(I, m, m))
        @test collect(lmul!(dF.Q', copy(dC))) ≈ lmul!(F.Q', Matrix{elty}(I, m, m))
        @test collect(rmul!(copy(dC), dF.Q))  ≈ rmul!(Matrix{elty}(I, m, m), F.Q)
        @test collect(rmul!(copy(dC), dF.Q')) ≈ rmul!(Matrix{elty}(I, m, m), F.Q')
        if elty <: Real
            @test collect(lmul!(transpose(dF.Q), copy(dC))) ≈ lmul!(transpose(F.Q), Matrix{elty}(I, m, m))
            @test collect(rmul!(copy(dC), transpose(dF.Q))) ≈ rmul!(Matrix{elty}(I, m, m), transpose(F.Q))
        end

        A = rand(elty, n, m)
        dA = ROCArray(A)
        dF = qr(dA)
        @test det(dF.Q) ≈ det(collect(dF.Q * ROCMatrix{elty}(I, size(dF.Q)))) atol=tol * norm(A)

        A = rand(elty, m, n)
        dA = ROCArray(A)
        dq, dr = qr(dA)
        q, r = qr(A)
        @test Array(dq) ≈ Array(q)
        @test collect(ROCArray(dq)) ≈ Array(q)
        @test Array(dr) ≈ Array(r)
        @test ROCArray(dq) ≈ convert(typeof(dA), dq)

        A = rand(elty, n, m)
        dA = ROCArray(A)
        dq, dr = qr(dA)
        q, r = qr(A)
        @test Array(dq) ≈ Array(q)
        @test Array(dr) ≈ Array(r)
    end
end

@testset "Matrix division $elty1 \\ $elty2" for elty1 in (
    Float16, Float32, Float64, ComplexF16, ComplexF32, ComplexF64,
), elty2 in (
    Float16, Float32, Float64, ComplexF16, ComplexF32, ComplexF64,
)
    @testset "Underdetermined linear system" begin
        A = rand(elty1, n, m)
        B = rand(elty2, n, 5)
        b = rand(elty2, n)

        rocblasfloat = promote_type(Float32, promote_type(elty1, elty2))
        Af, Bf, bf = map(x -> rocblasfloat.(x), (A, B, b))

        dA, dB, db = ROCArray.((A, B, b))
        @test Array(dA \ dB) ≈ (Af \ Bf)
        @test Array(dA \ db) ≈ (Af \ bf)
        @inferred dA \ dB
        @inferred dA \ db
    end

    @testset "Square linear system" begin
        A = rand(elty1, n, n)
        B = rand(elty2, n, 5)
        b = rand(elty2, n)

        rocblasfloat = promote_type(Float32, promote_type(elty1, elty2))
        Af, Bf, bf = map(x -> rocblasfloat.(x), (A, B, b))

        dA, dB, db = ROCArray.((A, B, b))
        @test Array(dA \ dB) ≈ (Af \ Bf)
        @test Array(dA \ db) ≈ (Af \ bf)
        @inferred dA \ dB
        @inferred dA \ db
    end

    @testset "Overdetermined linear system" begin
        A = rand(elty1, m, n)
        B = rand(elty2, m, 5)
        b = rand(elty2, m)

        rocblasfloat = promote_type(Float32, promote_type(elty1, elty2))
        Af, Bf, bf = map(x -> rocblasfloat.(x), (A, B, b))

        dA, dB, db = ROCArray.((A, B, b))
        @test Array(dA \ dB) ≈ (Af \ Bf)
        @test Array(dA \ db) ≈ (Af \ bf)
        @inferred dA \ dB
        @inferred dA \ db
    end
end

@testset "ldiv!" begin
    @testset "elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
        A, x, y = rand(elty, m, m), rand(elty, m), rand(elty, m)
        dA, dx, dy = ROCArray.((A, x, y))

        b = ldiv!(qr(A), x)
        db = ldiv!(qr(dA), dx)
        @test Array(db) ≈ b

        b = ldiv!(y, qr(A), x)
        db = ldiv!(dy, qr(dA), dx)
        @test Array(db) ≈ b
    end

    @testset "qr(dA) \\ b, elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
        A = rand(elty, m, n)
        b = rand(elty, m)
        B = rand(elty, m, p)
        dA, db, dB = ROCArray(A), ROCArray(b), ROCArray(B)

        @test Array(qr(dA) \ db) ≈ qr(A) \ b
        @test Array(qr(dA) \ dB) ≈ qr(A) \ B
    end

    @testset "qr(dA) \\ b mixed eltypes" begin
        A = rand(Float32, m, n)
        b = rand(Float64, m)
        B = rand(Float64, m, p)
        dA, db, dB = ROCArray(A), ROCArray(b), ROCArray(B)

        @test Array(qr(dA) \ db) ≈ qr(A) \ b rtol=sqrt(eps(Float32))
        @test Array(qr(dA) \ dB) ≈ qr(A) \ B rtol=sqrt(eps(Float32))
    end
end

@testset "geqrf! -- omgqr!" begin
    @testset "elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
        A = rand(elty, m, n)
        dA = ROCArray(A)
        dA, τ = rocSOLVER.geqrf!(dA)
        rocSOLVER.orgqr!(dA, τ)
        @test dA' * dA ≈ I
    end
end

@testset "ormqr!" begin
    @testset "elty = $elty" for elty in (Float32, Float64, ComplexF32, ComplexF64)
        @testset "side = $side" for side in ('L', 'R')
            @testset "trans = $trans" for (trans, op) in (
                ('N', identity), ('T', transpose), ('C', adjoint),
            )
                elty <: Real && trans == 'C' && continue
                elty <: Complex && trans == 'T' && continue

                dA = ROCArray(rand(elty, m, n))
                dA, dτ = rocSOLVER.geqrf!(dA)

                dI = ROCArray(Matrix{elty}(I, m, m))
                dH = rocSOLVER.ormqr!(side, 'N', dA, dτ, dI)
                @test dH' * dH ≈ I

                C = side == 'L' ? rand(elty, m, n) : rand(elty, n, m)
                dC = ROCArray(C)
                dD = side == 'L' ? op(dH) * dC : dC * op(dH)

                rocSOLVER.ormqr!(side, trans, dA, dτ, dC)
                @test dC ≈ dD
            end
        end
    end
end

# the blocked application of the reflectors (used for very tall matrices), compared against
# LAPACK for arbitrary reflectors, including some with τ = 0
@testset "blocked ormqr! and orgqr! elty = $elty" for elty in (Float32, Float64, ComplexF32, ComplexF64)
    trans_types = elty <: Real ? ('N', 'T', 'C') : ('N', 'C')
    @testset "size = $((r, c))" for (r, c) in ((m, n), (n, m), (n, n))
        k = min(r, c)
        A = rand(elty, r, c)
        τ = rand(elty, k)
        τ[[1, k ÷ 2]] .= 0
        dA, dτ = ROCArray(A), ROCArray(τ)
        @testset "blocksize = $blocksize" for blocksize in (1, 3, 64)
            @testset "trans = $trans" for trans in trans_types
                # LAPACK only accepts 'C' for complex matrices
                ref_trans = elty <: Real && trans == 'C' ? 'T' : trans

                B = rand(elty, r, 4)
                dB = ROCArray(B)
                rocSOLVER.ormqr!('L', trans, dA, dτ, dB; blocksize)
                @test Array(dB) ≈ LAPACK.ormqr!('L', ref_trans, copy(A), τ, copy(B))

                B = rand(elty, 4, r)
                dB = ROCArray(B)
                rocSOLVER.ormqr!('R', trans, dA, dτ, dB; blocksize)
                @test Array(dB) ≈ LAPACK.ormqr!('R', ref_trans, copy(A), τ, copy(B))

                b = rand(elty, r)
                db = ROCArray(b)
                rocSOLVER.ormqr!('L', trans, dA, dτ, db; blocksize)
                @test Array(db) ≈ LAPACK.ormqr!('L', ref_trans, copy(A), τ, copy(b))

                db = ROCArray([b; 0])
                rocSOLVER.ormqr!('L', trans, dA, dτ, view(db, 1:1:r); blocksize)
                @test Array(db)[1:r] ≈ LAPACK.ormqr!('L', ref_trans, copy(A), τ, copy(b))
            end

            # rocSOLVER.orgqr! needs at most as many columns as rows
            Q = LAPACK.orgqr!(copy(A), τ)[:, 1:k]
            @test Array(rocSOLVER.orgqr!(dA[:, 1:k], dτ; blocksize)) ≈ Q
            # fewer reflectors than columns of Q
            @test Array(rocSOLVER.orgqr!(dA[:, 1:k], dτ[1:k-2]; blocksize)) ≈
                  LAPACK.orgqr!(copy(A), τ[1:k-2])[:, 1:k]
        end
    end

    # strided inputs and outputs
    A = rand(elty, m + 2, n + 1)
    τ = rand(elty, n)
    dA, dτ = ROCArray(A), ROCArray(τ)
    B = rand(elty, m + 3, 5)
    dB = ROCArray(B)
    rocSOLVER.ormqr!('L', 'N', view(dA, 2:m+1, 2:n+1), dτ, view(dB, 2:m+1, 2:4); blocksize=3)
    B[2:m+1, 2:4] = LAPACK.ormqr!('L', 'N', A[2:m+1, 2:n+1], τ, B[2:m+1, 2:4])
    @test Array(dB) ≈ B
    rocSOLVER.orgqr!(view(dA, 2:m+1, 2:n+1), dτ; blocksize=3)
    A[2:m+1, 2:n+1] = LAPACK.orgqr!(A[2:m+1, 2:n+1], τ)
    @test Array(dA) ≈ A

    # tall matrices take the blocked path by default
    if elty == Float32
        F, τ = rocSOLVER.geqrf!(ROCArray(rand(elty, 2^15, 4)))
        hF, hτ = Array(F), Array(τ)
        @test Array(rocSOLVER.orgqr!(copy(F), τ)) ≈ LAPACK.orgqr!(copy(hF), hτ)
        C = rand(elty, 2^15, 2)
        @test Array(rocSOLVER.ormqr!('L', 'T', F, τ, ROCArray(C))) ≈
              LAPACK.ormqr!('L', 'T', hF, hτ, copy(C))
    end
end
