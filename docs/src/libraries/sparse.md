# Sparse Arrays

AMDGPU.jl provides these sparse array types in the `AMDGPU.rocSPARSE` submodule:

- `ROCSparseMatrixCSR` — compressed sparse row (the usual default for GPU work).
- `ROCSparseMatrixCSC` — compressed sparse column.
- `ROCSparseMatrixCOO` — coordinate format.
- `ROCSparseMatrixBSR` — block compressed sparse row, for matrices that consist of dense blocks.
- `ROCSparseVector` — sparse vector.

Except for `ROCSparseMatrixBSR`, these are [GPUArrays.jl](https://github.com/JuliaGPU/GPUArrays.jl) sparse arrays with `ROCVector` storage. They support most operations of SparseArrays and LinearAlgebra, and can be passed directly to kernels.

Convert a host `SparseMatrixCSC` to upload it, and convert back to download it:

```julia
using AMDGPU, SparseArrays
using AMDGPU.rocSPARSE

S  = sprand(Float32, 1000, 1000, 0.01)
dS = ROCSparseMatrixCSR(S)        # upload to the GPU

SparseMatrixCSC(dS)               # download back to the host
```

## Operations

Sparse matrix–vector (SpMV) and matrix–matrix (SpMM) products use the standard `*` operator:

```julia
x = AMDGPU.rand(Float32, 1000)
y = dS * x                        # SpMV

B = AMDGPU.rand(Float32, 1000, 8)
Y = dS * B                        # SpMM
```

These products use AMD's [rocSPARSE](https://github.com/ROCm/rocSPARSE) library when it supports them, which requires both operands to have the same element type: `Float32`, `Float64`, `ComplexF32` or `ComplexF64`. GPUArrays.jl supplies kernels for other products, including those with `Symmetric` and `Hermitian` wrappers. To use such a wrapper repeatedly, build the full matrix once with `sparse(Symmetric(dS))`.

CSR, CSC and COO matrices cache rocSPARSE's analysis of their sparsity pattern. Later products can reuse it if the operation and the dimensions of the dense operands stay the same. Operations that change the pattern, such as `copyto!`, clear the cache. After modifying an index buffer directly, for example with `dS.colVal .= cols`, call `rocSPARSE.reset_analysis_cache!(dS)`. Changing only `nonzeros(dS)` requires no action.

Incomplete-factorization preconditioners (`ic0`, `ilu0`) and further sparse routines (conversions between formats, triangular solves, gather/scatter) are available in the `AMDGPU.rocSPARSE` submodule for building iterative solvers on the GPU.

## Migrating to AMDGPU.jl 2.14

Sparse vectors and CSR, CSC and COO matrices are now those of GPUArrays 13. Constructors still default to `Cint` indices when they fit.

- These arrays are immutable. Update values with `nonzeros(A) .= values`. Assigning to a buffer field is deprecated and copies into the existing buffer, which must have the same length.
- `x.iPtr` and `A.nnz` are deprecated in favor of `SparseArrays.nonzeroinds(x)` and `nnz(A)`.
- Constructors that take buffers require sorted, unique indices. COO coordinates must be sorted by row, then column. `sparse` and `sparsevec` accept coordinates in any order and combine duplicates. The `sorted` keyword of `sparse` has no effect.
- Conversions require one-based indices, and throw an error for the index base `'Z'`. Only those between `ROCSparseMatrixCSR` and `ROCSparseMatrixBSR` still support it.
- Conversions between CSR and COO copy the values and indices, instead of sharing them.
- The product of two sparse matrices has the format of the first one, instead of always being CSR. Adding or subtracting a CSC and a CSR matrix does the same.
- `rocSPARSE.gemm!` can resize the buffers of its destination, so these can't be shared with another array.
- `AbstractROCSparseMatrix` and `AbstractROCSparseVector` are no longer abstract types. They still work for dispatch, but can't be subtyped.

The rocSPARSE wrappers `mv!`, `mm!`, `sv2!`, `sm2!`, `ic0!` and `ilu0!` now reject BSR matrices whose dimensions aren't multiples of the block size. `*`, `mul!` and `\` still support these matrices by converting them to CSR.
