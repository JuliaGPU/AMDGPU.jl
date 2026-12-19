using Test
using AMDGPU
using AMDGPU: ROCArray, @allowscalar
using AMDGPU.rocSOLVER
using LinearAlgebra

@assert AMDGPU.functional(:rocsolver)

m, n = 15, 10
p = 5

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
