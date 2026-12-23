# Like the rocSPARSE wrappers, these aliases require matching pointer and index types. Matrices
# with wider pointers use GPUArrays' kernels.

export ROCSparseMatrixCSC, ROCSparseMatrixCSR, ROCSparseMatrixBSR, ROCSparseMatrixCOO
export ROCSparseMatrix, AbstractROCSparseMatrix, ROCSparseVector, ROCSparseVecOrMat

using GPUArrays: GPUSparseVector, GPUSparseMatrixCSR, GPUSparseMatrixCSC, GPUSparseMatrixCOO


## canonical formats

"""
    ROCSparseVector{Tv,Ti}

A sparse vector with values of type `Tv` and indices of type `Ti` stored in `ROCVector`s.
Construct one from a `SparseVector`, or with `ROCSparseVector(indices, values, n)`, whose
indices must be sorted and unique.
"""
const ROCSparseVector{Tv,Ti} = GPUSparseVector{Tv,Ti,<:ROCVector{Ti},<:ROCVector{Tv}}

"""
    ROCSparseMatrixCSR{Tv,Ti}

A sparse matrix in compressed sparse row format, stored in `ROCVector`s. Construct one from a
host or GPU matrix, or with `ROCSparseMatrixCSR(rowPtr, colVal, nzVal, dims)`, whose column
indices must be sorted and unique within each row.
"""
const ROCSparseMatrixCSR{Tv,Ti} =
    GPUSparseMatrixCSR{Tv,Ti,<:ROCVector{Ti},<:ROCVector{Ti},<:ROCVector{Tv}}

"""
    ROCSparseMatrixCSC{Tv,Ti}

A sparse matrix in compressed sparse column format, stored in `ROCVector`s. This is what `roc`
returns for a `SparseMatrixCSC`. In `ROCSparseMatrixCSC(colPtr, rowVal, nzVal, dims)`, the row
indices must be sorted and unique within each column.
"""
const ROCSparseMatrixCSC{Tv,Ti} =
    GPUSparseMatrixCSC{Tv,Ti,<:ROCVector{Ti},<:ROCVector{Ti},<:ROCVector{Tv}}

"""
    ROCSparseMatrixCOO{Tv,Ti}

A sparse matrix in coordinate format, stored in `ROCVector`s. The coordinates in
`ROCSparseMatrixCOO(rowInd, colInd, nzVal, dims)` must be unique, and sorted by row and then by
column. Use `sparse(I, J, V; fmt=:coo)` for coordinates in any order or with duplicates.
"""
const ROCSparseMatrixCOO{Tv,Ti} = GPUSparseMatrixCOO{Tv,Ti,<:ROCVector{Ti},<:ROCVector{Tv}}

const ROCCanonicalMatrix{Tv,Ti} =
    Union{ROCSparseMatrixCSR{Tv,Ti},ROCSparseMatrixCSC{Tv,Ti},ROCSparseMatrixCOO{Tv,Ti}}
# including matrices whose pointers and indices have different types
const ROCStoredMatrix{Tv,Ti} =
    Union{GPUSparseMatrixCSR{Tv,Ti,<:ROCVector,<:ROCVector{Ti},<:ROCVector{Tv}},
          GPUSparseMatrixCSC{Tv,Ti,<:ROCVector,<:ROCVector{Ti},<:ROCVector{Tv}},
          ROCSparseMatrixCOO{Tv,Ti}}
const ROCStoredWrapped{Tv} =
    Union{Transpose{Tv,<:ROCStoredMatrix},Adjoint{Tv,<:ROCStoredMatrix},
          Symmetric{Tv,<:ROCStoredMatrix},Hermitian{Tv,<:ROCStoredMatrix}}
const ROCStoredTriangular{Tv} = LinearAlgebra.UpperOrLowerTriangular{Tv,
    <:Union{ROCStoredMatrix, Transpose{<:Any,<:ROCStoredMatrix}, Adjoint{<:Any,<:ROCStoredMatrix}}}
const ROCCanonicalSparse{Tv,Ti} = Union{ROCSparseVector{Tv,Ti},ROCCanonicalMatrix{Tv,Ti}}

# rocSPARSE's legacy routines only take 32-bit indices
GPUArrays.sparse_indtype(::Type{<:ROCVector}, ::Type{Ti}, n) where {Ti} =
    n <= typemax(Cint) ? Cint : Ti


## reusable analyses

"""
    AnalysisCache

The sparsity analyses that [`mv!`](@ref) and [`mm!`](@ref) reuse for a matrix. `lock` protects
the plans and their descriptors, which point at the buffers of the matrix. GPUArrays clears the
cache before it changes the pattern, resizes a buffer or frees the matrix.
"""
struct AnalysisCache
    lock::ReentrantLock
    plans::Vector{Any}
end
AnalysisCache() = AnalysisCache(ReentrantLock(), [])

GPUArrays.sparse_cache(::Type{<:ROCVector}) = AnalysisCache()
function GPUArrays.reset_sparse_cache!(cache::AnalysisCache)
    @lock cache.lock empty!(cache.plans)
    return
end

"""
    reset_analysis_cache!(A)

Discard the sparsity analyses that [`mv!`](@ref) and [`mm!`](@ref) cached in `A`. Call this after
modifying its index buffers directly, for example with `A.colVal .= cols`. Operations such as
`copyto!(A, B)` clear the cache automatically. Changing only `nonzeros(A)` requires no action.
"""
reset_analysis_cache!(A::ROCCanonicalMatrix) = GPUArrays.reset_sparse_cache!(A)


## rocSPARSE-specific formats

abstract type AbstractROCVendorSparseMatrix{Tv,Ti} <: GPUArrays.AbstractGPUSparseMatrix{Tv,Ti} end

"""
Container to hold sparse matrices in block compressed sparse row (BSR) format on
the GPU. BSR format is also used in Intel MKL, and is suited to matrices that are
"block" sparse - rare blocks of non-sparse regions.
"""
mutable struct ROCSparseMatrixBSR{Tv,Ti} <: AbstractROCVendorSparseMatrix{Tv,Ti}
    rowPtr::ROCVector{Ti}
    colVal::ROCVector{Ti}
    nzVal::ROCVector{Tv}
    dims::NTuple{2,Int}
    blockDim::Ti
    dir::SparseChar
    nnzb::Ti

    function ROCSparseMatrixBSR{Tv,Ti}(
        rowPtr::ROCVector{<:Integer}, colVal::ROCVector{<:Integer},
        nzVal::ROCVector, dims::NTuple{2,<:Integer},
        blockDim::Integer, dir::SparseChar, nnz::Integer,
    ) where {Tv,Ti<:Integer}
        new{Tv,Ti}(rowPtr, colVal, nzVal, dims, blockDim, dir, nnz)
    end
end

ROCSparseMatrixBSR(A::ROCSparseMatrixBSR) = A

function AMDGPU.unsafe_free!(xs::ROCSparseMatrixBSR)
    unsafe_free!(xs.rowPtr)
    unsafe_free!(xs.colVal)
    unsafe_free!(nonzeros(xs))
    return
end

"""
Utility union type of [`ROCSparseMatrixCSC`](@ref), [`ROCSparseMatrixCSR`](@ref),
[`ROCSparseMatrixBSR`](@ref), [`ROCSparseMatrixCOO`](@ref).
"""
const ROCSparseMatrix{Tv,Ti} = Union{ROCSparseMatrixCSR{Tv,Ti},ROCSparseMatrixCSC{Tv,Ti},
                                    ROCSparseMatrixCOO{Tv,Ti},ROCSparseMatrixBSR{Tv,Ti}}

# keep the old abstract type names for dispatch
const AbstractROCSparseMatrix{Tv,Ti} =
    Union{ROCCanonicalMatrix{Tv,Ti},AbstractROCVendorSparseMatrix{Tv,Ti}}
const AbstractROCSparseVector{Tv,Ti} = ROCSparseVector{Tv,Ti}

const ROCSparseVecOrMat = Union{ROCSparseVector,ROCSparseMatrix}


## constructors

# From buffers: these borrow buffers that have the requested types, and trust the caller to
# provide sorted and unique indices, like SparseArrays' raw constructors.
for (alias, generic) in ((:ROCSparseMatrixCSR, :GPUSparseMatrixCSR),
                         (:ROCSparseMatrixCSC, :GPUSparseMatrixCSC),
                         (:ROCSparseMatrixCOO, :GPUSparseMatrixCOO))
    @eval begin
        $alias(p::ROCVector{<:Integer}, i::ROCVector{<:Integer}, v::ROCVector,
               dims::NTuple{2,Integer}) =
            $alias{eltype(v),Cint}(p, i, v, dims)
        $alias{Tv}(p::ROCVector{<:Integer}, i::ROCVector{<:Integer}, v::ROCVector,
                   dims::NTuple{2,Integer}) where {Tv} =
            $alias{Tv,Cint}(p, i, v, dims)
        function $alias{Tv,Ti}(p::ROCVector{<:Integer}, i::ROCVector{<:Integer}, v::ROCVector,
                               dims::NTuple{2,Integer}) where {Tv,Ti}
            GPUArrays.check_sparse_dims(Ti, Dims{2}(dims))
            GPUArrays.check_sparse_nnz(Ti, length(v))
            $generic(convert(ROCVector{Ti}, p), convert(ROCVector{Ti}, i),
                     convert(ROCVector{Tv}, v), dims)
        end
    end
end
ROCSparseVector(i::ROCVector{<:Integer}, v::ROCVector, n::Integer) =
    ROCSparseVector{eltype(v),Cint}(i, v, n)
ROCSparseVector{Tv}(i::ROCVector{<:Integer}, v::ROCVector, n::Integer) where {Tv} =
    ROCSparseVector{Tv,Cint}(i, v, n)
function ROCSparseVector{Tv,Ti}(i::ROCVector{<:Integer}, v::ROCVector, n::Integer) where {Tv,Ti}
    GPUArrays.check_sparse_dims(Ti, (Int(n),))
    GPUSparseVector(convert(ROCVector{Ti}, i), convert(ROCVector{Tv}, v), n)
end

ROCSparseMatrixCOO(I::ROCVector{<:Integer}, J::ROCVector{<:Integer}, V::ROCVector) =
    ROCSparseMatrixCOO(I, J, V, (dimlub(I), dimlub(J)))
ROCSparseMatrixCOO{Tv}(I::ROCVector{<:Integer}, J::ROCVector{<:Integer}, V::ROCVector) where {Tv} =
    ROCSparseMatrixCOO{Tv}(I, J, V, (dimlub(I), dimlub(J)))
ROCSparseMatrixCOO{Tv,Ti}(I::ROCVector{<:Integer}, J::ROCVector{<:Integer}, V::ROCVector) where {Tv,Ti} =
    ROCSparseMatrixCOO{Tv,Ti}(I, J, V, (dimlub(I), dimlub(J)))
function coo_prefix(I, J, V, n::Integer)
    0 <= n <= min(length(I), length(J), length(V)) ||
        throw(ArgumentError("$n stored entries exceed the length of the buffers"))
    n == length(I) == length(J) == length(V) && return I, J, V
    return I[1:n], J[1:n], V[1:n]
end
ROCSparseMatrixCOO(I::ROCVector{<:Integer}, J::ROCVector{<:Integer}, V::ROCVector,
                   dims::NTuple{2,Integer}, n::Integer) =
    ROCSparseMatrixCOO(coo_prefix(I, J, V, n)..., dims)
ROCSparseMatrixCOO{Tv}(I::ROCVector{<:Integer}, J::ROCVector{<:Integer}, V::ROCVector,
                       dims::NTuple{2,Integer}, n::Integer) where {Tv} =
    ROCSparseMatrixCOO{Tv}(coo_prefix(I, J, V, n)..., dims)
ROCSparseMatrixCOO{Tv,Ti}(I::ROCVector{<:Integer}, J::ROCVector{<:Integer}, V::ROCVector,
                          dims::NTuple{2,Integer}, n::Integer) where {Tv,Ti} =
    ROCSparseMatrixCOO{Tv,Ti}(coo_prefix(I, J, V, n)..., dims)

# From other arrays: sparse GPU arrays keep their index and pointer types, other arrays get the
# default index type. `{Tv,Ti}` selects `Ti` for both indices and pointers.
roc_indtype(A::GPUArrays.AbstractGPUSparseArray) = SparseArrays.indtype(A)
roc_indtype(A::Union{Transpose,Adjoint,HermOrSym,LinearAlgebra.AbstractTriangular}) =
    roc_indtype(parent(A))
roc_indtype(A::AbstractSparseArray) =
    GPUArrays.sparse_indtype(ROCVector{eltype(A)}, SparseArrays.indtype(A), max(size(A)..., nnz(A) + 1))
roc_indtype(A::Diagonal) =
    GPUArrays.sparse_indtype(ROCVector{eltype(A)}, Int, size(A, 1) + 1)
roc_indtype(A::AbstractArray) =
    GPUArrays.sparse_indtype(ROCVector{eltype(A)}, Int, max(size(A)..., length(A) + 1))
# Materialize wrapped host arrays before uploading them, without making sparse ones dense.
function materialize_host(A::AbstractArray)
    A isa Union{Array,Diagonal,SparseMatrixCSC,SparseVector} && return A
    Adapt.unwrap_type(typeof(A)) <: Union{AbstractGPUArray,GPUArrays.AbstractGPUSparseArray} && return A
    A isa Union{Bidiagonal,Tridiagonal,SymTridiagonal} && return dropzeros!(sparse(A))
    return issparse(A) ? sparse(A) : Array(A)
end
for (alias, generic) in ((:ROCSparseVector, :GPUSparseVector),
                         (:ROCSparseMatrixCSR, :GPUSparseMatrixCSR),
                         (:ROCSparseMatrixCSC, :GPUSparseMatrixCSC),
                         (:ROCSparseMatrixCOO, :GPUSparseMatrixCOO))
    @eval begin
        # conversions to the type of the input return it
        $alias(A::$alias) = A
        $alias{Tv}(A::$alias{Tv}) where {Tv} = A
        $alias{Tv,Ti}(A::$alias{Tv,Ti}) where {Tv,Ti} = A
        $alias(A::AbstractArray) = $alias{eltype(A)}(A)
        function $alias{Tv}(A::AbstractArray) where {Tv}
            B = materialize_host(A)
            return $alias{Tv,roc_indtype(B)}(B)
        end
        $alias{Tv}(A::Union{GPUArrays.GPUSparseArray,GPUArrays.GPUSparseTransposed}) where {Tv} =
            $generic{Tv}(adapt(ROCArray, A))
        $alias{Tv,Ti}(A::AbstractArray) where {Tv,Ti} =
            $generic{Tv,Ti}(adapt(ROCArray, materialize_host(A)))
    end
end

ROCSparseMatrixBSR{T}(p::ROCVector, i::ROCVector, v::ROCVector, dims, b, dir, n) where {T} =
    ROCSparseMatrixBSR{T,Cint}(p, i, v, dims, b, dir, n)
ROCSparseMatrixBSR(p::ROCVector, i::ROCVector, v::ROCVector{T}, b, dir, n, dims) where {T} =
    ROCSparseMatrixBSR{T,Cint}(p, i, v, dims, b, dir, n)
ROCSparseMatrixBSR{T,Ti}(A::ROCSparseMatrixBSR) where {T,Ti} =
    ROCSparseMatrixBSR{T,Ti}(convert(ROCVector{Ti}, A.rowPtr), convert(ROCVector{Ti}, A.colVal),
                             convert(ROCVector{T}, A.nzVal), size(A), A.blockDim, A.dir, A.nnzb)
ROCSparseMatrixBSR{T}(A::ROCSparseMatrixBSR{<:Any,Ti}) where {T,Ti} = ROCSparseMatrixBSR{T,Ti}(A)
ROCSparseMatrixBSR{T}(A::ROCSparseMatrixBSR{T}) where {T} = A
ROCSparseMatrixBSR{T,Ti}(A::ROCSparseMatrixBSR{T,Ti}) where {T,Ti} = A
ROCSparseMatrixBSR{T,Ti}(A::SparseMatrixCSC, b) where {T,Ti} =
    ROCSparseMatrixBSR{T,Ti}(ROCSparseMatrixBSR(ROCSparseMatrixCSR{T,Cint}(A), b))
ROCSparseMatrixBSR{T}(A::SparseMatrixCSC, b) where {T} = ROCSparseMatrixBSR{T,Cint}(A, b)
ROCSparseMatrixBSR(A::SparseMatrixCSC{T}, b) where {T} = ROCSparseMatrixBSR{T,Cint}(A, b)
# other sparse matrices, such as ones with wider pointers, go through CSR
ROCSparseMatrixBSR{T}(A::AbstractSparseMatrix, b) where {T} =
    ROCSparseMatrixBSR(ROCSparseMatrixCSR{T,Cint}(A), b)
ROCSparseMatrixBSR(A::AbstractSparseMatrix{T}, b) where {T} = ROCSparseMatrixBSR{T}(A, b)


## `roc` and `adapt`

# GPUArrays keeps the index type of host sparse arrays. Use `Cint` when the indices fit.
roc_indices(proto::ROCVector, ::Type{Ti}, inds::Vector) where {Ti} =
    copyto!(similar(proto, Ti, length(inds)), convert(Vector{Ti}, inds))

function Adapt.adapt_structure(to::Type{<:ROCArray}, A::SparseMatrixCSC)
    Ti = roc_indtype(A)
    nzVal = adapt(to, nonzeros(A))
    GPUSparseMatrixCSC(roc_indices(nzVal, Ti, getcolptr(A)), roc_indices(nzVal, Ti, rowvals(A)),
                       nzVal, size(A))
end
function Adapt.adapt_structure(to::Type{<:ROCArray}, x::SparseVector)
    Ti = roc_indtype(x)
    nzVal = adapt(to, nonzeros(x))
    GPUSparseVector(roc_indices(nzVal, Ti, nonzeroinds(x)), nzVal, length(x))
end

# For compatibility, `roc` converts real floating-point values in host sparse arrays to Float32,
# including Float16, and keeps complex element types.
Adapt.adapt_storage(::AMDGPU.Float32Adaptor, A::AbstractSparseArray) = adapt(ROCArray, A)
Adapt.adapt_storage(::AMDGPU.Float32Adaptor, A::AbstractSparseArray{<:AbstractFloat}) =
    adapt(ROCArray{Float32}, A)

check_index_base(index::SparseChar) = index == 'O' ||
    throw(ArgumentError("index base '$index' is not supported, sparse arrays have one-based indices"))

# densify on the device (the generic constructors go through a host array)
densifiable(A) = A
densifiable(A::ROCStoredTriangular) = sparse(A)
for (N, S) in ((1, :ROCSparseVector), (2, :ROCStoredMatrix), (2, :ROCStoredWrapped),
               (2, :ROCStoredTriangular))
    @eval begin
        ROCArray{T,$N,B}(A::$S) where {T,B} =
            copyto!(ROCArray{T,$N,B}(undef, size(A)), densifiable(A))
        ROCArray{T,$N,B}(A::$S{T}) where {T,B} =
            copyto!(ROCArray{T,$N,B}(undef, size(A)), densifiable(A))
        ROCArray{T,$N}(A::$S) where {T} = copyto!(ROCArray{T,$N}(undef, size(A)), densifiable(A))
        function ROCArray{T,$N}(A::$S{T}; ind::SparseChar='O', index::SparseChar=ind) where {T}
            check_index_base(index)
            copyto!(ROCArray{T,$N}(undef, size(A)), densifiable(A))
        end
        ROCArray{T}(A::$S) where {T} = ROCArray{T,$N}(A)
        ROCArray(A::$S) = ROCArray{eltype(A),$N}(A)
    end
end

## deprecated properties

@inline function Base.getproperty(x::ROCSparseVector, s::Symbol)
    if s === :iPtr
        Base.depwarn("`x.iPtr` is deprecated, use `SparseArrays.nonzeroinds(x)` instead.", :iPtr)
        return getfield(x, :nzInd)
    elseif s === :nnz
        Base.depwarn("`x.nnz` is deprecated, use `nnz(x)` instead.", :nnz)
        return convert(SparseArrays.indtype(x), nnz(x))
    end
    return getfield(x, s)
end
# GPUArrays issues the deprecation warning
Base.setproperty!(x::ROCSparseVector, s::Symbol, v) =
    invoke(setproperty!, Tuple{GPUArrays.GPUSparseArray,Symbol,Any}, x, s === :iPtr ? :nzInd : s, v)
@inline function Base.getproperty(A::ROCCanonicalMatrix, s::Symbol)
    if s === :nnz
        Base.depwarn("`A.nnz` is deprecated, use `nnz(A)` instead.", :nnz)
        return convert(SparseArrays.indtype(A), nnz(A))
    elseif s === :analysis_cache
        Base.depwarn("`A.analysis_cache` is deprecated, use `GPUArrays.sparse_cache(A)` instead.", :analysis_cache)
        return GPUArrays.sparse_cache(A)
    end
    return getfield(A, s)
end


## BSR array interface

Base.size(A::ROCSparseMatrixBSR) = A.dims
function Base.size(A::ROCSparseMatrixBSR, d::Integer)
    d >= 1 || throw(ArgumentError("dimension must be ≥ 1, got $d"))
    return d <= 2 ? A.dims[d] : 1
end
Base.length(A::ROCSparseMatrixBSR) = prod(A.dims)
# the index type can hold the number of blocks, but maybe not the number of values
SparseArrays.nnz(A::ROCSparseMatrixBSR) = Int(A.nnzb) * A.blockDim * A.blockDim
SparseArrays.nonzeros(A::ROCSparseMatrixBSR) = A.nzVal

Base.similar(A::ROCSparseMatrixBSR{Tv,Ti}) where {Tv,Ti} =
    ROCSparseMatrixBSR{Tv,Ti}(copy(A.rowPtr), copy(A.colVal), similar(nonzeros(A)), size(A),
                              A.blockDim, A.dir, A.nnzb)
Base.similar(A::ROCSparseMatrixBSR{<:Any,Ti}, ::Type{T}) where {T,Ti} =
    ROCSparseMatrixBSR{T,Ti}(copy(A.rowPtr), copy(A.colVal), similar(nonzeros(A), T), size(A),
                             A.blockDim, A.dir, A.nnzb)
Base.copy(A::ROCSparseMatrixBSR) =
    ROCSparseMatrixBSR{eltype(A),eltype(A.rowPtr)}(copy(A.rowPtr), copy(A.colVal),
                                                   copy(nonzeros(A)), size(A), A.blockDim,
                                                   A.dir, A.nnzb)

function Base.copyto!(dst::ROCSparseMatrixBSR, src::ROCSparseMatrixBSR)
    size(dst) == size(src) ||
        throw(DimensionMismatch("destination has size $(size(dst)), source has size $(size(src))"))
    dst === src && return dst
    for (d, s) in ((dst.rowPtr, src.rowPtr), (dst.colVal, src.colVal), (dst.nzVal, src.nzVal))
        resize!(d, length(s))
        copyto!(d, s)
    end
    dst.blockDim = src.blockDim
    dst.dir = src.dir
    dst.nnzb = src.nnzb
    return dst
end

function Base.getindex(A::ROCSparseMatrixBSR{T}, i0::Integer, i1::Integer) where T
    @boundscheck checkbounds(A, i0, i1)
    i0_block, i0_idx = fldmod1(i0, A.blockDim)
    i1_block, i1_idx = fldmod1(i1, A.blockDim)
    block_idx = A.dir == 'R' ? (i0_idx - 1) * A.blockDim + i1_idx :
                               (i1_idx - 1) * A.blockDim + i0_idx
    c1 = Int(A.rowPtr[i0_block])
    c2 = Int(A.rowPtr[i0_block+1] - 1)
    (c1 > c2) && return zero(T)
    c1 = searchsortedfirst(A.colVal, i1_block, c1, c2, Base.Order.Forward)
    (c1 > c2 || A.colVal[c1] != i1_block) && return zero(T)
    return nonzeros(A)[(c1 - 1) * A.blockDim * A.blockDim + block_idx]
end

Base.getindex(A::ROCSparseMatrixBSR, I::Tuple{Integer,Integer}) = A[I...]
Base.getindex(A::ROCSparseMatrixBSR, ::Colon, ::Colon) = copy(A)

SparseArrays.findnz(A::ROCSparseMatrixBSR) = findnz(ROCSparseMatrixCSR(A))
SparseArrays.SparseMatrixCSC(A::ROCSparseMatrixBSR) = SparseMatrixCSC(ROCSparseMatrixCSR(A))
Base.Array(A::ROCSparseMatrixBSR) = Array(ROCSparseMatrixCSR(A))
Base.collect(A::ROCSparseMatrixBSR) = Array(A)
Base.copyto!(dst::Matrix, A::ROCSparseMatrixBSR) = copyto!(dst, ROCSparseMatrixCSR(A))
ROCArray(A::ROCSparseMatrixBSR) = ROCArray(ROCSparseMatrixCSR(A))
ROCArray{T}(A::ROCSparseMatrixBSR) where {T} = ROCArray{T}(ROCSparseMatrixCSR(A))
Adapt.adapt_storage(::Type{Array}, A::ROCSparseMatrixBSR) = SparseMatrixCSC(A)

Base.show(io::IO, A::ROCSparseMatrixBSR) = show(io, SparseMatrixCSC(A))
function Base.show(io::IO, ::MIME"text/plain", A::ROCSparseMatrixBSR)
    xnnz = nnz(A)
    m, n = size(A)
    print(io, m, "×", n, " ", typeof(A), " with ", xnnz, " stored ",
              xnnz == 1 ? "entry" : "entries")
    if !(m == 0 || n == 0)
        println(io, ":")
        Base.print_array(IOContext(io, :typeinfo => eltype(A)), SparseMatrixCSC(A))
    end
end

# what kernels receive; GPUArrays adapts the other formats
struct ROCSparseDeviceMatrixBSR{Tv,Ti,Vi,Vv} <: SparseArrays.AbstractSparseMatrix{Tv,Ti}
    rowPtr::Vi
    colVal::Vi
    nzVal::Vv
    dims::Dims{2}
    blockDim::Ti
    dir::Char
    nnz::Ti
end
Base.size(A::ROCSparseDeviceMatrixBSR) = A.dims
SparseArrays.nnz(A::ROCSparseDeviceMatrixBSR) = length(A.nzVal)
SparseArrays.nonzeros(A::ROCSparseDeviceMatrixBSR) = A.nzVal
function Adapt.adapt_structure(to::AMDGPU.Runtime.Adaptor, A::ROCSparseMatrixBSR{T,Ti}) where {T,Ti}
    p, i, v = adapt(to, A.rowPtr), adapt(to, A.colVal), adapt(to, A.nzVal)
    ROCSparseDeviceMatrixBSR{T,Ti,typeof(p),typeof(v)}(p, i, v, size(A), A.blockDim, A.dir, A.nnzb)
end
