using Test
using AMDGPU
using AMDGPU: ROCArray, @allowscalar
using AMDGPU.rocSOLVER
using LinearAlgebra

@assert AMDGPU.functional(:rocsolver)

m, n = 15, 10
p = 5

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
        # an index range needs only as many columns in Z
        dZ = ROCMatrix{elty}(undef, m, 4)
        W, Z, k = evx!(ROCMatrix(H), ROCVector{R}(undef, m), dZ; irange = 3:6)
        @test Z === dZ && k == 4 && Vector(W)[1:k] ≈ refW[3:6]
        @test H * Array(Z) ≈ Array(Z) * Diagonal(Vector(W)[1:k])
        W, Z, k = evx!('V', 'I', 'U', ROCMatrix(H); il = 3, iu = 6)
        @test size(Z) == (m, 4) && k == 4 && Vector(W)[1:k] ≈ refW[3:6]
        @test H * Array(Z) ≈ Array(Z) * Diagonal(Vector(W)[1:k])
        @test_throws DimensionMismatch evx!(ROCMatrix(H), ROCVector{R}(undef, m),
                                            ROCMatrix{elty}(undef, m, 3); irange = 3:6)
        @test_throws DimensionMismatch evx!(ROCMatrix(H), ROCVector{R}(undef, m), dZ;
                                            vl = refW[1] - 1, vu = refW[2])
        W, Z, k = evx!('V', 'I', 'U', ROCMatrix{elty}(undef, 0, 0))
        @test isempty(W) && size(Z) == (0, 0) && k == 0
        @test_throws TypeError evx!(ROCMatrix(H); irange = 1:2:5)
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

    # the wrapper says which triangle of its parent holds the matrix
    @testset "uplo, matrix type = $matrix_type" for (matrix_type, eltypes) in [
        (Symmetric, [Float32, Float64]),
        (Hermitian, [Float32, Float64, ComplexF32, ComplexF64]),
    ]
        @testset "elty = $elty, uplo = $uplo" for elty in eltypes, uplo in (:U, :L)
            # the two triangles of the parent hold different matrices
            M = rand(elty, m, m)
            A = matrix_type(M, uplo)

            E = eigen(matrix_type(ROCMatrix(M), uplo))

            @test Array(E.values) ≈ eigvals(A)
            V = Array(E.vectors)
            @test Matrix(A) * V ≈ V * Diagonal(Array(E.values))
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
