using Test
using AMDGPU
using AMDGPU: ROCVector, ROCMatrix, ROCArray, roc
using AMDGPU.rocSPARSE
using SparseArrays
using LinearAlgebra
using Adapt

@assert AMDGPU.functional(:rocsparse)

@testset "sparse" begin
    n, m = 4, 4
    I = [1,2,3] |> roc
    J = [2,3,4] |> roc
    V = Float32[1,2,3] |> roc

    dense = rand(3,3) |> roc

    # check defaults
    @test sparse(I, J, V) isa ROCSparseMatrixCSC
    @test sparse(dense) isa ROCSparseMatrixCSC

    for (fmt, T) in  [
        (:coo, ROCSparseMatrixCOO),
        (:csc, ROCSparseMatrixCSC),
        (:csr, ROCSparseMatrixCSR),
        (:bsr, ROCSparseMatrixBSR),
    ]
        if fmt != :bsr # bsr not supported
            x = sparse(I, J, V; fmt=fmt)
            @test x isa T{Float32}
            @test size(x) == (3, 4)

            x = sparse(I, J, V, m, n; fmt=fmt)
            @test x isa T{Float32}
            @test  size(x) == (4, 4)
        end

        if fmt != :coo # dense to COO not implemented
            x = sparse(dense; fmt=fmt)
            @test x isa T{Float32}
            @test collect(x) == collect(dense)
        end
    end
end

@testset "sparse of a sparse matrix" begin
    for T in (ROCSparseMatrixCSC, ROCSparseMatrixCSR, ROCSparseMatrixCOO)
        x = T(sparse([1, 2, 3], [2, 3, 4], Float32[1, 2, 3], 4, 4))
        y = sparse(x)
        @test y isa T{Float32}
        @test y !== x
        @test collect(y) == collect(x)
        # the copy doesn't share storage with the input
        nonzeros(y) .= 0
        @test collect(x) != collect(y)
    end
end

@testset "sparse with Int32 indices" begin
    I = Int32[1,2,3] |> roc
    J = Int32[2,3,4] |> roc
    V = Float32[1,2,3] |> roc

    @test sparse(I, J, V) isa ROCSparseMatrixCSC
    for fmt in (:coo, :csc, :csr)
        x = sparse(I, J, V; fmt=fmt)
        @test size(x) == (3, 4)
    end

    m, n = Int32(4), Int32(4)
    for fmt in (:coo, :csc, :csr)
        x = sparse(I, J, V, m, n; fmt=fmt)
        @test size(x) == (4, 4)
    end
end

@testset "unsorted sparse (AMDGPU.jl#1407)" begin
    I = [1, 1, 2, 3, 3, 4, 5, 4, 6, 4, 5, 6, 6, 6]
    J = [4, 6, 4, 5, 6, 6, 6, 1, 1, 2, 3, 3, 4, 5]

    # ensure we cover both the ROCSPARSE-based and native COO row sort
    for typ in (Float32, Float64)
        A = sparse(I, J, ones(typ, length(I)), 6, 6)
        Agpu = sparse(I |> roc, J |> roc, ones(typ, length(I)) |> roc, 6, 6)
        @test SparseMatrixCSC(Agpu) == A
    end
end

@testset "Adapt sparse arrays to ROCBackend" begin
    A = spdiagm(0 => ones(5), -1 => -ones(4), 1 => -ones(4))
    @test adapt(ROCBackend(), A) isa ROCSparseMatrixCSC

    v = sparsevec([1, 3, 5], [1.0, 2.0, 3.0], 5)
    @test adapt(ROCBackend(), v) isa ROCSparseVector

    dA = adapt(ROCBackend(), A)
    @test adapt(ROCBackend(), dA) === dA
end

@testset "roc of sparse arrays with $T values" for (T, R) in (
    Float16 => Float32, Float64 => Float32, ComplexF64 => ComplexF64, Int => Int)
    A = sparse([1, 3], [2, 1], T[1, 2], 3, 3)
    @test roc(A) isa ROCSparseMatrixCSC{R,Cint}
    @test roc(A[:, 1]) isa ROCSparseVector{R,Cint}
end

@testset "ROCSparseMatrix(::Diagonal)" begin
    X = Diagonal(rand(10))
    dX = roc(X)
    dY = ROCSparseMatrixCSC{Float64, Int32}(dX)
    dZ = ROCSparseMatrixCSR{Float64, Int32}(dX)
    @test SparseMatrixCSC(dY) ≈ SparseMatrixCSC(dZ)
    @test SparseMatrixCSC(ROCSparseMatrixCSC(X)) ≈ SparseMatrixCSC(ROCSparseMatrixCSR(X))
end

@testset "ROCSparseMatrix constructors with wrapped inputs" for S in (ROCSparseMatrixCSR, ROCSparseMatrixCSC, ROCSparseMatrixCOO)
    H = sprand(Float64, 6, 6, 0.4) + I
    H[1, 2], H[2, 1] = 2, 3
    for f in (transpose, adjoint, Symmetric, Hermitian, UpperTriangular, X -> view(X, 2:4, :))
        for A in (f(H), f(Matrix(H)))
            dA = S{Float32}(A)
            @test dA isa S{Float32}
            @test Array(dA) == Float32.(Matrix(A))
        end
    end
    # the dense equivalent wouldn't fit in memory
    B = SymTridiagonal(ones(Float32, 200_000), ones(Float32, 199_999))
    @test SparseMatrixCSC(S(B)) == sparse(B)
    @test S(B) isa S{Float32,Cint}
    @test S(Diagonal(ones(Float32, 200_000))) isa S{Float32,Cint}

    # to dense arrays, on the device
    C = sprand(ComplexF32, 6, 6, 0.4) + im * I
    C[1, 2], C[2, 1] = 1 + 2im, 3 + 4im
    for f in (transpose, adjoint, Symmetric, Hermitian, X -> Symmetric(X, :L),
              X -> Hermitian(X, :L), UpperTriangular, UnitLowerTriangular,
              X -> UpperTriangular(X'))
        dC = ROCArray(f(S(C)))
        @test dC isa ROCArray{ComplexF32,2}
        @test Array(dC) == Array(f(C))
    end
end

@testset "ROCSparseVector of host ranges and views" begin
    x = sprand(Float64, 20, 0.3)
    @test Array(ROCSparseVector{Float32}(0.0:2.0)) == 0:2
    @test Array(ROCSparseVector{Float32}(view(x, 1:10))) == Float32.(Vector(x)[1:10])
end

@testset "sparse to dense with $T values" for T in (Float16, ComplexF16)
    A = T.(Matrix(sprand(Float32, 6, 5, 0.4)))
    dA = ROCMatrix{T}(A)
    for SparseMatrixType in (ROCSparseMatrixCSR, ROCSparseMatrixCSC)
        dS = SparseMatrixType(dA)
        @test dS isa SparseMatrixType{T}
        @test Array(ROCMatrix{T}(dS)) == A
    end
end

@testset "index types of $S" for S in (ROCSparseMatrixCSR, ROCSparseMatrixCSC, ROCSparseMatrixCOO)
    A = sprand(Float32, 6, 5, 0.4)
    indtype(x) = SparseArrays.indtype(x)
    dA = S(A)
    @test indtype(dA) == Cint
    @test indtype(S(ROCArray(Matrix(A)))) == Cint
    @test indtype(S{Float64}(A)) == Cint
    @test S{Float32,Int}(A) isa S{Float32,Int}

    # buffers of the requested type are borrowed
    buffers = AMDGPU.GPUArrays.sparse_buffers(dA)
    dB = S(buffers..., size(A))
    @test all(AMDGPU.GPUArrays.sparse_buffers(dB) .=== buffers)
    wide = map(x -> ROCVector{Int}(x), buffers[1:2])
    @test indtype(S(wide..., buffers[3], size(A))) == Cint
    @test indtype(S{Float32,Int}(wide..., buffers[3], size(A))) == Int
    @test SparseMatrixCSC(S(wide..., buffers[3], size(A))) == A

    @test S(ROCArray(Matrix(A)); (S == ROCSparseMatrixCOO ? :index : :ind) => 'O') == dA
    @test_throws ArgumentError S(ROCArray(Matrix(A)); (S == ROCSparseMatrixCOO ? :index : :ind) => 'Z')
end

@testset "sparse with unsorted coordinates" begin
    I, J, V = [3, 1, 2, 1], [1, 4, 2, 2], Float32[1, 2, 3, 4]
    for fmt in (:csc, :csr, :coo), sorted in (false, true)
        dA = sparse(ROCArray(I), ROCArray(J), ROCArray(V), 4, 4; fmt, sorted)
        @test SparseArrays.indtype(dA) == Cint
        @test SparseMatrixCSC(dA) == sparse(I, J, V, 4, 4)
    end
end

@testset "deprecated properties" begin
    dx = ROCSparseVector(sprand(Float32, 10, 0.5))
    @test dx.nnz === Cint(nnz(dx))
    @test dx.iPtr === SparseArrays.nonzeroinds(dx)
    dx.iPtr = ROCArray(Cint.(1:nnz(dx)))
    @test Array(SparseArrays.nonzeroinds(dx)) == 1:nnz(dx)
    dA = ROCSparseMatrixCSR(sprand(Float32, 10, 10, 0.5))
    @test dA.nnz === Cint(nnz(dA))
    @test dA.analysis_cache === AMDGPU.GPUArrays.sparse_cache(dA)
end

@testset "conversions of BSR matrices: $dims" for dims in ((6, 6), (5, 7))
    A = sprand(dims..., 0.4)
    A[1, 1] = 2
    dA = ROCSparseMatrixBSR(ROCSparseMatrixCSR(A), 2)
    @test AMDGPU.@allowscalar(dA[(1, 1)]) == 2
    dB = dA[:, :]
    @test dB isa ROCSparseMatrixBSR && dB !== dA && SparseMatrixCSC(dB) == A
    @test sparse(map(Array, findnz(dA))..., dims...) == A

    # zero-based output, for empty and nonempty matrices
    for dA in (dA, ROCSparseMatrixBSR(ROCSparseMatrixCSR(spzeros(dims...)), 2))
        dO, dZ = ROCSparseMatrixCSR(dA), ROCSparseMatrixCSR{Float64}(dA; indc='Z')
        @test size(dO) == size(dZ) == dims
        @test Array(dZ.rowPtr) == Array(dO.rowPtr) .- 1
        @test Array(dZ.colVal) == Array(dO.colVal) .- 1
        @test Array(dZ.nzVal) == Array(dO.nzVal)
        @test_throws ArgumentError ROCSparseMatrixCSR{Float64}(dA; indc='X')
    end
end

@testset "BSR matrix whose padded size does not fit the index type" begin
    A = sparse([1, 127], [127, 1], [1.0, 2.0], 127, 127)
    dA = ROCSparseMatrixBSR{Float64,Int8}(ROCSparseMatrixBSR(ROCSparseMatrixCSR(A), 2))
    @test ROCSparseMatrixCSR(dA) isa ROCSparseMatrixCSR{Float64,Int8}
    @test SparseMatrixCSC(dA) == A
end

@testset "BSR matrices with values that rocSPARSE does not support: $T" for T in (Float16, Int16)
    dA = ROCSparseMatrixCSR(sparse(ones(T, 2, 2)))
    @test_throws ArgumentError ROCSparseMatrixBSR(dA, 2)
    dB = ROCSparseMatrixBSR{T}(ROCSparseMatrixBSR(ROCSparseMatrixCSR(sparse(ones(2, 2))), 2))
    @test_throws ArgumentError ROCSparseMatrixCSR(dB)
end

@testset "BSR matrices: $dims, $dir" for dims in ((6, 6), (5, 7)), dir in ('R', 'C')
    # with missing blocks, and in the second case with partial blocks
    A = sparse(reshape(1.0:prod(dims), dims))
    A[1:2, 3:4] .= 0
    A[3:4, :] .= 0
    dropzeros!(A)
    dA = ROCSparseMatrixBSR{Float64}(ROCSparseMatrixCSR(A), 2; dir)
    AMDGPU.@allowscalar begin
        @test [dA[i, j] for i in axes(A, 1), j in axes(A, 2)] == A
        @test_throws BoundsError dA[0, 1]
        @test_throws BoundsError dA[dims[1] + 1, 1]
    end

    @test copyto!(spzeros(dims...), dA) == A
    @test copyto!(ones(dims...), dA) == A
    dB = ROCSparseMatrixBSR(ROCSparseMatrixCSR(sprand(dims..., 0.5)), 1)
    @test SparseMatrixCSC(copyto!(dB, dA)) == A
    other = reverse(dims) .+ 1
    @test_throws DimensionMismatch copyto!(spzeros(other...), dA)
    @test_throws DimensionMismatch copyto!(ROCSparseMatrixBSR(ROCSparseMatrixCSR(spzeros(other...)), 2), dA)
end

@testset "BSR matrix with more values than its index type can count" begin
    dA = ROCSparseMatrixBSR{Float64,Int8}(ROCSparseMatrixBSR(ROCSparseMatrixCSR(sparse(ones(16, 16))), 4))
    @test nnz(dA) == 256
    @test Array(dA * ROCArray(ones(16))) == fill(16, 16)
    # the row pointers of a CSR matrix don't fit this index type
    @test_throws ArgumentError ROCSparseMatrixCSR(dA)
end
