# MFMA (Matrix Fused Multiply-Add) intrinsics for CDNA (gfx908, gfx90a, gfx942, gfx950)
# https://github.com/llvm/llvm-project/blob/main/llvm/test/CodeGen/AMDGPU/llvm.amdgcn.mfma.ll
# Register layouts: AMD Matrix Instruction Calculator.

export MFMA_CDNA

"""
MFMA module for AMD CDNA GPUs (gfx908, gfx90a, gfx942, gfx950), which execute in wave64.
A wavefront computes `D = A ⋅ B + C`. Without a [`Shape`](@ref), the accumulator is 16×16
and the reduction dimension is `K(T)`. [`INSTRUCTIONS`](@ref) lists every instruction, with
its input type, shape and targets. `Float16`, `BFloat16` and `Float32` inputs accumulate in
`Float32`, `Int8` in `Int32` and `Float64` in `Float64`. `C` and `D` are stored in memory
in the accumulator type, or in `Float16` or `BFloat16` for a `Float32` accumulator.

All 64 lanes of the wavefront must execute every load, store and `mma`. Each load and store
must get the same tile base pointer, leading dimension and layout on every lane, and memory
that is valid for the whole tile; `mma` only takes the lane's own fragments.

With zero-based lanes and coordinates, a lane holds `L = M * K ÷ 64` elements of each input:
lane `l` holds row `l % M` of `A` and column `l % N` of `B` at `k = L * (l ÷ M) .+ (0:L-1)`.
It holds column `l % N` of `C` and `D`. With 32-bit elements these are the rows
`4 * (l ÷ 16) .+ (0:3)` of a 16×16 accumulator, and `4 * (l ÷ 32) .+ (0:3)` plus 0, 8, 16 and
24 of a 32×32 one. With `Float64` they are the rows `(l ÷ 16) .+ (0:4:12)`. This follows AMD's
[Matrix Instruction Calculator](https://github.com/ROCm/amd_matrix_instruction_calculator/blob/94b1f16bf3a2c7089f0f3ec0b3eb303396a18776/matrix_calculator.py#L5401-L5530).
The calculator has no table for the instructions that gfx950 adds; they follow the same
formulas, which the device tests confirm.
"""
module MFMA_CDNA

export Fragment, Shape, M, N, K
export ColMajor, RowMajor
export load_a, load_b, load_c, store_d, mma, fill_c

import Core: LLVMPtr, VecElement
import ..Device: @device_function
import ..activelane
import ...BFloat16s: BFloat16

const M, N = 16, 16
const Input = Union{Float16, BFloat16, Float32, Float64, Int8}
const TARGETS = ("gfx908", "gfx90a", "gfx942", "gfx950")
# Julia compiles a kernel with its own LLVM, which knows the instructions that gfx950 adds from
# version 20, the one of Julia 1.13. On older versions they have no target.
const GFX950 = Base.libllvm_version >= v"20" ? TARGETS[4:4] : ()

"""
    INSTRUCTIONS

Every wrapped instruction, in rows of input type, LLVM intrinsic suffix, targets and
shapes `(M, N, K)`.
"""
const INSTRUCTIONS = (
    (Float16,  "f16",     TARGETS,      ((16, 16, 16),)),
    (Float16,  "f16",     TARGETS[2:4], ((32, 32, 8),)),
    (Float16,  ".f16",    GFX950,       ((16, 16, 32), (32, 32, 16))),
    (BFloat16, "bf16.1k", TARGETS[2:4], ((16, 16, 16), (32, 32, 8))),
    (BFloat16, ".bf16",   GFX950,       ((16, 16, 32), (32, 32, 16))),
    (Float32,  "f32",     TARGETS,      ((16, 16, 4),)),
    (Float32,  "f32",     TARGETS[2:4], ((32, 32, 2),)),
    (Float32,  ".xf32",   TARGETS[3:3], ((16, 16, 8), (32, 32, 4))),
    (Float64,  "f64",     TARGETS[2:4], ((16, 16, 4),)),
    (Int8,     "i8",      TARGETS[2:2], ((16, 16, 16), (32, 32, 8))),
    (Int8,     ".i8",     TARGETS[3:4], ((16, 16, 32), (32, 32, 16))),
    (Int8,     ".i8",     GFX950,       ((16, 16, 64), (32, 32, 32))),
)

"""
    Shape{M, N, K}

Selects the instruction that multiplies `M×K` by `K×N`, one of the [`INSTRUCTIONS`](@ref).
"""
struct Shape{M, N, K} end

"""
    K(T)

Reduction dimension of the 16×16 instruction that the loads select for input type `T`
when they get no [`Shape`](@ref). `Int8` has none on every target, so it needs a shape.
"""
K(::Type{Float16}) = 16
K(::Type{BFloat16}) = 16
K(::Type{Float32}) = 4
K(::Type{Float64}) = 4

_shape(::Type{T}) where T = Shape{M, N, K(T)}

# LLVM takes BF16 operands as integers, as in WMMA_RDNA3.
_register_type(::Type{T}) where T = T
_register_type(::Type{BFloat16}) = Int16

# of an input type, and of the memory type of `C` and `D`
_accumulator(::Type{T}) where T = T
_accumulator(::Type{<:Union{Float16, BFloat16}}) = Float32
_accumulator(::Type{Int8}) = Int32

# An accumulator register holds 4 consecutive rows of 32-bit elements, or 1 row of FP64.
_rows(::Type{T}) where T = sizeof(T) == 8 ? 1 : 4

"""
    Fragment{M, N, T, L}

A fragment of a matrix for MFMA operations.
- `M`, `N`: logical matrix dimensions this fragment represents a piece of
- `T`: register element type (`Int16` for the bits of a `BFloat16`)
- `L`: number of elements stored per thread, `M * N ÷ 64`

For the 16×16 instructions that [`K`](@ref) selects, each thread holds:
- A fragment (16xK) and B fragment (Kx16): 4 FP16 or BF16 values, or 1 FP32 or FP64 value
- C/D fragment (16x16): 4 FP32 or FP64 values (4 or 8 VGPRs or AGPRs)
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
    fill_c(::Type{T}, x::T, shape = Shape{16, 16, K(T)})

Create and return fragment for `C` filled with given value `x`.
"""
fill_c(::Type{T}, x::T, ::Type{Shape{M, N, K}} = _shape(T)) where {T, M, N, K} =
    Fragment{M, N, T, M * N ÷ 64}(ntuple(_ -> VecElement(x), Val(M * N ÷ 64)))

# The 0-based (row, column) of element `e` (1-based) held by `lane` (0-based). A lane holds
# `L` elements of each input. The accumulator is held in groups of `rows` consecutive rows.
@inline a_index(lane, e, M, L) = (lane % M, lane ÷ M * L + e - 1)
@inline b_index(lane, e, N, L) = reverse(a_index(lane, e, N, L))
@inline function accumulator_index(lane, e, N, rows)
    group, row = divrem(e - 1, rows)
    return (group * (64 ÷ N) + lane ÷ N) * rows + row, lane % N
end

# in bytes, widened first: a large stride overflows Int32
@inline _offset(::Type{ColMajor}, row, col, stride, ::Type{T}) where T =
    (Int(col) * Int(stride) + Int(row)) * sizeof(T)
@inline _offset(::Type{RowMajor}, row, col, stride, ::Type{T}) where T =
    (Int(row) * Int(stride) + Int(col)) * sizeof(T)

# `activelane` counts the active lanes below this one, which is the lane id only when all
# 64 lanes are active: every load, store and `mma` must run on the full wavefront.
@inline _lane() = unsafe_trunc(Int32, activelane())

_register(::Type{R}, x) where R = R(x)
_register(::Type{Int16}, x::BFloat16) = reinterpret(Int16, x)

# The fragment whose element `e` lies at `index(lane, e, dims...)` of the tile at `ptr`.
# The `_load_*` and `_store_d` methods take the lane explicitly so the host can test them.
@inline function _load(index::I, ::Type{Fragment{M, N, R, L}}, ptr::LLVMPtr{T}, stride, layout,
                       lane, dims...) where {I, M, N, R, L, T}
    return Fragment{M, N, R, L}(ntuple(Val(L)) do e
        row, col = index(lane, e, dims...)
        VecElement(_register(R, unsafe_load(ptr + _offset(layout, row, col, stride, T))))
    end)
end

"""
    load_a(ptr::LLVMPtr{T}, stride::Int32, layout, shape = Shape{16, 16, K(T)}) where T

Load matrix `A` (M×K) from memory and return the resulting fragment.
`T` and `shape` select one of the [`INSTRUCTIONS`](@ref), which the target must have.
`stride` is the leading dimension in number of elements.

- `ColMajor`: column-major storage, `ptr[col * stride + row]`
- `RowMajor`: row-major storage, `ptr[row * stride + col]`
"""
load_a(ptr::LLVMPtr{T}, stride::Int32, layout::Type, shape::Type{<:Shape} = _shape(T)) where {T <: Input} =
    _load_a(ptr, stride, layout, _lane(), shape)
_load_a(ptr::LLVMPtr{T}, stride, layout, lane, ::Type{Shape{M, N, K}}) where {T, M, N, K} =
    _load(a_index, Fragment{M, K, _register_type(T), M * K ÷ 64}, ptr, stride, layout, lane,
          M, M * K ÷ 64)

"""
    load_b(ptr::LLVMPtr{T}, stride::Int32, layout, shape = Shape{16, 16, K(T)}) where T

Load matrix `B` (K×N) from memory and return the resulting fragment.
`T` and `shape` select one of the [`INSTRUCTIONS`](@ref), which the target must have.
`stride` is the leading dimension in number of elements.

- `ColMajor`: column-major storage, `ptr[col * stride + row]`
- `RowMajor`: row-major storage, `ptr[row * stride + col]`
"""
load_b(ptr::LLVMPtr{T}, stride::Int32, layout::Type, shape::Type{<:Shape} = _shape(T)) where {T <: Input} =
    _load_b(ptr, stride, layout, _lane(), shape)
_load_b(ptr::LLVMPtr{T}, stride, layout, lane, ::Type{Shape{M, N, K}}) where {T, M, N, K} =
    _load(b_index, Fragment{K, N, _register_type(T), N * K ÷ 64}, ptr, stride, layout, lane,
          N, N * K ÷ 64)

"""
    load_c(ptr::LLVMPtr{T}, stride::Int32, layout, shape = Shape{16, 16, K(T)}) where T

Load matrix `C` (M×N) from memory and return its fragment.
`stride` is the leading dimension in number of elements.
`T` may be `Float32`, `Float64`, `Int32`, `Float16` or `BFloat16`; `Float16` and `BFloat16`
values are widened to `Float32` on load.

- `ColMajor`: column-major storage, `ptr[col * stride + row]`
- `RowMajor`: row-major storage, `ptr[row * stride + col]`
"""
load_c(ptr::LLVMPtr{T}, stride::Int32, layout::Type, shape::Type{<:Shape} = _shape(T)) where {T <: Union{Float32, Float16, BFloat16, Float64, Int32}} =
    _load_c(ptr, stride, layout, _lane(), shape)
_load_c(ptr::LLVMPtr{T}, stride, layout, lane, ::Type{Shape{M, N, K}}) where {T, M, N, K} =
    _load(accumulator_index, Fragment{M, N, _accumulator(T), M * N ÷ 64}, ptr, stride, layout,
          lane, N, _rows(_accumulator(T)))

"""
    store_d(ptr::LLVMPtr{T}, frag::Fragment, stride::Int32, layout) where T

Store the result matrix `D` to the memory location given by `ptr`.
`T` is the accumulator type; a `Float32` fragment can also be narrowed to `Float16` or
`BFloat16`.
`stride` is the leading dimension in number of elements.
"""
store_d(ptr::LLVMPtr{T}, frag::Fragment, stride::Int32, layout::Type) where {T <: Union{Float32, Float16, BFloat16, Float64, Int32}} =
    _store_d(ptr, frag, stride, layout, _lane())
function _store_d(ptr::LLVMPtr{T}, frag::Fragment{M, N, R, L}, stride, layout, lane) where {T, M, N, R, L}
    for e in 1:L
        row, col = accumulator_index(lane, e, N, _rows(R))
        unsafe_store!(ptr + _offset(layout, row, col, stride, T), T(frag.data[e].value))
    end
    return
end

# LLVM takes the single element of a lane as a scalar, 8-bit elements packed into integers
# from the low byte up, and the eight BF16 of the gfx950 instructions as bfloat.
@inline _llvm(x::NTuple) = x
@inline _llvm(x::NTuple{1}) = x[1].value
@inline _llvm(x::NTuple{8, VecElement{Int16}}) =
    ntuple(i -> VecElement(reinterpret(BFloat16, x[i].value)), Val(8))
@inline _pack(::Type{T}, x, at) where T =
    reduce(|, ntuple(i -> (x[at + i].value % UInt8 % T) << 8(i - 1), Val(sizeof(T))))
@inline _llvm(x::NTuple{4, VecElement{Int8}}) = _pack(Int32, x, 0)
@inline _llvm(x::NTuple{8, VecElement{Int8}}) = _pack(Int64, x, 0)
@inline _llvm(x::NTuple{16, VecElement{Int8}}) =
    ntuple(i -> VecElement(_pack(Int32, x, 4(i - 1))), Val(4))

"""
    mma(a, b, c)

Perform `D = A ⋅ B + C` with matching fragments from `load_a`, `load_b` and `load_c`.
All 64 lanes of the wavefront must execute it, on a target that has the instruction.
"""
function mma end

# The three trailing immediates (cbsz, abid, blgp) control broadcasting between blocks
# and lanes. Zero is the plain product that the layouts above describe.
for (T, suffix, _, shapes) in INSTRUCTIONS, (m, n, k) in shapes
    R, RC = _register_type(T), _accumulator(T)
    l, lc = m * k ÷ 64, m * n ÷ 64
    a = typeof(_llvm(ntuple(_ -> VecElement(zero(R)), l)))
    c = NTuple{lc, VecElement{RC}}
    name = "mfma.$(lowercase(first(string(RC))))$(8sizeof(RC)).$(m)x$(n)x$(k)$suffix"
    fname = Symbol('_', replace(name, '.' => '_'))
    @eval begin
        @device_function $fname(a::$a, b::$a, c::$c) = ccall(
            $("llvm.amdgcn.$name"), llvmcall, $c,
            ($a, $a, $c, Int32, Int32, Int32), a, b, c, 0, 0, 0)
        mma(a::Fragment{$m, $k, $R, $l}, b::Fragment{$k, $n, $R, $l}, c::Fragment{$m, $n, $RC, $lc}) =
            Fragment{$m, $n, $RC, $lc}($fname(_llvm(a.data), _llvm(b.data), c.data))
    end
end

end # module MFMA_CDNA
