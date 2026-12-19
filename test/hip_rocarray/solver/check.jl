using Test
using AMDGPU
using AMDGPU: ROCArray, @allowscalar
using AMDGPU.rocSOLVER
using LinearAlgebra

@assert AMDGPU.functional(:rocsolver)

m, n = 15, 10
p = 5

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
