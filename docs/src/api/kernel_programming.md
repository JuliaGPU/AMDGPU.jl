# Kernel Programming

## Launch Configuration

While an almost arbitrarily large number of workitems can be executed per
kernel launch, the hardware can only support executing a limited number of
wavefronts at one time.

To alleviate this, the compiler calculates the
"occupancy" of each compiled kernel (which is the number of wavefronts that can
be simultaneously executing on the GPU), and passes this information to the
hardware; the hardware then launches a limited number of wavefronts at once,
based on the kernel's "occupancy" values.

The rest of the wavefronts are not
launched until hardware resources become available, which means that a kernel
with better occupancy will see more of its wavefronts executing simultaneously
(which often leads to better performance). Suffice to say, it's important to
know the occupancy of kernels if you want the best performance.

Like CUDA.jl, AMDGPU.jl has the ability to calculate kernel occupancy, with the
`launch_configuration` function:

```julia
kernel = @roc launch=false mykernel(args...)
occupancy = AMDGPU.launch_configuration(kernel)
@show occupancy.gridsize
@show occupancy.groupsize
```

Specifically, `launch_configuration` calculates the occupancy of
`mykernel(args...)`, and then calculates an optimal groupsize based on the
occupancy.
This value can then be used to select the groupsize for the kernel:

```julia
@roc groupsize=occupancy.groupsize mykernel(args...)
```

```@docs
AMDGPU.@roc
AMDGPU.Runtime.HIPKernel
AMDGPU.Compiler.hipfunction
```

## Atomics

AMDGPU.jl relies on [Atomix.jl](https://github.com/JuliaConcurrent/Atomix.jl)
for atomics.

Example of a kernel that computes atomic max:

```julia
using AMDGPU

function ker_atomic_max!(target, source, indices)
    i = workitemIdx().x + (workgroupIdx().x - 0x1) * workgroupDim().x
    idx = indices[i]
    v = source[i]
    AMDGPU.@atomic max(target[idx], v)
    return
end

n, bins = 1024, 32
source = ROCArray(rand(UInt32, n))
indices = ROCArray(rand(1:bins, n))
target = ROCArray(zeros(UInt32, bins))
@roc groupsize=256 gridsize=4 ker_atomic_max!(target, source, indices)
```

By default, AMDGPU.jl assumes that atomic read-modify-write operations with a scope
narrower than the system scope (such as the device scope that `AMDGPU.@atomic` uses)
access memory that is neither fine-grained nor remote (on another GPU). This lets the
compiler use hardware atomic instructions instead of compare-and-swap loops. Host memory
(`HostBuffer`, e.g. from `unsafe_wrap`) and memory of other devices do not satisfy this
assumption: on some systems, hardware atomics on them silently have no effect. For
atomics on such memory, pass `atomic_memory_assumptions=false` to `@roc` or
`hipfunction`, or use the system scope (`UnsafeAtomics.system`). Doing so only removes
the compiler's assumption; it does not make atomics work over an interconnect that lacks
support for them. Synchronizing with the host or another GPU also requires the system
scope.

`unsafe_fp_atomics` (default `true`) independently allows floating-point atomic additions to
ignore the floating-point denormal mode, which some GPUs need to use hardware instructions.

## Wave Matrix Multiply Accumulate (WMMA)

Perform following computation `D = A ⋅ B + C`.

### RDNA 3 (gfx1100-gfx1199)

Currently RDNA 3 supports the following types:
- `FP16 ⋅ FP16 + FP32 -> FP32`;
- `BFP16 ⋅ BFP16 + FP32 -> FP32`.

All WMMA functionality for RDNA 3 is in the `AMDGPU.Device.WMMA_RDNA3` submodule.
The tile dimensions are fixed at 16×16×16 (`WMMA_RDNA3.M`, `WMMA_RDNA3.N`, `WMMA_RDNA3.K`).

!!! compat "AMDGPU v2"
    The `AMDGPU.Device.WMMA_RDNA3` module is also exported as `AMDGPU.Device.WMMA` for the AMDGPU v2 release cycle.

### RDNA 4 (gfx1200+)

RDNA 4 introduces a simplified VGPR layout for WMMA operations with the following improvements:
- Cleaner data distribution with no duplication (128-bit vs 256-bit in RDNA 3)
- Each lane handles 8 elements for A and B fragments (vs 16 with duplication in RDNA 3)
- Support for FP8 and BF8 types (requires LLVM 18+ and ROCm 6.0+)
- New intrinsic names with `_gfx12` suffix

All WMMA functionality for RDNA 4 is in the `AMDGPU.Device.WMMA_RDNA4` submodule.
The tile dimensions remain at 16×16×16 (`WMMA_RDNA4.M`, `WMMA_RDNA4.N`, `WMMA_RDNA4.K`).

**Supported types on RDNA 4:**
- `FP16 ⋅ FP16 + FP32 -> FP32`
- `BFP16 ⋅ BFP16 + FP32 -> FP32`
- `FP8 ⋅ FP8 + FP32 -> FP32` (experimental)
- `BF8 ⋅ BF8 + FP32 -> FP32` (experimental)

### Common Features

Both RDNA 3 and RDNA 4 support the following layout types:

### Layout types

Two layout types control how matrices are read from and written to memory:

- `WMMA_RDNA3.ColMajor` / `WMMA_RDNA4.ColMajor` — column-major (Julia/Fortran) order: element `(row, col)` is at `ptr[col * stride + row]`.
- `WMMA_RDNA3.RowMajor` / `WMMA_RDNA4.RowMajor` — row-major (C) order: element `(row, col)` is at `ptr[row * stride + col]`.

### API

#### RDNA 3 API

```@docs
AMDGPU.Device.WMMA_RDNA3.Fragment
AMDGPU.Device.WMMA_RDNA3.fill_c
AMDGPU.Device.WMMA_RDNA3.load_a
AMDGPU.Device.WMMA_RDNA3.load_b
AMDGPU.Device.WMMA_RDNA3.load_c
AMDGPU.Device.WMMA_RDNA3.store_d
AMDGPU.Device.WMMA_RDNA3.mma
```

#### RDNA 4 API

```@docs
AMDGPU.Device.WMMA_RDNA4.Fragment
AMDGPU.Device.WMMA_RDNA4.fill_c
AMDGPU.Device.WMMA_RDNA4.load_a
AMDGPU.Device.WMMA_RDNA4.load_b
AMDGPU.Device.WMMA_RDNA4.load_c
AMDGPU.Device.WMMA_RDNA4.store_d
AMDGPU.Device.WMMA_RDNA4.mma
```

`load_c` and `store_d` accept pointer types `Float32`, `Float16`, and `BFloat16`.
When `T` is `Float16` or `BFloat16`, values are widened to `Float32` on load and
narrowed back on store, so the `FragmentC_F32` accumulator type is always `Float32`
regardless of the backing buffer type.

**Note:** For RDNA 4, the same behavior applies, but the underlying LLVM intrinsics
use the new `_gfx12` suffix and have a simplified VGPR layout.

### Example

Below is a matrix multiplication kernel using WMMA with column-major inputs.
Pass `WMMA_RDNA3.RowMajor` instead to load from row-major (C-style) buffers.

!!! note "Hardware Requirements"
    `WMMA_RDNA3` only works on RDNA 3 (gfx11) GPUs; on RDNA 4 (gfx12), compiling it fails
    with an LLVM instruction selection error. On RDNA 4, use `WMMA_RDNA4` instead, which
    has the same API: replace `WMMA_RDNA3` with `WMMA_RDNA4` in the code below.

```@example
using AMDGPU
using AMDGPU.Device: WMMA_RDNA3

function wmma_kernel!(C, A::AbstractArray{T}, B, M::Int32, N::Int32, K::Int32, layout) where T
    tile_row = (workgroupIdx().x - Int32(1)) * Int32(WMMA_RDNA3.M)
    tile_col = (workgroupIdx().y - Int32(1)) * Int32(WMMA_RDNA3.N)

    C_ptr = pointer(C)
    A_ptr = pointer(A)
    B_ptr = pointer(B)

    c_frag = WMMA_RDNA3.fill_c(Float32, 0f0)
    k = Int32(0)
    while k < K
        a_ptr, a_stride = _a_tile(A_ptr, layout, tile_row, k, M, K, T)
        b_ptr, b_stride = _b_tile(B_ptr, layout, tile_col, k, N, K, T)

        a_frag = WMMA_RDNA3.load_a(a_ptr, a_stride, layout)
        b_frag = WMMA_RDNA3.load_b(b_ptr, b_stride, layout)
        c_frag = WMMA_RDNA3.mma(a_frag, b_frag, c_frag)

        k += Int32(WMMA_RDNA3.K)
    end

    c_ptr = C_ptr + (tile_col * M + tile_row) * Int32(sizeof(Float32))
    WMMA_RDNA3.store_d(c_ptr, c_frag, M, WMMA_RDNA3.ColMajor)
    return
end

# Tile pointer + stride helpers — dispatched on layout, DCE'd by the compiler.
_a_tile(ptr, ::Type{WMMA_RDNA3.ColMajor}, tile_row, k, M, K, ::Type{T}) where T =
    ptr + (k * M + tile_row) * Int32(sizeof(T)), M
_a_tile(ptr, ::Type{WMMA_RDNA3.RowMajor}, tile_row, k, M, K, ::Type{T}) where T =
    ptr + (tile_row * K + k) * Int32(sizeof(T)), K

_b_tile(ptr, ::Type{WMMA_RDNA3.ColMajor}, tile_col, k, N, K, ::Type{T}) where T =
    ptr + (tile_col * K + k) * Int32(sizeof(T)), K
_b_tile(ptr, ::Type{WMMA_RDNA3.RowMajor}, tile_col, k, N, K, ::Type{T}) where T =
    ptr + (k * N + tile_col) * Int32(sizeof(T)), N

M, N, K = 32, 32, 32
A_host = Float16.(rand(M, K))
B_host = Float16.(rand(K, N))
A, B = ROCArray(A_host), ROCArray(B_host)
C = ROCArray(zeros(Float32, M, N))

tiles_m, tiles_n = M ÷ WMMA_RDNA3.M, N ÷ WMMA_RDNA3.N
@roc gridsize=(tiles_m, tiles_n) groupsize=32 wmma_kernel!(
    C, A, B, Int32(M), Int32(N), Int32(K), WMMA_RDNA3.ColMajor)

@assert maximum(abs.(Float32.(C) .- (Float32.(A) * Float32.(B)))) < 0.1
```

### RDNA 4 Example

Here's the same example adapted for RDNA 4:

!!! note "Hardware Requirements"
    WMMA instructions for RDNA 4 require gfx1200+ GPUs. This code will only execute
    successfully on compatible hardware with ROCm 6.0+ and LLVM 18+.

```julia
using AMDGPU
using AMDGPU.Device: WMMA_RDNA4

function wmma_rdna4_kernel!(C, A::AbstractArray{T}, B, M::Int32, N::Int32, K::Int32, layout) where T
    tile_row = (workgroupIdx().x - Int32(1)) * Int32(WMMA_RDNA4.M)
    tile_col = (workgroupIdx().y - Int32(1)) * Int32(WMMA_RDNA4.N)

    C_ptr = pointer(C)
    A_ptr = pointer(A)
    B_ptr = pointer(B)

    c_frag = WMMA_RDNA4.fill_c(Float32, 0f0)
    k = Int32(0)
    while k < K
        a_ptr, a_stride = _a_tile(A_ptr, layout, tile_row, k, M, K, T)
        b_ptr, b_stride = _b_tile(B_ptr, layout, tile_col, k, N, K, T)

        a_frag = WMMA_RDNA4.load_a(a_ptr, a_stride, layout)
        b_frag = WMMA_RDNA4.load_b(b_ptr, b_stride, layout)
        c_frag = WMMA_RDNA4.mma(a_frag, b_frag, c_frag)

        k += Int32(WMMA_RDNA4.K)
    end

    c_ptr = C_ptr + (tile_col * M + tile_row) * Int32(sizeof(Float32))
    WMMA_RDNA4.store_d(c_ptr, c_frag, M, WMMA_RDNA4.ColMajor)
    return
end

# Tile pointer + stride helpers — dispatched on layout, DCE'd by the compiler.
_a_tile(ptr, ::Type{WMMA_RDNA4.ColMajor}, tile_row, k, M, K, ::Type{T}) where T =
    ptr + (k * M + tile_row) * Int32(sizeof(T)), M
_a_tile(ptr, ::Type{WMMA_RDNA4.RowMajor}, tile_row, k, M, K, ::Type{T}) where T =
    ptr + (tile_row * K + k) * Int32(sizeof(T)), K

_b_tile(ptr, ::Type{WMMA_RDNA4.ColMajor}, tile_col, k, N, K, ::Type{T}) where T =
    ptr + (tile_col * K + k) * Int32(sizeof(T)), K
_b_tile(ptr, ::Type{WMMA_RDNA4.RowMajor}, tile_col, k, N, K, ::Type{T}) where T =
    ptr + (k * N + tile_col) * Int32(sizeof(T)), N

M, N, K = 32, 32, 32
A_host = Float16.(rand(M, K))
B_host = Float16.(rand(K, N))
A, B = ROCArray(A_host), ROCArray(B_host)
C = ROCArray(zeros(Float32, M, N))

tiles_m, tiles_n = M ÷ WMMA_RDNA4.M, N ÷ WMMA_RDNA4.N
@roc groupsize=32 gridsize=(tiles_m, tiles_n) wmma_rdna4_kernel!(
    C, A, B, Int32(M), Int32(N), Int32(K), WMMA_RDNA4.ColMajor)

@assert maximum(abs.(Float32.(C) .- (Float32.(A) * Float32.(B)))) < 0.1
```

## Matrix Fused Multiply-Add (MFMA)

On CDNA, a wavefront of 64 lanes computes `D = A * B + C` with
`AMDGPU.Device.MFMA_CDNA`. By default the inputs have dimensions 16×K and K×16.
Use `MFMA_CDNA.K(T)` for the step along the reduction dimension for input type `T`.
Pass a `MFMA_CDNA.Shape{M, N, K}` as the last argument of the loads to select another
instruction, with inputs M×K and K×N:

| Input type | Accumulator | M×N×K | Targets |
|:-----------|:------------|:------|:--------|
| `Float16` | `Float32` | 16×16×16 (default) | gfx908, gfx90a, gfx942, gfx950 |
| `Float16` | `Float32` | 32×32×8 | gfx90a, gfx942, gfx950 |
| `Float16` | `Float32` | 16×16×32, 32×32×16 | gfx950 (Julia 1.13) |
| `BFloat16` | `Float32` | 16×16×16 (default), 32×32×8 | gfx90a, gfx942, gfx950 |
| `BFloat16` | `Float32` | 16×16×32, 32×32×16 | gfx950 (Julia 1.13) |
| `Float32` | `Float32` | 16×16×4 (default) | gfx908, gfx90a, gfx942, gfx950 |
| `Float32` | `Float32` | 32×32×2 | gfx90a, gfx942, gfx950 |
| `Float32`, multiplied at reduced precision (XF32) | `Float32` | 16×16×8, 32×32×4 | gfx942 |
| `Float64` | `Float64` | 16×16×4 (default) | gfx90a, gfx942, gfx950 |
| `Int8` | `Int32` | 16×16×16, 32×32×8 | gfx90a |
| `Int8` | `Int32` | 16×16×32, 32×32×16 | gfx942, gfx950 |
| `Int8` | `Int32` | 16×16×64, 32×32×32 | gfx950 (Julia 1.13) |

The memory buffers for `C` and `D` hold the accumulator type, or `Float16` or `BFloat16`
for a `Float32` accumulator. The caller must select an instruction supported by the target.
For any other, compiling the kernel fails.

All 64 lanes must execute every load, store and `mma`. For each load or store, every
lane passes the same tile base pointer, leading dimension (in elements) and layout
(`MFMA_CDNA.ColMajor` or `MFMA_CDNA.RowMajor`). The whole tile must be accessible.
Each lane passes its own fragments to `mma`.

With zero-based lanes and coordinates, lane `l` holds row `l % M` of `A` and column
`l % N` of `B` for `k = L * (l ÷ M) .+ (0:L-1)`, where `L = M * K ÷ 64`. It holds column
`l % N` of `C` and `D`, for a 16×16 `Float32` or `Int32` accumulator at rows
`4 * (l ÷ 16) .+ (0:3)`. See the register layouts in AMD's
[Matrix Instruction Calculator](https://github.com/ROCm/amd_matrix_instruction_calculator/blob/94b1f16bf3a2c7089f0f3ec0b3eb303396a18776/matrix_calculator.py#L5401-L5530).

```@docs
AMDGPU.Device.MFMA_CDNA.INSTRUCTIONS
AMDGPU.Device.MFMA_CDNA.Shape
AMDGPU.Device.MFMA_CDNA.K
AMDGPU.Device.MFMA_CDNA.Fragment
AMDGPU.Device.MFMA_CDNA.fill_c
AMDGPU.Device.MFMA_CDNA.load_a
AMDGPU.Device.MFMA_CDNA.load_b
AMDGPU.Device.MFMA_CDNA.load_c
AMDGPU.Device.MFMA_CDNA.store_d
AMDGPU.Device.MFMA_CDNA.mma
```

For example, the following kernel multiplies two 16×16 column-major matrices,
adding a seed matrix `C`. Launch it with one group of 64 work-items.

```julia
using AMDGPU
using AMDGPU.Device: MFMA_CDNA

function mfma_kernel!(D, A, B, C)
    layout = MFMA_CDNA.ColMajor
    a = MFMA_CDNA.load_a(pointer(A), Int32(16), layout)
    b = MFMA_CDNA.load_b(pointer(B), Int32(16), layout)
    c = MFMA_CDNA.load_c(pointer(C), Int32(16), layout)
    MFMA_CDNA.store_d(pointer(D), MFMA_CDNA.mma(a, b, c), Int32(16), layout)
    return
end

A, B = ROCArray(rand(Float16, 16, 16)), ROCArray(rand(Float16, 16, 16))
C = ROCArray(rand(Float32, 16, 16))
D = similar(C)
@roc groupsize=64 mfma_kernel!(D, A, B, C)
```

For a tiled GEMM with multiple workgroups and both layouts, see `test/mfma_cdna_tests.jl`.

## Device Intrinsics

### Wavefront-Level Primitives

```@docs
AMDGPU.Device.wavefrontsize
AMDGPU.Device.activelane

AMDGPU.Device.ballot
AMDGPU.Device.ballot_sync
AMDGPU.Device.activemask

AMDGPU.Device.bpermute
AMDGPU.Device.permute

AMDGPU.Device.shfl
AMDGPU.Device.shfl_sync
AMDGPU.Device.shfl_up
AMDGPU.Device.shfl_up_sync
AMDGPU.Device.shfl_down
AMDGPU.Device.shfl_down_sync
AMDGPU.Device.shfl_xor
AMDGPU.Device.shfl_xor_sync

AMDGPU.Device.any_sync
AMDGPU.Device.all_sync
```
