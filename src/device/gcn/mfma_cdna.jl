# MFMA (Matrix Fused Multiply-Add) intrinsics for CDNA (gfx908, gfx90a, gfx942, gfx950)
# https://github.com/llvm/llvm-project/blob/main/llvm/test/CodeGen/AMDGPU/llvm.amdgcn.mfma.ll
# Register layouts: AMD Matrix Instruction Calculator.

export MFMA_CDNA

"""
MFMA module for AMD CDNA GPUs (gfx908, gfx90a, gfx942, gfx950), which execute in wave64.
A wavefront computes `D = A ⋅ B + C` with a 16×16 FP32 accumulator. The reduction
dimension `K(T)` is 16 for `Float16` and `BFloat16` inputs and 4 for `Float32` inputs.
The BF16 instruction requires gfx90a or later among these targets.
`C` and `D` can be stored in memory as `Float32` or `Float16`.

All 64 lanes of the wavefront must execute every load, store and `mma`. Each load and store
must get the same tile base pointer, leading dimension and layout on every lane, and memory
that is valid for the whole tile; `mma` only takes the lane's own fragments.

With zero-based lanes and coordinates, lane `l` holds row `l % 16` of `A` and column
`l % 16` of `B` at `k = n * (l ÷ 16) .+ (0:n-1)`, where `n = K(T) ÷ 4`. It holds
column `l % 16` of `C` and `D` at rows `4 * (l ÷ 16) .+ (0:3)`, following AMD's [Matrix
Instruction Calculator](https://github.com/ROCm/amd_matrix_instruction_calculator/blob/94b1f16bf3a2c7089f0f3ec0b3eb303396a18776/matrix_calculator.py#L5401-L5530).
"""
module MFMA_CDNA

export Fragment, M, N, K
export ColMajor, RowMajor
export load_a, load_b, load_c, store_d, mma, fill_c

import Core: LLVMPtr, VecElement
import ..Device: @device_function
import ..activelane
import ...BFloat16s: BFloat16

const M, N = 16, 16
const Input = Union{Float16, BFloat16, Float32}

"""
    K(T)

Reduction dimension of one MFMA instruction for input type `T`.
"""
K(::Type{Float16}) = 16
K(::Type{BFloat16}) = 16
K(::Type{Float32}) = 4

# LLVM takes BF16 operands as <4 x i16>, as in WMMA_RDNA3.
_register_type(::Type{T}) where T = T
_register_type(::Type{BFloat16}) = Int16

const LLVMVec4I16 = NTuple{4, VecElement{Int16}}
const LLVMVec4F16 = NTuple{4, VecElement{Float16}}
const LLVMVec4F32 = NTuple{4, VecElement{Float32}}

"""
    Fragment{M, N, T, L}

A fragment of a matrix for MFMA operations.
- `M`, `N`: logical matrix dimensions this fragment represents a piece of
- `T`: register element type (`Int16` for the bits of a `BFloat16`)
- `L`: number of elements stored per thread

Each thread holds:
- A fragment (16xK) and B fragment (Kx16): 4 FP16 or BF16 values, or 1 FP32 value
- C/D fragment (16x16): 4 FP32 values (4 VGPRs or AGPRs)
"""
struct Fragment{M, N, T, L}
    data::NTuple{L, VecElement{T}}
end

const FragmentA{T} = Fragment{M, 16, T, 4}
const FragmentB{T} = Fragment{16, N, T, 4}
const FragmentA_F32 = Fragment{M, 4, Float32, 1}
const FragmentB_F32 = Fragment{4, N, Float32, 1}
const FragmentC_F32 = Fragment{M, N, Float32, 4}

"""
    ColMajor

Layout type representing a matrix stored in column-major (Julia/Fortran) order,
where `ptr[col * stride + row]` addresses element `(row, col)`.
"""
struct ColMajor end

"""
    RowMajor

Layout type representing a matrix stored in row-major (C) order,
where `ptr[row * stride + col]` addresses element `(row, col)`.
"""
struct RowMajor end

"""
    fill_c(::Type{Float32}, x::Float32)

Create and return fragment for `C` filled with given value `x`.
"""
fill_c(::Type{Float32}, x::Float32) = FragmentC_F32(ntuple(_ -> VecElement(x), Val(4)))

# The 0-based (row, column) of element `e` (1-based) held by `lane` (0-based).
@inline a_index(lane, e, n) = (lane & Int32(15), (lane >> 4) * Int32(n) + Int32(e - 1))
@inline b_index(lane, e, n) = reverse(a_index(lane, e, n))
@inline accumulator_index(lane, e) = b_index(lane, e, 4)

# in bytes, widened first: a large stride overflows Int32
@inline _offset(::Type{ColMajor}, row, col, stride, ::Type{T}) where T =
    (Int(col) * Int(stride) + Int(row)) * sizeof(T)
@inline _offset(::Type{RowMajor}, row, col, stride, ::Type{T}) where T =
    (Int(row) * Int(stride) + Int(col)) * sizeof(T)

# `activelane` counts the active lanes below this one, which is the lane id only when all
# 64 lanes are active: every load, store and `mma` must run on the full wavefront.
# The `_load_*`/`_store_d` methods take the lane explicitly so the host can test them.
@inline _lane() = unsafe_trunc(Int32, activelane())

"""
    load_a(ptr::LLVMPtr{T}, stride::Int32, layout) where T

Load matrix `A` (M×K) from memory and return the resulting fragment.
`T` can be `Float16`, `BFloat16` (except on gfx908) or `Float32`.
`stride` is the leading dimension in number of elements.

- `ColMajor`: column-major storage, `ptr[col * stride + row]`
- `RowMajor`: row-major storage, `ptr[row * stride + col]`
"""
load_a(ptr::LLVMPtr{T}, stride::Int32, layout::Type{L}) where {T <: Input, L} =
    _load_a(ptr, stride, layout, _lane())
function _load_a(ptr::LLVMPtr{T}, stride, layout, lane) where T
    n = K(T) ÷ 4
    data = ntuple(Val(n)) do e
        row, col = a_index(lane, e, n)
        val = unsafe_load(ptr + _offset(layout, row, col, stride, T))
        VecElement(reinterpret(_register_type(T), val))
    end
    return Fragment{M, K(T), _register_type(T), n}(data)
end

"""
    load_b(ptr::LLVMPtr{T}, stride::Int32, layout) where T

Load matrix `B` (K×N) from memory and return the resulting fragment.
`T` can be `Float16`, `BFloat16` (except on gfx908) or `Float32`.
`stride` is the leading dimension in number of elements.

- `ColMajor`: column-major storage, `ptr[col * stride + row]`
- `RowMajor`: row-major storage, `ptr[row * stride + col]`
"""
load_b(ptr::LLVMPtr{T}, stride::Int32, layout::Type{L}) where {T <: Input, L} =
    _load_b(ptr, stride, layout, _lane())
function _load_b(ptr::LLVMPtr{T}, stride, layout, lane) where T
    n = K(T) ÷ 4
    data = ntuple(Val(n)) do e
        row, col = b_index(lane, e, n)
        val = unsafe_load(ptr + _offset(layout, row, col, stride, T))
        VecElement(reinterpret(_register_type(T), val))
    end
    return Fragment{K(T), N, _register_type(T), n}(data)
end

"""
    load_c(ptr::LLVMPtr{T}, stride::Int32, layout) where T

Load matrix `C` (M×N) from memory and return a `FragmentC_F32`.
`stride` is the leading dimension in number of elements.
`T` may be `Float32` or `Float16`; `Float16` values are widened to `Float32` on load.

- `ColMajor`: column-major storage, `ptr[col * stride + row]`
- `RowMajor`: row-major storage, `ptr[row * stride + col]`
"""
load_c(ptr::LLVMPtr{T}, stride::Int32, layout::Type{L}) where {T <: Union{Float32, Float16}, L} =
    _load_c(ptr, stride, layout, _lane())
function _load_c(ptr::LLVMPtr{T}, stride, layout, lane) where T
    data = ntuple(Val(4)) do e
        row, col = accumulator_index(lane, e)
        VecElement(Float32(unsafe_load(ptr + _offset(layout, row, col, stride, T))))
    end
    return FragmentC_F32(data)
end

"""
    store_d(ptr::LLVMPtr{T}, frag::FragmentC_F32, stride::Int32, layout) where T

Store the result matrix `D` to the memory location given by `ptr`.
`T` may be `Float32` or `Float16`; fragment values are narrowed from `Float32` on store.
`stride` is the leading dimension in number of elements.
"""
store_d(ptr::LLVMPtr{T}, frag::FragmentC_F32, stride::Int32, layout::Type{L}) where {T <: Union{Float32, Float16}, L} =
    _store_d(ptr, frag, stride, layout, _lane())
function _store_d(ptr::LLVMPtr{T}, frag, stride, layout, lane) where T
    for e in 1:4
        row, col = accumulator_index(lane, e)
        unsafe_store!(ptr + _offset(layout, row, col, stride, T), T(frag.data[e].value))
    end
    return
end

# The three trailing immediates (cbsz, abid, blgp) control broadcasting between blocks
# and lanes. Zero is the plain product that the layouts above describe.
for (fname, intrinsic, arg_T) in (
    (:_f32_16x16x16_f16, "llvm.amdgcn.mfma.f32.16x16x16f16", LLVMVec4F16),
    (:_f32_16x16x16_bf16, "llvm.amdgcn.mfma.f32.16x16x16bf16.1k", LLVMVec4I16),
    (:_f32_16x16x4_f32, "llvm.amdgcn.mfma.f32.16x16x4f32", Float32),
)
    @eval @device_function $fname(a::$arg_T, b::$arg_T, c::LLVMVec4F32) = ccall(
        $intrinsic, llvmcall, LLVMVec4F32,
        ($arg_T, $arg_T, LLVMVec4F32, Int32, Int32, Int32), a, b, c, 0, 0, 0)
end

"""
    mma(a, b, c::FragmentC_F32)

Perform `D = A ⋅ B + C` with matching fragments from `load_a` and `load_b`.
All 64 lanes of the wavefront must execute it. For BF16 inputs the caller must
target gfx90a, gfx942 or gfx950.
"""
mma(a::FragmentA{Float16}, b::FragmentB{Float16}, c::FragmentC_F32) =
    FragmentC_F32(_f32_16x16x16_f16(a.data, b.data, c.data))
mma(a::FragmentA{Int16}, b::FragmentB{Int16}, c::FragmentC_F32) =
    FragmentC_F32(_f32_16x16x16_bf16(a.data, b.data, c.data))
mma(a::FragmentA_F32, b::FragmentB_F32, c::FragmentC_F32) =
    FragmentC_F32(_f32_16x16x4_f32(a.data[1].value, b.data[1].value, c.data))

end # module MFMA_CDNA
