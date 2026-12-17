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
