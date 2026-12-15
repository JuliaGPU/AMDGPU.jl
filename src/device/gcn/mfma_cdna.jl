# MFMA (Matrix Fused Multiply-Add) intrinsics for CDNA (gfx908, gfx90a, gfx942, gfx950)
# https://github.com/llvm/llvm-project/blob/main/llvm/test/CodeGen/AMDGPU/llvm.amdgcn.mfma.ll
# Register layouts: AMD Matrix Instruction Calculator, `v_mfma_f32_16x16x16f16`.

export MFMA_CDNA

"""
MFMA module for AMD CDNA GPUs (gfx908, gfx90a, gfx942, gfx950), which execute in wave64.
It computes `D = A ⋅ B + C` on a 16×16×16 tile with FP16 `A` and `B` and an FP32
accumulator; `C` and `D` can be stored in memory as `Float32` or `Float16`.

All 64 lanes of the wavefront must execute every load, store and `mma`. Each load and store
must get the same tile base pointer, leading dimension and layout on every lane, and memory
that is valid for the whole tile; `mma` only takes the lane's own fragments.

Every lane holds 4 elements of `A`, 4 of `B` and 4 of the accumulator, without
duplication. With zero-based lanes and coordinates, lane `l` holds row `l % 16` of `A` and
column `l % 16` of `B` at `k = 4 * (l ÷ 16) .+ (0:3)`, and column `l % 16` of `C` and `D`
at rows `4 * (l ÷ 16) .+ (0:3)`, following AMD's [Matrix Instruction
Calculator](https://github.com/ROCm/amd_matrix_instruction_calculator/blob/94b1f16bf3a2c7089f0f3ec0b3eb303396a18776/matrix_calculator.py#L5401-L5530).

Tile dimensions: M = N = K = 16.
"""
module MFMA_CDNA

export Fragment, M, N, K
export ColMajor, RowMajor
export load_a, load_b, load_c, store_d, mma, fill_c

import Core: LLVMPtr, VecElement
import ..Device: @device_function
import ..activelane

const M, N, K = 16, 16, 16

const LLVMVec4F16 = NTuple{4, VecElement{Float16}}
const LLVMVec4F32 = NTuple{4, VecElement{Float32}}

"""
    Fragment{M, N, T, L}

A fragment of a matrix for MFMA operations.
- `M`, `N`: logical matrix dimensions this fragment represents a piece of
- `T`: element type
- `L`: number of elements stored per thread

For wave64 on CDNA, every fragment holds 4 elements per thread:
- A fragment (16xK) and B fragment (Kx16): 4 FP16 values (2 VGPRs)
- C/D fragment (16x16): 4 FP32 values (4 VGPRs or AGPRs)
"""
struct Fragment{M, N, T, L}
    data::NTuple{L, VecElement{T}}
end

const FragmentA{T} = Fragment{M, K, T, 4}
const FragmentB{T} = Fragment{K, N, T, 4}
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
@inline a_index(lane, e) = (lane & Int32(15), (lane >> 4) * Int32(4) + Int32(e - 1))
@inline b_index(lane, e) = reverse(a_index(lane, e))
# for this instruction, B and C/D share the logical coordinates
@inline accumulator_index(lane, e) = b_index(lane, e)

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
    load_a(ptr::LLVMPtr{Float16}, stride::Int32, layout)

Load matrix `A` (M×K) from memory and return the resulting fragment.
`stride` is the leading dimension in number of elements.

- `ColMajor`: column-major storage, `ptr[col * stride + row]`
- `RowMajor`: row-major storage, `ptr[row * stride + col]`
"""
load_a(ptr::LLVMPtr{Float16}, stride::Int32, layout::Type{L}) where L =
    _load_a(ptr, stride, layout, _lane())
function _load_a(ptr, stride, layout, lane)
    data = ntuple(Val(4)) do e
        row, col = a_index(lane, e)
        VecElement(unsafe_load(ptr + _offset(layout, row, col, stride, Float16)))
    end
    return FragmentA{Float16}(data)
end

"""
    load_b(ptr::LLVMPtr{Float16}, stride::Int32, layout)

Load matrix `B` (K×N) from memory and return the resulting fragment.
`stride` is the leading dimension in number of elements.

- `ColMajor`: column-major storage, `ptr[col * stride + row]`
- `RowMajor`: row-major storage, `ptr[row * stride + col]`
"""
load_b(ptr::LLVMPtr{Float16}, stride::Int32, layout::Type{L}) where L =
    _load_b(ptr, stride, layout, _lane())
function _load_b(ptr, stride, layout, lane)
    data = ntuple(Val(4)) do e
        row, col = b_index(lane, e)
        VecElement(unsafe_load(ptr + _offset(layout, row, col, stride, Float16)))
    end
    return FragmentB{Float16}(data)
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
@device_function _f32_16x16x16_f16(a::LLVMVec4F16, b::LLVMVec4F16, c::LLVMVec4F32) = ccall(
    "llvm.amdgcn.mfma.f32.16x16x16f16", llvmcall, LLVMVec4F32,
    (LLVMVec4F16, LLVMVec4F16, LLVMVec4F32, Int32, Int32, Int32), a, b, c, 0, 0, 0)

"""
    mma(a::FragmentA{Float16}, b::FragmentB{Float16}, c::FragmentC_F32)

Perform matrix multiply-accumulate operation `D = A ⋅ B + C` with loaded fragments.
All 64 lanes of the wavefront must execute it.
"""
mma(a::FragmentA{Float16}, b::FragmentB{Float16}, c::FragmentC_F32) =
    FragmentC_F32(_f32_16x16x16_f16(a.data, b.data, c.data))

end # module MFMA_CDNA
