# interfacing with other packages
#
# GPUArrays calls these hooks for products and triangular solves. Use rocSPARSE where it applies.

# the formats and index types that rocSPARSE's generic API takes
const SpIndex = Union{Int32, Int64}
const ROCVendorMatrix{Tv} = Union{ROCSparseMatrixCSR{Tv,<:SpIndex},ROCSparseMatrixCSC{Tv,<:SpIndex},
                                  ROCSparseMatrixCOO{Tv,<:SpIndex}}


## products with dense arrays

function GPUArrays.sparse_mv!(
    tA, α::Union{Bool,T}, A::ROCVendorMatrix{T}, x::DenseROCVector{T},
    β::Union{Bool,T}, y::DenseROCVector{T},
) where T <: BlasFloat
    # rocSPARSE has no symmetric or Hermitian products
    tA in ('N', 'T', 'C') || return GPUArrays.generic_spmv!(y, tA, A, x, α, β)
    mv!(tA, α, A, x, β, y, 'O')
end

function GPUArrays.sparse_mm!(
    tA, tB, α::Union{Bool,T}, A::ROCVendorMatrix{T}, B::DenseROCMatrix{T},
    β::Union{Bool,T}, C::DenseROCMatrix{T},
) where T <: BlasFloat
    # rocSPARSE can't conjugate CSC matrices here, and is slower for transposed COO ones
    supported = tA == 'N' || (tA == 'T' && !(A isa ROCSparseMatrixCOO)) ||
        (tA == 'C' && (A isa ROCSparseMatrixCSR || (T <: Real && A isa ROCSparseMatrixCSC)))
    supported || return GPUArrays.generic_spmm!(C, tA, tB, A, B, α, β)
    mm!(tA, tB, α, A, B, β, C, 'O')
end

# dense × COO is left to GPUArrays, as `mm!` would convert the COO matrix too
function GPUArrays.sparse_mm!(
    tA, tB, α::Union{Bool,T}, A::DenseROCMatrix{T},
    B::Union{ROCSparseMatrixCSR{T,<:SpIndex},ROCSparseMatrixCSC{T,<:SpIndex}},
    β::Union{Bool,T}, C::DenseROCMatrix{T},
) where T <: BlasFloat
    supported = tB in ('N', 'T') || (tB == 'C' && (T <: Real || B isa ROCSparseMatrixCSC))
    supported || return GPUArrays.generic_spmm!(C, tA, tB, A, B, α, β)
    mm!(tA, tB, α, A, B, β, C, 'O')
end

LinearAlgebra.dot(x::ROCSparseVector{T,<:SpIndex}, y::DenseROCVector{T}) where {T <: BlasFloat} =
    sparse_dot(x, y)
LinearAlgebra.dot(x::DenseROCVector{T}, y::ROCSparseVector{T,<:SpIndex}) where {T <: BlasFloat} =
    conj(sparse_dot(y, x))
function sparse_dot(x::ROCSparseVector{T}, y::DenseROCVector{T}) where {T}
    length(x) == length(y) ||
        throw(DimensionMismatch("x has length $(length(x)), y has length $(length(y))"))
    vv!(T <: Complex ? 'C' : 'N', x, y, 'O')
end


## products of sparse matrices

# SpGEMM works on CSR matrices with the same element and index type
GPUArrays.sparse_gemm(
    A::ROCSparseMatrixCSR{T,Ti}, B::ROCSparseMatrixCSR{T,Ti},
) where {T <: BlasFloat, Ti <: SpIndex} = gemm('N', 'N', one(T), A, B, 'O')
function GPUArrays.sparse_gemm(
    A::ROCSparseMatrixCSC{T,Ti}, B::ROCSparseMatrixCSC{T,Ti},
) where {T <: BlasFloat, Ti <: SpIndex}
    # the CSC buffers of A and B are the CSR buffers of Aᵀ and Bᵀ, and Cᵀ = BᵀAᵀ
    Aᵀ = GPUSparseMatrixCSR(A.colPtr, A.rowVal, A.nzVal, reverse(size(A)))
    Bᵀ = GPUSparseMatrixCSR(B.colPtr, B.rowVal, B.nzVal, reverse(size(B)))
    Cᵀ = gemm('N', 'N', one(T), Bᵀ, Aᵀ, 'O')
    GPUSparseMatrixCSC(Cᵀ.rowPtr, Cᵀ.colVal, Cᵀ.nzVal, reverse(size(Cᵀ)))
end
# in mixed products, the result has the format of A
GPUArrays.sparse_gemm(
    A::ROCSparseMatrixCSC{T,Ti}, B::ROCCanonicalMatrix{T,Ti},
) where {T <: BlasFloat, Ti <: SpIndex} = GPUArrays.sparse_gemm(A, GPUSparseMatrixCSC(B))
GPUArrays.sparse_gemm(
    A::ROCSparseMatrixCSR{T,Ti}, B::ROCCanonicalMatrix{T,Ti},
) where {T <: BlasFloat, Ti <: SpIndex} = GPUArrays.sparse_gemm(A, GPUSparseMatrixCSR(B))
GPUArrays.sparse_gemm(
    A::ROCSparseMatrixCOO{T,Ti}, B::ROCCanonicalMatrix{T,Ti},
) where {T <: BlasFloat, Ti <: SpIndex} =
    GPUSparseMatrixCOO(GPUArrays.sparse_gemm(GPUSparseMatrixCSR(A), convert(GPUSparseMatrixCSR, B)))


## triangular solves

GPUArrays.sparse_sv!(
    uplo, tA, diag, A::ROCVendorMatrix{T}, x::DenseROCVector{T}, y::DenseROCVector{T},
) where T <: BlasFloat = sv!(tA, uplo, diag, one(T), A, x, y, 'O')
GPUArrays.sparse_sm!(
    uplo, tA, diag, A::ROCVendorMatrix{T}, X::DenseROCMatrix{T}, Y::DenseROCMatrix{T},
) where T <: BlasFloat = sm!(tA, 'N', uplo, diag, one(T), A, X, Y, 'O')


## BSR matrices

# To multiply by transposed BSR matrices or ones with partial blocks, convert them to CSR.
whole_blocks(A::ROCSparseMatrixBSR) = all(iszero, rem.(size(A), A.blockDim))

GPUArrays.sparse_mv!(tA, α, A::ROCSparseMatrixBSR, x::GPUArrays.AnyGPUVector, β, y) =
    GPUArrays.sparse_mv!(tA, α, ROCSparseMatrixCSR(A), x, β, y)
function GPUArrays.sparse_mv!(
    tA, α::Union{Bool,T}, A::ROCSparseMatrixBSR{T}, x::DenseROCVector{T},
    β::Union{Bool,T}, y::DenseROCVector{T},
) where T <: BlasFloat
    tA == 'N' && whole_blocks(A) ||
        return GPUArrays.sparse_mv!(tA, α, ROCSparseMatrixCSR(A), x, β, y)
    mv!(tA, α, A, x, β, y, 'O')
end

GPUArrays.sparse_mm!(tA, tB, α, A::ROCSparseMatrixBSR, B::GPUArrays.AnyGPUMatrix, β, C) =
    GPUArrays.sparse_mm!(tA, tB, α, ROCSparseMatrixCSR(A), B, β, C)
GPUArrays.sparse_mm!(tA, tB, α, A::GPUArrays.AnyGPUMatrix, B::ROCSparseMatrixBSR, β, C) =
    GPUArrays.sparse_mm!(tA, tB, α, A, ROCSparseMatrixCSR(B), β, C)
function GPUArrays.sparse_mm!(
    tA, tB, α::Union{Bool,T}, A::ROCSparseMatrixBSR{T}, B::DenseROCMatrix{T},
    β::Union{Bool,T}, C::DenseROCMatrix{T},
) where T <: BlasFloat
    tA == 'N' && (tB != 'C' || T <: Real) && whole_blocks(A) ||
        return GPUArrays.sparse_mm!(tA, tB, α, ROCSparseMatrixCSR(A), B, β, C)
    mm!(tA, tB == 'C' ? 'T' : tB, α, A, B, β, C, 'O')
end

# rocSPARSE's BSR solvers overwrite the right-hand side
function GPUArrays.sparse_sv!(
    uplo, tA, diag, A::ROCSparseMatrixBSR{T}, x::DenseROCVector{T}, y::DenseROCVector{T},
) where T <: BlasFloat
    whole_blocks(A) ||
        return GPUArrays.sparse_sv!(uplo, tA, diag, ROCSparseMatrixCSR(A), x, y)
    sv2!(tA, uplo, diag, one(T), A, x === y ? y : copyto!(y, x), 'O')
end
function GPUArrays.sparse_sm!(
    uplo, tA, diag, A::ROCSparseMatrixBSR{T}, X::DenseROCMatrix{T}, Y::DenseROCMatrix{T},
) where T <: BlasFloat
    whole_blocks(A) ||
        return GPUArrays.sparse_sm!(uplo, tA, diag, ROCSparseMatrixCSR(A), X, Y)
    sm2!(tA, 'N', uplo, diag, one(T), A, X === Y ? Y : copyto!(Y, X), 'O')
end

for op in (:+, :-, :*)
    @eval begin
        Base.$op(A::ROCSparseMatrixBSR, B::GPUArrays.GPUSparseMatrix) = $op(ROCSparseMatrixCSR(A), B)
        Base.$op(A::GPUArrays.GPUSparseMatrix, B::ROCSparseMatrixBSR) = $op(A, ROCSparseMatrixCSR(B))
        Base.$op(A::ROCSparseMatrixBSR, B::ROCSparseMatrixBSR) =
            $op(ROCSparseMatrixCSR(A), ROCSparseMatrixCSR(B))
    end
end

LinearAlgebra.istriu(A::ROCSparseMatrixBSR, k::Integer=0) = istriu(ROCSparseMatrixCSR(A), k)
LinearAlgebra.istril(A::ROCSparseMatrixBSR, k::Integer=0) = istril(ROCSparseMatrixCSR(A), k)
