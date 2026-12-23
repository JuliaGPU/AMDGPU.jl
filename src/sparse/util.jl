"""
check that the dimensions of matrix `X` and vector `Y` make sense for a multiplication
"""
function chkmvdims(X, n, Y, m)
    if length(X) != n
        throw(DimensionMismatch("X must have length $n, but has length $(length(X))"))
    elseif length(Y) != m
        throw(DimensionMismatch("Y must have length $m, but has length $(length(Y))"))
    end
end

"""
check that the dimensions of matrices `X` and `Y` make sense for a multiplication
"""
function chkmmdims( B, C, k, l, m, n )
    if size(B) != (k,l)
        throw(DimensionMismatch("B has dimensions $(size(B)) but needs ($k,$l)"))
    elseif size(C) != (m,n)
        throw(DimensionMismatch("C has dimensions $(size(C)) but needs ($m,$n)"))
    end
end

"""
check that the BSR matrix `A` has no partial blocks: rocSPARSE processes entire blocks, and can
access the dense operands out of bounds
"""
function chkwholeblocks(A)
    whole_blocks(A) || throw(ArgumentError("The dimensions of A must be a multiple of its block size, but A has dimensions $(size(A)) and block size $(A.blockDim). Use a CSR matrix instead."))
end

"""
    with_workspace([eltyp=UInt8], size) do workspace
        ...
    end

Create a GPU workspace vector with element type `eltyp` and size
in number of elements (in the default case of an UInt8 element type
this equals to the amount of bytes) specified by `size`,
and pass it to the do block.
"""
@inline with_workspace(f, size::Union{Integer,Function}) =
    with_workspace(f, UInt8, isa(size, Integer) ? ()->size : size)

function with_workspace(
    f::Function, eltyp::Type{T}, size::Union{Integer,Function},
) where {T}
    get_size() = Int(isa(size, Integer) ? size : size()::Integer)
    workspace = ROCVector{T}(undef, get_size())
    res = f(workspace)
    AMDGPU.unsafe_free!(workspace)
    return res
end

function check_cint_indices(op, sizes::Integer...)
    for sz in sizes
        sz <= typemax(Cint) || throw(ArgumentError(
            "$op uses 32-bit indices in rocSPARSE, which cannot represent a size of $sz"))
    end
    return
end
cint_indices(x::ROCVector) = convert(ROCVector{Cint}, x)

"""
    cint_view(A)

The legacy routines of rocSPARSE only take 32-bit indices (`rocsparse_int`). Return `A`
with `Cint` indices, sharing its values (which in-place routines update), or `A` itself if
its indices are `Cint` already.
"""
cint_view(A::ROCCanonicalSparse{<:Any,Cint}) = A
cint_view(A::ROCSparseMatrixBSR{<:Any,Cint}) = A
function cint_view(A::ROCCanonicalSparse)
    check_cint_indices("this routine", size(A)..., nnz(A) + 1)
    inds..., vals = GPUArrays.sparse_buffers(A)
    return GPUArrays.sparse_format_type(A)(map(cint_indices, inds)..., vals,
                                           A isa ROCSparseVector ? length(A) : size(A))
end
cint_view(A::ROCSparseMatrixBSR) =
    ROCSparseMatrixBSR{eltype(A),Cint}(A.rowPtr, A.colVal, nonzeros(A), size(A), A.blockDim,
                                       A.dir, A.nnzb)
