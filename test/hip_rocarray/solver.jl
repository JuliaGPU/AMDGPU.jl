using Test
using AMDGPU
using AMDGPU: ROCArray, @allowscalar
using LinearAlgebra

@assert AMDGPU.functional(:rocsolver)

@testset "rocSOLVER" begin

using AMDGPU.rocSOLVER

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

@testset "potrf! -- potrs!" begin
    @testset "elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
        A    = rand(elty,n,n)
        A    = A*A' + I
        B    = rand(elty,n,p)
        d_A  = ROCArray(A)
        d_B  = ROCArray(B)

        LAPACK.potrf!('L',d_A)
        LAPACK.potrs!('U',d_A,d_B)
        LAPACK.potrf!('L',A)
        LAPACK.potrs!('U',A,B)
        @test B ≈ collect(d_B)
    end

    @testset "elty = $elty strided" for elty in [Float32, Float64, ComplexF32, ComplexF64]
        A    = rand(elty,n*2,n*2)
        A    = A*A' + I
        B    = rand(elty,n,p)
        d_A  = view(ROCArray(A),1:n,1:n)
        d_B  = ROCArray(B)

        LAPACK.potrf!('L',d_A)
        LAPACK.potrs!('U',copy(d_A),d_B)
        LAPACK.potrf!('L',view(A,1:n,1:n))
        LAPACK.potrs!('U',copy(view(A,1:n,1:n)),B)
        @test B ≈ collect(d_B)
    end
end


@testset "cholesky \\ b" begin
    @testset "elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
        A = rand(elty, n, n); A = A * A' + n * I
        b = rand(elty, n)
        B = rand(elty, n, p)
        dA, db, dB = ROCArray(A), ROCArray(b), ROCArray(B)

        @test Array(cholesky(dA) \ db) ≈ cholesky(A) \ b
        @test Array(cholesky(dA) \ dB) ≈ cholesky(A) \ B
    end

    @testset "mixed eltypes" begin
        A = rand(Float32, n, n); A = A * A' + n * I
        b = rand(Float64, n)
        B = rand(Float64, n, p)
        dA, db, dB = ROCArray(A), ROCArray(b), ROCArray(B)

        @test Array(cholesky(dA) \ db) ≈ cholesky(A) \ b rtol=sqrt(eps(Float32))
        @test Array(cholesky(dA) \ dB) ≈ cholesky(A) \ B rtol=sqrt(eps(Float32))
    end
end

@testset "lu \\ b" begin
    @testset "elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
        A = rand(elty, n, n)
        b = rand(elty, n)
        B = rand(elty, n, p)
        dA, db, dB = ROCArray(A), ROCArray(b), ROCArray(B)

        @test Array(lu(dA) \ db) ≈ lu(A) \ b
        @test Array(lu(dA) \ dB) ≈ lu(A) \ B
    end

    @testset "mixed eltypes" begin
        A = rand(Float32, n, n)
        b = rand(Float64, n)
        B = rand(Float64, n, p)
        dA, db, dB = ROCArray(A), ROCArray(b), ROCArray(B)

        @test Array(lu(dA) \ db) ≈ lu(A) \ b rtol=sqrt(eps(Float32))
        @test Array(lu(dA) \ dB) ≈ lu(A) \ B rtol=sqrt(eps(Float32))
    end

    @testset "check kwarg" begin
        dS = ROCArray(zeros(Float32, n, n))
        @test_throws LinearAlgebra.SingularException lu(dS)
        @test_nowarn lu(dS; check=false)
        @test_nowarn lu!(copy(dS); allowsingular=true)
        if VERSION >= v"1.12.0-DEV.0"
            @test_nowarn lu(dS; allowsingular=true)
        end
    end
end

@testset "sytrf!" begin
    @testset "elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
        A = rand(elty,n,n)
        A = A + A'
        d_A = ROCArray(A)
        d_A,d_ipiv,info = rocSOLVER.sytrf!('U',d_A)
        LinearAlgebra.checknonsingular(info)
        h_A = collect(d_A)
        h_ipiv = collect(d_ipiv)
        A, ipiv = LAPACK.sytrf!('U',A)
        @test ipiv == h_ipiv
        @test A ≈ h_A
    end
end

@testset "geblttrf! -- geblttrs!" begin
    @testset "elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
        @testset "n = $n" for n in (1, ) # 8, 16)
            @testset "nblocks = $nblocks" for nblocks in (4, 8, 16, 32)
                nrhs = 1
                p = n * nblocks
                A = rand(elty, n, n, nblocks-1)
                B = rand(elty, n, n, nblocks)
                C = rand(elty, n, n, nblocks-1)
                R = rand(elty, n, nblocks, nrhs)

                M = zeros(elty, p, p)
                RHS = zeros(elty, p, nrhs)
                for k in 1:nblocks
                    offset = (k-1)*n
                    for i = 1:n
                        for j = 1:n
                            M[offset+i,offset+j] = B[i,j,k]
                            if k < nblocks
                                M[offset+n+i,offset+j] = A[i,j,k]
                                M[offset+i,offset+n+j] = C[i,j,k]
                            end
                        end
                        for j = 1:nrhs
                            RHS[offset+i,j] = R[i,k,j]
                        end
                    end
                end

                d_A = ROCArray(A)
                d_B = ROCArray(B)
                d_C = ROCArray(C)
                d_R = ROCArray(R)
                rocSOLVER.geblttrf!(d_A, d_B, d_C)

                L = zeros(elty, p, p)
                U = zeros(elty, p, p)
                B2 = collect(d_B)
                C2 = collect(d_C)
                for k in 1:nblocks
                    offset = (k-1)*n
                    for i = 1:n
                        for j = 1:n
                            if i == j
                                U[offset+i,offset+j] = one(elty)
                            end
                            L[offset+i,offset+j] = B2[i,j,k]
                            if k < nblocks
                                L[offset+n+i,offset+j] = A[i,j,k]
                                U[offset+i,offset+n+j] = C2[i,j,k]
                            end

                        end
                    end
                end
                N = L * U
                @test N ≈ M

                X = N \ RHS
                Y = similar(R)
                for k in 1:nblocks
                    for i = 1:n
                        for j = 1:nrhs
                            l = (k-1)*n + i
                            Y[i, k, j] = X[l,j]
                        end
                    end
                end
                rocSOLVER.geblttrs!(d_A, d_B, d_C, d_R)
                @test Y ≈ collect(d_R)
            end
        end
    end
end

@testset "gebrd!" begin
    @testset "elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
        A                             = rand(elty,m,n)
        d_A                           = ROCArray(A)
        d_A, d_D, d_E, d_tauq, d_taup = rocSOLVER.gebrd!(d_A)
        h_A                           = collect(d_A)
        h_D                           = collect(d_D)
        h_E                           = collect(d_E)
        h_tauq                        = collect(d_tauq)
        h_taup                        = collect(d_taup)
        A,d,e,q,p                     = LAPACK.gebrd!(A)
        @test A ≈ h_A
        @test d ≈ h_D
        @test e[min(m,n)-1] ≈ h_E[min(m,n)-1]
        @test q ≈ h_tauq
        @test p ≈ h_taup
    end
end

@testset "gesvd!" begin
    @testset "elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
        A = rand(elty,m,n)
        d_A = ROCMatrix(A)
        U, Σ, Vt = rocSOLVER.gesvd!('A', 'A', d_A)
        @test A ≈ collect(U[:,1:n] * Diagonal(Σ) * Vt)

        for jobu in ('A', 'S', 'N', 'O')
            for jobvt in ('A', 'S', 'N', 'O')
                (jobu == 'A') && (jobvt == 'A') && continue
                (jobu == 'O') && (jobvt == 'O') && continue
                d_A = ROCMatrix(A)
                U2, Σ2, Vt2 = rocSOLVER.gesvd!(jobu, jobvt, d_A)
                @test Σ ≈ Σ2
            end
        end
    end
end

@testset "getrf_batched! -- getri_batched!" begin
    @testset "elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
        bA = [rand(elty, m, m) for i in 1:n]
        d_bA = ROCMatrix{elty}[]
        for i in 1:n
            push!(d_bA, ROCMatrix(bA[i]))
        end

        d_ipiv, flags, d_bA = rocSOLVER.getrf_batched!(d_bA)
        h_bA = [collect(d_bA[i]) for i in 1:n]

        ipiv = Vector{Int64}[]
        for i = 1:n
            _, ipiv_i, info = LinearAlgebra.LAPACK.getrf!(bA[i])
            push!(ipiv, ipiv_i)
            @test bA[i] ≈ h_bA[i]
        end

        d_ipiv, flags, d_bA = rocSOLVER.getri_batched!(d_bA, d_ipiv)
        h_bA = [collect(d_bA[i]) for i in 1:n]
        for i = 1:n
            LinearAlgebra.LAPACK.getri!(bA[i], ipiv[i])
            @test bA[i] ≈ h_bA[i]
        end
    end
end

@testset "gesvdj!" begin
    @testset "elts = ($elty, $tol_type)" for (elty, tol_type) in [
        (ComplexF64, Float64),
        (ComplexF32, Float32),
        (Float64, Float64),
        (Float32, Float32),
    ]
        A = rand(elty, m, n)
        k = min(m, n)
        refS = svdvals(A)

        # economy factorization (default job modes)
        U, S, Vt, residual, n_sweeps, info = AMDGPU.rocSOLVER.gesvdj!(ROCMatrix(A))
        @test info == 0
        @test size(U) == (m, k) && size(Vt) == (k, n)
        @test Vector(S) ≈ refS
        @test U * Diagonal(S) * Vt ≈ ROCMatrix(A)

        # full factorization
        U, S, Vt, = AMDGPU.rocSOLVER.gesvdj!(ROCMatrix(A); jobu='A', jobvt='A')
        @test size(U) == (m, m) && size(Vt) == (n, n)
        @test Array(U)[:, 1:k] * Diagonal(Vector(S)) * Array(Vt)[1:k, :] ≈ A

        # singular values only
        U, S, Vt, = AMDGPU.rocSOLVER.gesvdj!(ROCMatrix(A); jobu='N', jobvt='N')
        @test U === C_NULL && Vt === C_NULL
        @test Vector(S) ≈ refS
    end
end

@testset "SVD with outputs, elty = $elty, $(sz[1])×$(sz[2])" for
        elty in [Float32, Float64, ComplexF32, ComplexF64], sz in ((m, n), (n, m))
    R = real(elty)
    A = rand(elty, sz...)
    k = minimum(sz)
    refS = svdvals(A)
    shapes = (((sz[1], k), (k, sz[2])), ((sz[1], sz[1]), (sz[2], sz[2])),
              ((sz[1], k), (sz[2], sz[2])), ((sz[1], 0), (0, sz[2])), ((sz[1], k), (0, sz[2])))
    @testset "$f" for f in (rocSOLVER.gesvd!, rocSOLVER.gesvdj!, rocSOLVER.gesdd!)
        for (szU, szVt) in shapes
            dS, dU, dVt = ROCVector{R}(undef, k), ROCMatrix{elty}(undef, szU), ROCMatrix{elty}(undef, szVt)
            U, S, Vt = f(ROCMatrix(A), dS, dU, dVt)
            @test U === dU && S === dS && Vt === dVt
            @test Vector(S) ≈ refS
            if !isempty(U) && !isempty(Vt)
                @test Array(U)[:, 1:k] * Diagonal(refS) * Array(Vt)[1:k, :] ≈ A
            end
        end
        @test_throws DimensionMismatch f(ROCMatrix(A), ROCVector{R}(undef, k - 1),
                                         ROCMatrix{elty}(undef, sz[1], k), ROCMatrix{elty}(undef, k, sz[2]))
        @test_throws DimensionMismatch f(ROCMatrix(A), ROCVector{R}(undef, k),
                                         ROCMatrix{elty}(undef, sz[1], k + 1), ROCMatrix{elty}(undef, k, sz[2]))
    end

    # gesvd! can overwrite A with the singular vectors
    dA = ROCMatrix(A)
    if sz[1] >= sz[2]
        U, S, Vt = rocSOLVER.gesvd!(dA, ROCVector{R}(undef, k), dA, ROCMatrix{elty}(undef, k, sz[2]))
        @test U === dA
    else
        U, S, Vt = rocSOLVER.gesvd!(dA, ROCVector{R}(undef, k), ROCMatrix{elty}(undef, sz[1], k), dA)
        @test Vt === dA
    end
    @test Array(U) * Diagonal(Vector(S)) * Array(Vt) ≈ A
    # gesvdj! and gesdd! cannot overwrite A with the singular vectors
    for f in (rocSOLVER.gesvdj!, rocSOLVER.gesdd!)
        dA = ROCMatrix(A)
        @test_throws ArgumentError f(dA, ROCVector{R}(undef, k),
                                     sz[1] >= sz[2] ? dA : ROCMatrix{elty}(undef, sz[1], k),
                                     sz[1] >= sz[2] ? ROCMatrix{elty}(undef, k, sz[2]) : dA)
    end

    # gesdd! with LAPACK's job characters
    U, S, Vt = rocSOLVER.gesdd!('S', 'S', ROCMatrix(A))
    @test Array(U) * Diagonal(Vector(S)) * Array(Vt) ≈ A
    U, S, Vt = rocSOLVER.gesdd!('A', 'A', ROCMatrix(A))
    @test size(U) == (sz[1], sz[1]) && size(Vt) == (sz[2], sz[2])
    @test Array(U)[:, 1:k] * Diagonal(Vector(S)) * Array(Vt)[1:k, :] ≈ A
    U, S, Vt = rocSOLVER.gesdd!('N', 'N', ROCMatrix(A))
    @test U === C_NULL && Vt === C_NULL && Vector(S) ≈ refS
    @test_throws ArgumentError rocSOLVER.gesdd!('O', 'N', ROCMatrix(A))

    # allocated outputs
    U, S, Vt = rocSOLVER.gesvd!(ROCMatrix(A))
    @test Array(U) * Diagonal(Vector(S)) * Array(Vt) ≈ A

    # check = false skips reading the status
    U, S, Vt = rocSOLVER.gesvdj!(ROCMatrix(A), ROCVector{R}(undef, k), ROCMatrix{elty}(undef, sz[1], k),
                                 ROCMatrix{elty}(undef, k, sz[2]); check = false)
    @test Array(U) * Diagonal(Vector(S)) * Array(Vt) ≈ A
    @test_throws LAPACKException rocSOLVER.gesvdj!(ROCMatrix(randn(elty, 64, 64)), ROCVector{R}(undef, 64),
                                                   ROCMatrix{elty}(undef, 64, 64), ROCMatrix{elty}(undef, 64, 64);
                                                   max_sweeps = 1)

    @testset "$f" for f in (rocSOLVER.gesvd!, rocSOLVER.gesvdj!, rocSOLVER.gesdd!)
        # views into larger arrays as outputs: the leading dimensions differ from the sizes
        pS = ROCVector{R}(undef, k + 3)
        pU = ROCMatrix{elty}(undef, sz[1] + 2, k + 1)
        pVt = ROCMatrix{elty}(undef, k + 2, sz[2] + 1)
        dS, dU, dVt = view(pS, 2:k+1), view(pU, 2:sz[1]+1, 1:k), view(pVt, 1:k, 2:sz[2]+1)
        U, S, Vt = f(ROCMatrix(A), dS, dU, dVt)
        @test U === dU && S === dS && Vt === dVt
        @test Vector(S) ≈ refS
        @test Array(U) * Diagonal(refS) * Array(Vt) ≈ A
        # non-unit strides are rejected
        @test_throws ErrorException f(ROCMatrix(A), view(ROCVector{R}(undef, 2k), 1:2:2k),
                                      ROCMatrix{elty}(undef, sz[1], k), ROCMatrix{elty}(undef, k, sz[2]))

        # the default of check comes from check_info!
        U, S, Vt = rocSOLVER.check_info!(false) do
            f(ROCMatrix(A), ROCVector{R}(undef, k), ROCMatrix{elty}(undef, sz[1], k),
              ROCMatrix{elty}(undef, k, sz[2]))
        end
        @test Array(U) * Diagonal(Vector(S)) * Array(Vt) ≈ A

        # empty A
        U, S, Vt = f(ROCMatrix{elty}(undef, 0, sz[2]), ROCVector{R}(undef, 0),
                     ROCMatrix{elty}(undef, 0, 0), ROCMatrix{elty}(undef, 0, sz[2]))
        @test isempty(S) && size(U) == (0, 0) && size(Vt) == (0, sz[2])
    end
end

@testset "syevd!/heevd! with outputs, elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
    R = real(elty)
    evd! = elty <: Real ? rocSOLVER.syevd! : rocSOLVER.heevd!
    H = rand(elty, m, m); H = H + H'
    refW = eigvals(Hermitian(H))
    for uplo in ('U', 'L')
        B = uplo == 'U' ? triu(H) : tril(H)
        dW, dV = ROCVector{R}(undef, m), ROCMatrix{elty}(undef, m, m)
        W, V = evd!(ROCMatrix(B), dW, dV; uplo)
        @test W === dW && V === dV
        @test Vector(W) ≈ refW
        @test H * Array(V) ≈ Array(V) * Diagonal(refW)
        # the eigenvectors overwrite A
        dA = ROCMatrix(B)
        W, V = evd!(dA, ROCVector{R}(undef, m), dA; uplo)
        @test V === dA
        @test H * Array(V) ≈ Array(V) * Diagonal(refW)
        W, V = evd!(ROCMatrix(B), ROCVector{R}(undef, m), ROCMatrix{elty}(undef, 0, 0); uplo)
        @test Vector(W) ≈ refW
    end
    W, V = evd!(ROCMatrix(H))
    @test H * Array(V) ≈ Array(V) * Diagonal(refW)
    @test_throws DimensionMismatch evd!(ROCMatrix(H), ROCVector{R}(undef, m - 1))
    @test_throws DimensionMismatch evd!(ROCMatrix(H), ROCVector{R}(undef, m), ROCMatrix{elty}(undef, m, m - 1))
    @test_throws LAPACKException evd!(ROCMatrix(fill(elty(NaN), m, m)), ROCVector{R}(undef, m),
                                      ROCMatrix{elty}(undef, m, m))

    # views into larger arrays as outputs
    dW = view(ROCVector{R}(undef, m + 2), 2:m+1)
    dV = view(ROCMatrix{elty}(undef, m + 3, m + 1), 2:m+1, 1:m)
    W, V = evd!(ROCMatrix(H), dW, dV)
    @test W === dW && V === dV
    @test Vector(W) ≈ refW
    @test H * Array(V) ≈ Array(V) * Diagonal(refW)
    # A itself as a view
    dA = view(ROCMatrix{elty}(undef, m + 1, m), 1:m, 1:m)
    copyto!(dA, ROCMatrix(H))
    W, V = evd!(dA, ROCVector{R}(undef, m), dA)
    @test H * Array(V) ≈ Array(V) * Diagonal(refW)

    # the default of check comes from check_info!
    W, V = rocSOLVER.check_info!(false) do
        evd!(ROCMatrix(H), ROCVector{R}(undef, m), ROCMatrix{elty}(undef, m, m))
    end
    @test Vector(W) ≈ refW

    # empty A
    W, V = evd!(ROCMatrix{elty}(undef, 0, 0))
    @test isempty(W) && size(V) == (0, 0)
end

@testset "Hermitian eigensolvers, elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
    R = real(elty)
    real_elty = elty <: Real
    ev! = real_elty ? rocSOLVER.syev! : rocSOLVER.heev!
    evj! = real_elty ? rocSOLVER.syevj! : rocSOLVER.heevj!
    evx! = real_elty ? rocSOLVER.syevx! : rocSOLVER.heevx!
    H = rand(elty, m, m); H = H + H'
    refW = eigvals(Hermitian(H))
    iseig(W, V) = H * Array(V) ≈ Array(V) * Diagonal(Vector(W))

    @testset "$f with outputs" for f in (ev!, evj!, evx!)
        for uplo in ('U', 'L')
            B = uplo == 'U' ? triu(H) : tril(H)
            dW, dV = ROCVector{R}(undef, m), ROCMatrix{elty}(undef, m, m)
            r = f(ROCMatrix(B), dW, dV; uplo)
            W, V = r
            @test W === dW && V === dV
            f === evx! && @test r[3] == m
            @test Vector(W) ≈ refW
            @test iseig(W, V)
            W, = f(ROCMatrix(B), ROCVector{R}(undef, m), ROCMatrix{elty}(undef, 0, 0); uplo)
            @test Vector(W) ≈ refW
        end
        W, V = f(ROCMatrix(H))
        @test iseig(W, V)
        @test_throws DimensionMismatch f(ROCMatrix(H), ROCVector{R}(undef, m - 1))
        @test_throws DimensionMismatch f(ROCMatrix(H), ROCVector{R}(undef, m), ROCMatrix{elty}(undef, m, m - 1))
    end

    @testset "$f with an empty A" for f in (ev!, evj!, evx!)
        r = f(ROCMatrix{elty}(undef, 0, 0))
        @test isempty(r[1]) && size(r[2]) == (0, 0)
        f === evx! && @test r[3] == 0
        r = f(ROCMatrix{elty}(undef, 0, 0), ROCVector{R}(undef, 0), ROCMatrix{elty}(undef, 0, 0))
        @test isempty(r[1])
    end
    W, V, residual, n_sweeps, info = evj!('U', ROCMatrix{elty}(undef, 0, 0))
    @test isempty(W) && info == 0 && n_sweeps == 0

    @testset "eigenvectors overwrite A" begin
        for f in (ev!, evj!)
            dA = ROCMatrix(H)
            W, V = f(dA, ROCVector{R}(undef, m), dA)
            @test V === dA && iseig(W, V)
        end
        dA = ROCMatrix(H)
        @test_throws ArgumentError evx!(dA, ROCVector{R}(undef, m), dA)
    end

    @testset "allocating forms" begin
        W, V = ev!('U', ROCMatrix(H))
        @test Vector(W) ≈ refW && iseig(W, V)
        W, V, residual, n_sweeps, info = evj!('L', ROCMatrix(H))
        @test Vector(W) ≈ refW && iseig(W, V)
        @test info == 0 && n_sweeps ≥ 1 && residual isa R
        W, V, residual, n_sweeps, info = evj!('U', ROCMatrix(H); check = false)
        @test residual isa ROCVector{R} && n_sweeps isa ROCVector{Cint} && info isa ROCVector{Cint}
        @test Vector(W) ≈ refW
        W, Z, k = evx!('V', 'A', 'U', ROCMatrix(H))
        @test k == m && Vector(W) ≈ refW && iseig(W, Z)
        W, Z, k = evx!('N', 'I', 'U', ROCMatrix(H); il = 2, iu = 5)
        @test Z === C_NULL && k == 4 && sort(Vector(W)[1:k]) ≈ refW[2:5]
        @test_throws ArgumentError evx!('V', 'X', 'U', ROCMatrix(H))
        @test_throws ArgumentError evx!('V', 'V', 'U', ROCMatrix(H))   # vl = vu = 0
    end

    @testset "Jacobi without sorting" begin
        W, V = evj!(ROCMatrix(H), ROCVector{R}(undef, m), ROCMatrix{elty}(undef, m, m); sort = false)
        @test sort(Vector(W)) ≈ refW && iseig(W, V)
        @test_throws LAPACKException evj!(ROCMatrix(randn(elty, 64, 64) |> X -> X + X'),
                                          ROCVector{R}(undef, 64), ROCMatrix{elty}(undef, 64, 64);
                                          max_sweeps = 1)
    end

    @testset "subsets of the eigenvalues" begin
        for uplo in ('U', 'L')
            B = uplo == 'U' ? triu(H) : tril(H)
            # by index
            W, Z, k = evx!(ROCMatrix(B), ROCVector{R}(undef, m), ROCMatrix{elty}(undef, m, m);
                           uplo, irange = 3:6)
            @test k == 4
            Wk, Zk = Vector(W)[1:k], Array(Z)[:, 1:k]
            p = sortperm(Wk)
            @test Wk[p] ≈ refW[3:6]
            @test H * Zk ≈ Zk * Diagonal(Wk)
            # by value, with bounds between eigenvalues
            vl, vu = (refW[2] + refW[3]) / 2, (refW[6] + refW[7]) / 2
            W, Z, k = evx!(ROCMatrix(B), ROCVector{R}(undef, m), ROCMatrix{elty}(undef, m, m);
                           uplo, vl, vu)
            @test k == 4
            Wk, Zk = Vector(W)[1:k], Array(Z)[:, 1:k]
            @test sort(Wk) ≈ refW[3:6]
            @test H * Zk ≈ Zk * Diagonal(Wk)
            # values only
            W, _, k = evx!(ROCMatrix(B), ROCVector{R}(undef, m), ROCMatrix{elty}(undef, 0, 0);
                           uplo, irange = 1:2)
            @test k == 2 && sort(Vector(W)[1:k]) ≈ refW[1:2]
        end
        @test_throws ArgumentError evx!(ROCMatrix(H); irange = 0:2)
        @test_throws ArgumentError evx!(ROCMatrix(H); vl = -Inf, vu = 1)
        @test_throws ArgumentError evx!(ROCMatrix(H); vl = 1)
        @test_throws ArgumentError evx!(ROCMatrix(H); irange = 1:2, vl = 0, vu = 1)
    end

    @testset "failures" begin
        nanH = fill(elty(NaN), m, m)
        @test_throws LAPACKException ev!('U', ROCMatrix(nanH))
        @test_throws LAPACKException ev!(ROCMatrix(nanH), ROCVector{R}(undef, m), ROCMatrix{elty}(undef, m, m))
    end
end

@testset "batched SVD, elty = $elty, $(sz[1])×$(sz[2])" for
        elty in [Float32, Float64, ComplexF32, ComplexF64], sz in ((m, n), (n, m))
    R = real(elty)
    b = 3
    A = rand(elty, sz..., b)
    k = minimum(sz)
    refS = stack(svdvals(A[:, :, i]) for i in 1:b)
    function check_svd(U, S, Vt)
        hU, hS, hVt = Array(U), Array(S), Array(Vt)
        @test hS ≈ refS
        for i in 1:b
            @test hU[:, 1:k, i] * Diagonal(hS[:, i]) * hVt[1:k, :, i] ≈ A[:, :, i]
        end
    end
    pointers(A) = [ROCMatrix(A[:, :, i]) for i in 1:b]
    shapes = (((sz[1], k), (k, sz[2])), ((sz[1], sz[1]), (sz[2], sz[2])), ((sz[1], k), (sz[2], sz[2])))
    @testset "$kind" for kind in (:pointers, :strided)
        batch = kind === :pointers ? pointers : ROCArray
        gesvd = kind === :pointers ? rocSOLVER.gesvd_batched! : rocSOLVER.gesvd_strided_batched!
        gesdd = kind === :pointers ? rocSOLVER.gesdd_batched! : rocSOLVER.gesdd_strided_batched!
        gesvdj = kind === :pointers ? rocSOLVER.gesvdj_batched! : rocSOLVER.gesvdj_strided_batched!
        @testset "$f with outputs" for f in (gesvd, gesdd, gesvdj)
            for (szU, szVt) in shapes
                dS, dU, dVt = ROCMatrix{R}(undef, k, b), ROCArray{elty}(undef, szU..., b),
                              ROCArray{elty}(undef, szVt..., b)
                U, S, Vt = f(batch(A), dS, dU, dVt)
                @test U === dU && S === dS && Vt === dVt
                check_svd(U, S, Vt)
            end
            U, S, Vt = f(batch(A), ROCMatrix{R}(undef, k, b), ROCArray{elty}(undef, sz[1], 0, b),
                         ROCArray{elty}(undef, 0, sz[2], b))
            @test Array(S) ≈ refS
            @test_throws DimensionMismatch f(batch(A), ROCMatrix{R}(undef, k, b - 1),
                                             ROCArray{elty}(undef, sz[1], k, b), ROCArray{elty}(undef, k, sz[2], b))
            @test_throws DimensionMismatch f(batch(A), ROCMatrix{R}(undef, k, b),
                                             ROCArray{elty}(undef, sz[1], k, b - 1), ROCArray{elty}(undef, k, sz[2], b))
            f === gesvdj || check_svd(f(batch(A))...)
        end
        @testset "allocating forms" begin
            check_svd(gesvd('S', 'S', batch(A))...)
            U, S, Vt = gesdd('A', 'A', batch(A))
            @test size(U) == (sz[1], sz[1], b) && size(Vt) == (sz[2], sz[2], b)
            check_svd(U, S, Vt)
            U, S, Vt = gesvd('N', 'N', batch(A))
            @test U === C_NULL && Vt === C_NULL && Array(S) ≈ refS
            U, S, Vt, residual, n_sweeps, info = gesvdj(batch(A))
            check_svd(U, S, Vt)
            @test info == zeros(Cint, b) && length(residual) == length(n_sweeps) == b
            U, S, Vt, residual, n_sweeps, info = gesvdj(batch(A); jobu = 'N', jobvt = 'N', check = false)
            @test U === C_NULL && info isa ROCVector{Cint} && Array(S) ≈ refS
            @test_throws ArgumentError gesdd('O', 'N', batch(A))
            @test_throws ArgumentError gesvdj(batch(A); jobu = 'O')
        end
        @testset "failures" begin
            nanA = fill(elty(NaN), sz..., b)
            @test_throws LAPACKException gesvd('S', 'S', batch(nanA))
            J = randn(elty, 32, 32, b)
            @test_throws LAPACKException gesvdj(batch(J), ROCMatrix{R}(undef, 32, b),
                                                ROCArray{elty}(undef, 32, 32, b),
                                                ROCArray{elty}(undef, 32, 32, b); max_sweeps = 1)
        end
    end

    # a strided batch can be overwritten with its singular vectors
    dA = ROCArray(A)
    if sz[1] >= sz[2]
        U, S, Vt = rocSOLVER.gesvd_strided_batched!(dA, ROCMatrix{R}(undef, k, b), dA, ROCArray{elty}(undef, k, sz[2], b))
        @test U === dA
    else
        U, S, Vt = rocSOLVER.gesvd_strided_batched!(dA, ROCMatrix{R}(undef, k, b), ROCArray{elty}(undef, sz[1], k, b), dA)
        @test Vt === dA
    end
    check_svd(U, S, Vt)

    # empty matrices, and an empty strided batch
    for (szA, nb) in (((0, sz[2]), b), ((sz[1], 0), b), (sz, 0))
        kA = minimum(szA)
        for (f, g) in ((rocSOLVER.gesvd_batched!, rocSOLVER.gesvd_strided_batched!),
                       (rocSOLVER.gesdd_batched!, rocSOLVER.gesdd_strided_batched!),
                       (rocSOLVER.gesvdj_batched!, rocSOLVER.gesvdj_strided_batched!))
            outs = () -> (ROCMatrix{R}(undef, kA, nb), ROCArray{elty}(undef, szA[1], kA, nb),
                          ROCArray{elty}(undef, kA, szA[2], nb))
            U, S, Vt = g(ROCArray{elty}(undef, szA..., nb), outs()...)
            @test size(S) == (kA, nb)
            nb > 0 && (U, S, Vt = f([ROCMatrix{elty}(undef, szA...) for _ in 1:nb], outs()...))
            @test size(S) == (kA, nb)
        end
        U, S, Vt, residual, n_sweeps, info = rocSOLVER.gesvdj_strided_batched!(ROCArray{elty}(undef, szA..., nb))
        @test info == zeros(Cint, nb) && n_sweeps == zeros(Cint, nb)
    end

    # the matrices of a pointer batch must agree
    @test_throws DimensionMismatch rocSOLVER.gesvd_batched!([ROCMatrix(A[:, :, 1]), ROCMatrix(A[1:end-1, :, 2])])
    @test_throws ArgumentError rocSOLVER.gesvd_batched!(ROCMatrix{elty}[])
end

@testset "gesvdx, elty = $elty, $(sz[1])×$(sz[2])" for
        elty in [Float32, Float64, ComplexF32, ComplexF64], sz in ((m, n), (n, m), (m, 1), (1, n))
    R = real(elty)
    k = minimum(sz)
    A = rand(elty, sz...)
    refS = svdvals(A)
    function check_vectors(U, S, Vt, idx)
        hU, hVt = Array(U)[:, 1:length(idx)], Array(Vt)[1:length(idx), :]
        @test hU' * hU ≈ I
        @test hVt * hVt' ≈ I
        @test hU' * A * hVt' ≈ Diagonal(Array(S)[1:length(idx)])
    end

    # all singular values
    U, S, Vt, nsv = rocSOLVER.gesvdx!(ROCMatrix(A))
    @test nsv == k
    @test Array(S) ≈ refS
    check_vectors(U, S, Vt, 1:k)

    # by index
    irange = k == 1 ? (1:1) : (2:k)
    dS = ROCVector{R}(undef, k)
    dU, dVt = ROCMatrix{elty}(undef, sz[1], length(irange)), ROCMatrix{elty}(undef, length(irange), sz[2])
    U, S, Vt, nsv = rocSOLVER.gesvdx!(ROCMatrix(A), dS, dU, dVt; irange)
    @test U === dU && S === dS && Vt === dVt
    @test nsv == length(irange)
    @test Array(S)[1:nsv] ≈ refS[irange]
    check_vectors(U, S, Vt, irange)
    @test_throws DimensionMismatch rocSOLVER.gesvdx!(ROCMatrix(A), dS, ROCMatrix{elty}(undef, sz[1], length(irange) - 1), dVt; irange)
    @test_throws ArgumentError rocSOLVER.gesvdx!(ROCMatrix(A), dS, dU, dVt; irange = 0:1)

    # by value, in [vl, vu)
    vl, vu = R(refS[end] / 2), R(refS[1] / 2 + refS[end] / 2)
    sel = findall(σ -> vl ≤ σ < vu, refS)
    U, S, Vt, nsv = rocSOLVER.gesvdx!(ROCMatrix(A); vl, vu)
    @test nsv == length(sel)
    @test Array(S)[1:nsv] ≈ refS[sel]
    check_vectors(U, S, Vt, sel)
    @test_throws ArgumentError rocSOLVER.gesvdx!(ROCMatrix(A); vl = -one(R), vu)
    @test_throws ArgumentError rocSOLVER.gesvdx!(ROCMatrix(A); vl)

    # LAPACK-style arguments, without singular vectors
    U, S, Vt, nsv = rocSOLVER.gesvdx!('N', 'N', 'I', ROCMatrix(A); il = 1, iu = 1)
    @test U === C_NULL && Vt === C_NULL && nsv == 1
    @test Array(S)[1] ≈ refS[1]
    U, S, Vt, nsv = rocSOLVER.gesvdx!('S', 'N', 'A', ROCMatrix(A))
    @test size(U) == (sz[1], k) && Vt === C_NULL && Array(S) ≈ refS
    @test_throws ArgumentError rocSOLVER.gesvdx!('A', 'N', 'A', ROCMatrix(A))

    # batched
    b = 3
    Ab = rand(elty, sz..., b)
    refSb = stack(svdvals(Ab[:, :, i]) for i in 1:b)
    @testset "$kind" for kind in (:pointers, :strided)
        batch = kind === :pointers ? (A -> [ROCMatrix(A[:, :, i]) for i in 1:b]) : ROCArray
        f = kind === :pointers ? rocSOLVER.gesvdx_batched! : rocSOLVER.gesvdx_strided_batched!
        U, S, Vt, nsv = f(batch(Ab))
        @test nsv == fill(k, b)
        @test Array(S) ≈ refSb
        hU, hS, hVt = Array(U), Array(S), Array(Vt)
        for i in 1:b
            @test hU[:, :, i] * Diagonal(hS[:, i]) * hVt[:, :, i] ≈ Ab[:, :, i]
        end
        U, S, Vt, nsv = f(batch(Ab), ROCMatrix{R}(undef, k, b), ROCArray{elty}(undef, sz[1], 1, b),
                          ROCArray{elty}(undef, 0, sz[2], b); irange = 1:1)
        @test nsv == ones(Int, b)
        @test Array(S)[1, :] ≈ refSb[1, :]
        U, S, Vt, nsv = f('N', 'N', 'V', batch(Ab); vl = 0, vu = R(maximum(refSb) + 1))
        @test nsv == fill(k, b) && Array(S) ≈ refSb
        @test_throws DimensionMismatch f(batch(Ab), ROCMatrix{R}(undef, k, b), ROCArray{elty}(undef, sz[1], k, b - 1),
                                         ROCArray{elty}(undef, k, sz[2], b))
    end
end

@testset "svd / svdvals" begin
    using AMDGPU.rocSOLVER: QRAlgorithm, JacobiAlgorithm

    # Regression test for JuliaGPU/AMDGPU.jl#837: `svd`/`cond` were wrong or crashed via the divide-and-conquer (`gesdd!`) path. Was intermittent, so loop a few times.
    @testset "#837 regression" begin
        cpu = randn(10, 10)
        gpu = ROCArray(cpu)
        for _ in 1:5
            @test Vector(svd(gpu).S) ≈ svd(cpu).S
            @test cond(gpu) ≈ cond(cpu)
        end
    end

    @testset "elty=$elty $(dm)x$(dn)" for elty in (Float32, Float64, ComplexF32, ComplexF64),
                                          (dm, dn) in ((8, 8), (10, 6), (6, 10))
        k = min(dm, dn)
        A = rand(elty, dm, dn)
        dA = ROCMatrix(A)
        refS = svdvals(A)

        @testset "alg=$alg" for alg in (JacobiAlgorithm(), QRAlgorithm())
            F = svd(dA; alg)
            @test Vector(F.S) ≈ refS
            @test Array(F.U) * Diagonal(Vector(F.S)) * Array(F.Vt) ≈ A
            @test size(F.U) == (dm, k) && size(F.Vt) == (k, dn)
            @test Vector(svdvals(dA; alg)) ≈ refS

            FF = svd(dA; full = true, alg)
            @test size(FF.U) == (dm, dm) && size(FF.Vt) == (dn, dn)
            @test Array(FF.U)[:, 1:k] * Diagonal(Vector(FF.S)) * Array(FF.Vt)[1:k, :] ≈ A
        end

        # svd! is destructive; the non-destructive svd leaves dA intact
        @test Vector(svd!(copy(dA)).S) ≈ refS
        @test Array(dA) ≈ A

        @test cond(dA) ≈ cond(A)
    end

    @testset "default = QR, elty = $elty" for elty in (Float32, Float64, ComplexF32, ComplexF64)
        # tall, wide, square and rank-deficient
        rankdef = rand(elty, n, n); rankdef[:, 2:2:end] .= rankdef[:, 1:2:end]
        for A in (rand(elty, m, n), rand(elty, n, m), rand(elty, n, n), rankdef)
            dA = ROCMatrix(A)
            F = svd(dA)
            @test Vector(F.S) ≈ svdvals(A)
            # rocSOLVER's cgesvd returns a non-unit singular vector for a zero singular value of a rank-deficient ComplexF32 matrix (reported upstream; the singular values and the reconstruction are fine): check the vectors of the non-zero singular values only there.
            r = (elty == ComplexF32 && A === rankdef) ? n ÷ 2 : length(F.S)
            @test collect(F.U[:, 1:r]' * F.U[:, 1:r]) ≈ I
            @test collect(F.Vt[1:r, :] * F.Vt[1:r, :]') ≈ I
            @test collect(F.U * Diagonal(F.S) * F.Vt) ≈ A
            @test Vector(svdvals(dA)) ≈ svdvals(A)
            # the default is QR iteration, also for LinearAlgebra's default singleton
            @test svdvals(dA) == svdvals(dA; alg = QRAlgorithm())
            @test svdvals!(copy(dA)) == svdvals(dA)
            @test svd(dA).U ≈ svd(dA; alg = QRAlgorithm()).U
            @test svd(dA; alg = LinearAlgebra.DivideAndConquer()).U ≈ svd(dA; alg = QRAlgorithm()).U
        end
        Z = ROCMatrix(zeros(elty, m, n))
        F = svd(Z)
        @test all(iszero, Array(F.S)) && all(iszero, Array(svdvals(Z)))
        @test collect(F.U' * F.U) ≈ I && collect(F.Vt * F.Vt') ≈ I
    end

    # The default resolves the small singular values of a graded matrix; rocSOLVER's Jacobi method works on A'A and loses those below sqrt(eps)·σ₁ (relative error ~1e-8 here, with info = 0).
    @testset "graded matrix, elty = $elty" for elty in (Float64, ComplexF64)
        k = 64
        Q = Matrix(qr(randn(elty, k, k)).Q); W = Matrix(qr(randn(elty, k, k)).Q)
        A = Q * Diagonal(10.0 .^ range(0, -20; length = k)) * W'
        dA = ROCMatrix(A)
        ref = svdvals(A)
        @test Vector(svdvals(dA)) ≈ ref rtol = 1e-12
        F = svd(dA)
        @test Vector(F.S) ≈ ref rtol = 1e-12
        @test norm(collect(F.U * Diagonal(F.S) * F.Vt) - A) < 1e-12 * norm(A)
    end

    # LinearAlgebra's algorithm singletons remain accepted
    @testset "alg-singleton compat" begin
        A = randn(Float64, 8, 8); dA = ROCMatrix(A); refS = svdvals(A)
        @test Vector(svd(dA; alg = LinearAlgebra.QRIteration()).S) ≈ refS
        @test Vector(svd(dA; alg = LinearAlgebra.DivideAndConquer()).S) ≈ refS
        @test Vector(svdvals(dA; alg = LinearAlgebra.QRIteration())) ≈ refS
    end
end

@testset "eigen" begin
    @testset "matrix type = $matrix_type" for (matrix_type, eltypes) in [
        (Symmetric, [Float32, Float64]),
        (Hermitian, [Float32, Float64, ComplexF32, ComplexF64]),
    ]
        @testset "elty = $elty" for elty in eltypes
            A = matrix_type(rand(elty, m, m))
            dA = ROCMatrix(A)

            E = eigen(dA)

            for k in 1:length(E.values)
                @allowscalar lambda = E.values[k]
                @test dA * E.vectors[:, k] ≈ lambda .* E.vectors[:, k]
            end
        end
    end

    @testset "generalized matrix type = $matrix_type" for (matrix_type, eltypes) in [
        (Symmetric, [Float32, Float64]),
        (Hermitian, [Float32, Float64, ComplexF32, ComplexF64]),
    ]
        @testset "elty = $elty" for elty in eltypes
            A = rand(elty, m, m); A = matrix_type(A * A' + m * I)
            B = rand(elty, m, m); B = matrix_type(B * B' + m * I)
            dA = matrix_type(ROCMatrix(Matrix(A)))
            dB = matrix_type(ROCMatrix(Matrix(B)))

            E = eigen(dA, dB)

            @test Array(E.values) ≈ eigen(A, B).values
            for k in 1:length(E.values)
                @allowscalar lambda = E.values[k]
                @test dA * E.vectors[:, k] ≈ lambda .* (dB * E.vectors[:, k])
            end
        end
    end

    @testset "generalized mixed real wrappers" begin
        @testset "elty = $elty" for elty in [Float32, Float64]
            A = rand(elty, m, m); A = A * A' + m * I
            B = rand(elty, m, m); B = B * B' + m * I
            dA = ROCMatrix(A)
            dB = ROCMatrix(B)

            for (gpu_A, gpu_B, cpu_A, cpu_B) in (
                (Hermitian(dA), Symmetric(dB), Hermitian(A), Symmetric(B)),
                (Symmetric(dA), Hermitian(dB), Symmetric(A), Hermitian(B)),
            )
                E = eigen(gpu_A, gpu_B)

                @test Array(E.values) ≈ eigen(cpu_A, cpu_B).values
                for k in 1:length(E.values)
                    @allowscalar lambda = E.values[k]
                    @test gpu_A * E.vectors[:, k] ≈ lambda .* (gpu_B * E.vectors[:, k])
                end
            end
        end
    end
end

@testset "check" begin
    using AMDGPU.rocSOLVER: QRAlgorithm
    using LinearAlgebra: LAPACKException, PosDefException

    @testset "elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
        A = rand(elty, m, n)
        J = randn(elty, 64, 64)   # needs about 10 Jacobi sweeps; small matrices converge within one or two
        H = rand(elty, m, m); H = H * H' + m * I
        B = rand(elty, m, m); B = B * B' + m * I
        nanA = fill(elty(NaN), m, n)
        nanH = fill(elty(NaN), m, m)
        notposdef = -Matrix{elty}(I, m, m)
        evd! = elty <: Real ? rocSOLVER.syevd! : rocSOLVER.heevd!
        gvd! = elty <: Real ? rocSOLVER.sygvd! : rocSOLVER.hegvd!

        # Failures are reported as LinearAlgebra's LAPACK wrappers report them: the QR iteration and the tridiagonal eigensolver do not converge on NaN input, the Jacobi iteration not within one sweep, and the generalized eigensolver needs a positive definite B.
        @test_throws LAPACKException rocSOLVER.gesvd!('S', 'S', ROCMatrix(nanA))
        @test_throws LAPACKException svdvals(ROCMatrix(nanA); alg = QRAlgorithm())
        @test_throws LAPACKException evd!('U', ROCMatrix(nanH))
        @test_throws LAPACKException eigen(Hermitian(ROCMatrix(nanH)))
        @test_throws LAPACKException rocSOLVER.gesvdj!(ROCMatrix(J); max_sweeps = 1)
        @test_throws PosDefException gvd!('U', ROCMatrix(H), ROCMatrix(notposdef))
        @test_throws PosDefException eigen(Hermitian(ROCMatrix(H)), Hermitian(ROCMatrix(notposdef)))

        # `check = false` does not read the status back and never throws; a successful call gives the same results.
        U, S, Vt = rocSOLVER.gesvd!('S', 'S', ROCMatrix(A); check = false)
        @test collect(U * Diagonal(S) * Vt) ≈ A
        U, S, Vt, residual, n_sweeps, info = rocSOLVER.gesvdj!(ROCMatrix(A); check = false)
        @test residual isa ROCVector{real(elty)} && n_sweeps isa ROCVector{Cint} && info isa ROCVector{Cint}
        @test collect(U * Diagonal(S) * Vt) ≈ A
        @test @allowscalar info[1] == 0
        D, V = evd!('U', ROCMatrix(H); check = false)
        @test collect(D) ≈ eigvals(Hermitian(H))
        D, V = gvd!('U', ROCMatrix(H), ROCMatrix(B); check = false)
        @test collect(D) ≈ eigvals(Hermitian(H), Hermitian(B))
        # Failed calls return as well; the status says what happened.
        S = rocSOLVER.gesvd!('N', 'N', ROCMatrix(nanA); check = false)[2]
        @test S isa ROCVector{real(elty)}
        _, _, _, residual, n_sweeps, info = rocSOLVER.gesvdj!(ROCMatrix(J); max_sweeps = 1, check = false)
        @test @allowscalar (n_sweeps[1], info[1]) == (1, 1)
        D, V = gvd!('U', ROCMatrix(H), ROCMatrix(notposdef); check = false)
        @test D isa ROCVector{real(elty)}
    end

    @testset "check_info! elty = $elty" for elty in [Float32, ComplexF64]
        A = rand(elty, m, n)
        H = rand(elty, m, m); H = H * H' + m * I
        nanA = fill(elty(NaN), m, n)
        nanH = fill(elty(NaN), m, m)
        notposdef = -Matrix{elty}(I, m, m)
        evd! = elty <: Real ? rocSOLVER.syevd! : rocSOLVER.heevd!
        gvd! = elty <: Real ? rocSOLVER.sygvd! : rocSOLVER.hegvd!

        # `check_info!(false)` sets the default of `check`, also for LinearAlgebra functions calling the wrappers.
        rocSOLVER.check_info!(false) do
            @test rocSOLVER.gesvd!('N', 'N', ROCMatrix(nanA))[2] isa ROCVector{real(elty)}
            @test svdvals(ROCMatrix(nanA); alg = QRAlgorithm()) isa ROCVector{real(elty)}
            @test evd!('U', ROCMatrix(nanH))[1] isa ROCVector{real(elty)}
            @test eigen(Hermitian(ROCMatrix(nanH))) isa Eigen
            @test gvd!('U', ROCMatrix(H), ROCMatrix(notposdef))[1] isa ROCVector{real(elty)}
            @test rocSOLVER.gesvdj!(ROCMatrix(A))[6] isa ROCVector{Cint}
            # Successful calls give the same results.
            @test collect(svdvals(ROCMatrix(A))) ≈ svdvals(A)
            @test collect(eigen(Hermitian(ROCMatrix(H))).values) ≈ eigvals(Hermitian(H))
            # An explicit `check`, or a nested `check_info!`, takes precedence.
            @test_throws LAPACKException rocSOLVER.gesvd!('N', 'N', ROCMatrix(nanA); check = true)
            rocSOLVER.check_info!(true) do
                @test_throws LAPACKException evd!('U', ROCMatrix(nanH))
            end
        end
        @test_throws LAPACKException rocSOLVER.gesvd!('N', 'N', ROCMatrix(nanA))
        rocSOLVER.check_info!(true) do
            @test_nowarn rocSOLVER.gesvd!('N', 'N', ROCMatrix(nanA); check = false)
        end
    end

    @testset "check_info! scope across tasks" begin
        nanA = fill(NaN, m, n)
        # Tasks spawned inside the block see the setting...
        @test rocSOLVER.check_info!(false) do
            fetch(Threads.@spawn rocSOLVER.check_info_scope[])
        end == false
        @test rocSOLVER.check_info!(false) do
            fetch(Threads.@spawn rocSOLVER.gesvd!('N', 'N', ROCMatrix(nanA))[2])
        end isa ROCVector{Float64}
        # ...tasks started outside of it don't.
        ready = Base.Event()
        outside = Threads.@spawn (wait(ready); rocSOLVER.check_info_scope[])
        rocSOLVER.check_info!(false) do
            notify(ready)
            @test fetch(outside) == true
        end
        @test rocSOLVER.check_info_scope[] == true
    end

    @testset "gesvdj! abstol::Real" begin
        A = rand(Float32, m, n)
        # The tolerance may be of another type than the matrix (a `TypeError` before).
        U, S, Vt, residual, n_sweeps, info = rocSOLVER.gesvdj!(ROCMatrix(A); abstol = 1e-6)
        @test info == 0 && Vector(S) ≈ svdvals(A)
    end
end

end
