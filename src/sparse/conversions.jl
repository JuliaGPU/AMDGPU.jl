# conversions that rocSPARSE provides, or that take arguments specific to AMDGPU.jl

"""
    sparse(x::ROCMatrix; fmt=:csc)

Convert `x` to a sparse matrix in the format `:csc`, `:csr`, `:coo` or `:bsr`, with `Cint` indices
if they fit.
"""
SparseArrays.sparse(A::ROCMatrix; fmt::Symbol=:csc) =
    fmt === :bsr ? ROCSparseMatrixBSR(A) : GPUArrays.sparse_format(fmt)(A)

"""
    sparse(I::ROCVector, J::ROCVector, V::ROCVector, [m, n]; fmt=:csc, combine, sorted=false)

Assemble a sparse matrix from coordinates in any order. Repeated coordinates are combined with
`combine`, which defaults to `+` or, for Boolean values, `|`. The `sorted` keyword is accepted for
compatibility and has no effect.
"""
SparseArrays.sparse(::ROCVector{<:Integer}, ::ROCVector{<:Integer}, ::ROCVector, ::Integer, ::Integer)

# match GPUArrays' `Bool` specialization to avoid ambiguous dispatch
for V in (:ROCVector, :(ROCVector{Bool}))
    @eval SparseArrays.sparse(I::ROCVector{<:Integer}, J::ROCVector{<:Integer}, V::$V,
                              m::Integer, n::Integer; fmt::Symbol=:csc, sorted::Bool=false,
                              combine=GPUArrays.default_combine(eltype(V))) =
        sparse(I, J, V, m, n, combine; fmt)
end

# GPUArrays sorts the entries to convert between CSR and CSC, which is several times slower.
# rocSPARSE only moves the values, so other types can stand in for integers of the same size.
for (elty, stand_in, fname) in ((:Float32, :Float32, :rocsparse_scsr2csc),
                                (:Float64, :Float64, :rocsparse_dcsr2csc),
                                (:ComplexF32, :ComplexF32, :rocsparse_ccsr2csc),
                                (:ComplexF64, :ComplexF64, :rocsparse_zcsr2csc),
                                (:Int32, :Float32, :rocsparse_scsr2csc),
                                (:Int64, :Float64, :rocsparse_dcsr2csc),
                                (:Int128, :ComplexF64, :rocsparse_zcsr2csc))
    @eval function csr2csc(ptr::ROCVector{Cint}, ind::ROCVector{Cint}, val::ROCVector{$elty}, m, n)
        new_ptr = similar(ptr, n + 1)
        new_ind = similar(ind)
        new_val = similar(val)
        function bufferSize()
            out = Ref{Csize_t}()
            rocsparse_csr2csc_buffer_size(
                handle(), m, n, length(val), ptr, ind, rocsparse_action_numeric, out)
            return out[]
        end
        with_workspace(bufferSize) do buffer
            $fname(
                handle(), m, n, length(val), reinterpret($stand_in, val), ptr, ind,
                reinterpret($stand_in, new_val), new_ind, new_ptr,
                rocsparse_action_numeric, 'O', buffer)
        end
        return new_ptr, new_ind, new_val
    end
end
const Csr2cscType = Union{BlasFloat, Int32, Int64, Int128}
function GPUArrays.GPUSparseMatrixCSC(A::ROCSparseMatrixCSR{<:Csr2cscType,Cint})
    nnz(A) == 0 && return GPUArrays.generic_regroup(A)
    GPUSparseMatrixCSC(csr2csc(A.rowPtr, A.colVal, A.nzVal, size(A)...)..., size(A))
end
function GPUArrays.GPUSparseMatrixCSR(A::ROCSparseMatrixCSC{<:Csr2cscType,Cint})
    nnz(A) == 0 && return GPUArrays.generic_regroup(A)
    GPUSparseMatrixCSR(csr2csc(A.colPtr, A.rowVal, A.nzVal, reverse(size(A))...)..., size(A))
end

# accept the old index-base arguments, for one-based indices
for (S, A, base) in ((:ROCSparseMatrixCSR, :ROCMatrix, :ind),
                     (:ROCSparseMatrixCSC, :ROCMatrix, :ind),
                     (:ROCSparseMatrixCOO, :ROCMatrix, :index),
                     (:ROCSparseMatrixCSR, :ROCSparseMatrixCSC, :inda),
                     (:ROCSparseMatrixCSC, :ROCSparseMatrixCSR, :inda))
    @eval begin
        $S(A::$A; $base::SparseChar='O') = $S{eltype(A)}(A; $base)
        function $S{T}(A::$A; $base::SparseChar='O') where {T}
            check_index_base($base)
            return $S{T,roc_indtype(A)}(A)
        end
    end
end
for (S, A) in ((:ROCSparseMatrixCSR, :ROCSparseMatrixCOO), (:ROCSparseMatrixCOO, :ROCSparseMatrixCSR))
    @eval $S(A::$A, ind::SparseChar) = (check_index_base(ind); $S(A))
end

## CSR to BSR and vice-versa

for (fname,elty) in ((:rocsparse_scsr2bsr, :Float32),
                     (:rocsparse_dcsr2bsr, :Float64),
                     (:rocsparse_ccsr2bsr, :ComplexF32),
                     (:rocsparse_zcsr2bsr, :ComplexF64))
    @eval begin
        function ROCSparseMatrixBSR{$elty}(
            csr::ROCSparseMatrixCSR{$elty,Ti}, blockDim::Integer;
            dir::SparseChar = 'R', inda::SparseChar = 'O', indc::SparseChar = 'O',
        ) where {Ti}
            m,n = size(csr)
            mb = cld(m, blockDim)
            nb = cld(n, blockDim)
            if iszero(m) || iszero(n)
                bsrRowPtr = fill!(ROCVector{Cint}(undef, mb + 1), indc == 'O' ? one(Cint) : zero(Cint))
                return ROCSparseMatrixBSR{$elty,Cint}(
                    bsrRowPtr, ROCVector{Cint}(undef, 0), ROCVector{$elty}(undef, 0), size(csr),
                    blockDim, dir, 0)
            end
            check_cint_indices("CSR to BSR conversion", m, n, nnz(csr) + 1)
            csrRowPtr = cint_indices(csr.rowPtr)
            csrColInd = cint_indices(csr.colVal)
            nnz_ref = Ref{Cint}()
            bsrRowPtr = AMDGPU.zeros(Cint,mb + 1)
            rocdesca = ROCMatrixDescriptor('G', 'L', 'N', inda)
            rocdescc = ROCMatrixDescriptor('G', 'L', 'N', indc)

            rocsparse_csr2bsr_nnz(
                handle(), dir, m, n, rocdesca, csrRowPtr,
                csrColInd, blockDim, rocdescc, bsrRowPtr, nnz_ref)

            bsrNzVal = AMDGPU.zeros($elty, nnz_ref[] * blockDim * blockDim )
            bsrColInd = AMDGPU.zeros(Cint, nnz_ref[])

            $fname(
                handle(), dir, m, n,
                rocdesca, nonzeros(csr), csrRowPtr, csrColInd,
                blockDim, rocdescc, bsrNzVal, bsrRowPtr, bsrColInd)

            ROCSparseMatrixBSR{$elty,Cint}(
                bsrRowPtr, bsrColInd, bsrNzVal, size(csr), blockDim, dir, nnz_ref[])
        end
    end
end

for (fname,elty) in ((:rocsparse_sbsr2csr, :Float32),
                     (:rocsparse_dbsr2csr, :Float64),
                     (:rocsparse_cbsr2csr, :ComplexF32),
                     (:rocsparse_zbsr2csr, :ComplexF64))
    @eval begin
        function ROCSparseMatrixCSR{$elty}(
            bsr::ROCSparseMatrixBSR{$elty,Ti};
            inda::SparseChar = 'O', indc::SparseChar = 'O',
        ) where {Ti}
            indc in ('O', 'Z') || throw(ArgumentError("unknown index base '$indc'"))
            m,n = size(bsr)
            mb = cld(m, bsr.blockDim)
            nb = cld(n, bsr.blockDim)
            # rocSPARSE expands whole blocks, which can extend past the matrix
            padded_m, padded_n = mb*Int(bsr.blockDim), nb*Int(bsr.blockDim)
            if iszero(bsr.nnzb) || iszero(mb) || iszero(nb)
                rowPtr = fill!(ROCVector{Ti}(undef, m + 1), indc == 'O' ? one(Ti) : zero(Ti))
                return ROCSparseMatrixCSR{$elty,Ti}(
                    rowPtr, ROCVector{Ti}(undef, 0), ROCVector{$elty}(undef, 0), (m, n))
            end
            check_cint_indices("BSR to CSR conversion", padded_m, padded_n, nnz(bsr) + 1)
            rocdesca = ROCMatrixDescriptor('G', 'L', 'N', inda)
            rocdescc = ROCMatrixDescriptor('G', 'L', 'N', 'O')
            csrRowPtr = AMDGPU.zeros(Cint, padded_m + 1)
            csrColInd = AMDGPU.zeros(Cint, nnz(bsr))
            csrNzVal  = AMDGPU.zeros($elty, nnz(bsr))

            $fname(handle(), bsr.dir, mb, nb,
                   rocdesca, nonzeros(bsr), cint_indices(bsr.rowPtr), cint_indices(bsr.colVal),
                   bsr.blockDim, rocdescc, csrNzVal, csrRowPtr, csrColInd)
            padded = ROCSparseMatrixCSR(csrRowPtr, csrColInd, csrNzVal, (padded_m, padded_n))
            # `Ti` may only be able to represent the cropped matrix
            csr = ROCSparseMatrixCSR{$elty,Ti}(size(padded) == (m, n) ? padded : padded[1:m, 1:n])
            return indc == 'O' ? csr : shift_indices(csr, -1)
        end
    end
end

# implement Int conversions using reinterpreted Float
for (elty, felty) in ((:Int32, :Float32),
                      (:Int64, :Float64),
                      (:Int128, :ComplexF64))
    @eval begin
        function ROCSparseMatrixCSR{$elty}(bsr::ROCSparseMatrixBSR{$elty})
            bsr_compat = ROCSparseMatrixBSR(
                bsr.rowPtr, bsr.colVal,
                reinterpret($felty, bsr.nzVal),
                bsr.blockDim, bsr.dir, bsr.nnzb, size(bsr))
            csr_compat = ROCSparseMatrixCSR(bsr_compat)
            ROCSparseMatrixCSR(
                csr_compat.rowPtr, csr_compat.colVal,
                reinterpret($elty, csr_compat.nzVal), size(csr_compat))
        end

        function ROCSparseMatrixBSR{$elty}(csr::ROCSparseMatrixCSR{$elty}, blockDim)
            csr_compat = ROCSparseMatrixCSR(
                csr.rowPtr, csr.colVal,
                reinterpret($felty, csr.nzVal), size(csr))
            bsr_compat = ROCSparseMatrixBSR(csr_compat, blockDim)
            ROCSparseMatrixBSR(
                bsr_compat.rowPtr, bsr_compat.colVal,
                reinterpret($elty, bsr_compat.nzVal),
                bsr_compat.blockDim, bsr_compat.dir, bsr_compat.nnzb,
                size(bsr_compat))
        end
    end
end

ROCSparseMatrixBSR(coo::ROCSparseMatrixCOO, blockdim) = ROCSparseMatrixBSR(ROCSparseMatrixCSR(coo), blockdim) # no direct conversion
ROCSparseMatrixBSR(csc::ROCSparseMatrixCSC, blockdim) = ROCSparseMatrixBSR(ROCSparseMatrixCSR(csc), blockdim) # no direct conversion
ROCSparseMatrixBSR(csr::ROCSparseMatrixCSR{T}, blockdim; kwargs...) where {T} =
    ROCSparseMatrixBSR{T}(csr, blockdim; kwargs...)
ROCSparseMatrixBSR{T,Ti}(A::ROCCanonicalMatrix, blockdim::Integer; kwargs...) where {T,Ti} =
    ROCSparseMatrixBSR{T,Ti}(ROCSparseMatrixBSR(ROCSparseMatrixCSR{T}(A), blockdim; kwargs...))
ROCSparseMatrixBSR{T}(::ROCSparseMatrixCSR{T}, blockdim; kwargs...) where {T} =
    throw(ArgumentError("rocSPARSE does not support BSR matrices with $T values"))

ROCSparseMatrixCSR(bsr::ROCSparseMatrixBSR{T}; kwargs...) where {T} = ROCSparseMatrixCSR{T}(bsr; kwargs...)
ROCSparseMatrixCSR{T}(::ROCSparseMatrixBSR{T}; kwargs...) where {T} =
    throw(ArgumentError("rocSPARSE does not support BSR matrices with $T values"))
ROCSparseMatrixCSR{T,Ti}(bsr::ROCSparseMatrixBSR) where {T,Ti} =
    GPUSparseMatrixCSR{T,Ti}(ROCSparseMatrixCSR(bsr))
for S in (:ROCSparseMatrixCSC, :ROCSparseMatrixCOO)
    @eval begin
        $S(bsr::ROCSparseMatrixBSR) = $S(ROCSparseMatrixCSR(bsr))
        $S{T}(bsr::ROCSparseMatrixBSR) where {T} = $S{T}(ROCSparseMatrixCSR(bsr))
        $S{T,Ti}(bsr::ROCSparseMatrixBSR) where {T,Ti} = $S{T,Ti}(ROCSparseMatrixCSR(bsr))
    end
end

function ROCSparseMatrixBSR(A::ROCMatrix, blockDim::Integer=max(gcd(size(A)...), 1); ind::SparseChar='O')
    check_index_base(ind)
    ROCSparseMatrixBSR(ROCSparseMatrixCSR{eltype(A),Cint}(A), blockDim)
end
AMDGPU.ROCMatrix{T}(bsr::ROCSparseMatrixBSR{T}; kwargs...) where {T} =
    ROCMatrix{T}(ROCSparseMatrixCSR(bsr; kwargs...))
