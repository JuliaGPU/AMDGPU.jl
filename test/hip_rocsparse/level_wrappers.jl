using Test
using AMDGPU
using AMDGPU: ROCVector, ROCMatrix, ROCArray
using AMDGPU.rocSPARSE
using SparseArrays
using LinearAlgebra

@assert AMDGPU.functional(:rocsparse)

# The scalars are passed as `Int` or `Float64` on purpose, the wrappers convert them to the
# element type of the matrix before handing them to rocSPARSE by reference.

@testset "convert to rocsparse_float_complex" begin
    @test convert(rocSPARSE.rocsparse_float_complex, ComplexF32(1, 2)) ==
        rocSPARSE.rocsparse_float_complex(1, 2)
    @test convert(rocSPARSE.rocsparse_double_complex, ComplexF64(1, 2)) ==
        rocSPARSE.rocsparse_double_complex(1, 2)
end

@testset "axpyi! $T" for T in (Float32, Float64, ComplexF32, ComplexF64)
    X = sprand(T, 20, 0.5)
    Y = rand(T, 20)
    dX = ROCSparseVector{T}(X)
    dY = ROCVector{T}(Y)
    rocSPARSE.axpyi!(2, dX, dY, 'O')
    @test Array(dY) ≈ 2 * X + Y
    @test Array(rocSPARSE.axpyi(dX, ROCVector{T}(Y), 'O')) ≈ X + Y
end

@testset "roti! $T" for T in (Float32, Float64)
    X = sprand(T, 20, 0.5)
    Y = rand(T, 20)
    c, s = 0.6, 0.8
    dX = ROCSparseVector{T}(X)
    dY = ROCVector{T}(Y)
    rocSPARSE.roti!(dX, dY, c, s, 'O')
    I = X.nzind
    Z = copy(Y)
    Z[I] = c * Y[I] - s * X.nzval
    @test Array(nonzeros(dX)) ≈ c * X.nzval + s * Y[I]
    @test Array(dY) ≈ Z
end

@testset "BSR mv! and mm! $T" for T in (Float32, Float64, ComplexF32, ComplexF64)
    # rocSPARSE only supports op(A) = A for BSR products
    A = sprand(T, 10, 10, 0.3)
    dA = ROCSparseMatrixBSR(ROCSparseMatrixCSR(A), 2)

    x = rand(T, 10)
    y = rand(T, 10)
    dy = ROCVector{T}(y)
    rocSPARSE.mv!('N', 2, dA, ROCVector{T}(x), 3.0, dy, 'O')
    @test Array(dy) ≈ 2 * A * x + 3 * y
    @test Array(dA * ROCVector{T}(x)) ≈ A * x

    B = rand(T, 10, 3)
    C = rand(T, 10, 3)
    dC = ROCMatrix{T}(C)
    rocSPARSE.mm!('N', 'N', 2, dA, ROCMatrix{T}(B), 3.0, dC, 'O')
    @test Array(dC) ≈ 2 * A * B + 3 * C
    @test Array(dA * ROCMatrix{T}(B)) ≈ A * B
end

@testset "mm2! $T $SparseMatrixType" for T in (Float32, Float64, ComplexF32, ComplexF64),
        SparseMatrixType in (ROCSparseMatrixCSR, ROCSparseMatrixCSC)
    A = sprand(T, 10, 8, 0.3)
    B = rand(T, 8, 3)
    C = rand(T, 10, 3)
    dC = ROCMatrix{T}(C)
    rocSPARSE.mm2!('N', 'N', 2, SparseMatrixType(A), ROCMatrix{T}(B), 3.0, dC, 'O')
    @test Array(dC) ≈ 2 * A * B + 3 * C
end

@testset "geam $T" for T in (Float32, Float64, ComplexF32, ComplexF64)
    A = sprand(T, 10, 10, 0.3)
    B = sprand(T, 10, 10, 0.3)
    dC = rocSPARSE.geam(2.0, ROCSparseMatrixCSR(A), 3, ROCSparseMatrixCSR(B), 'O')
    @test collect(dC) ≈ 2 * A + 3 * B
    @test_throws DimensionMismatch rocSPARSE.geam(
        1, ROCSparseMatrixCSR(A), 1, ROCSparseMatrixCSR(sprand(T, 10, 9, 0.3)), 'O')
end
