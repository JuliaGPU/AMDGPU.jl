# GPU pointer types

export ROCPtr, ROC_NULL, PtrOrROCPtr


#
# device pointer
#

"""
    ROCPtr{T}

A memory address that refers to data of type `T` that is accessible from the GPU. A `ROCPtr`
is ABI compatible with regular `Ptr` objects, e.g. it can be used to `ccall` a function that
expects a `Ptr` to GPU memory, but it prevents erroneous conversions between the two.
"""
ROCPtr

if sizeof(Ptr{Cvoid}) == 8
    primitive type ROCPtr{T} 64 end
else
    primitive type ROCPtr{T} 32 end
end

# constructor
ROCPtr{T}(x::Union{Int,UInt,ROCPtr}) where {T} = Base.bitcast(ROCPtr{T}, x)

"""
    ROC_NULL

The null [`ROCPtr`](@ref), the counterpart of `C_NULL` for arguments that take a pointer to
GPU memory.
"""
const ROC_NULL = ROCPtr{Cvoid}(0)


## getters

Base.eltype(::Type{<:ROCPtr{T}}) where {T} = T


## conversions

# to and from integers
## pointer to integer
Base.convert(::Type{T}, x::ROCPtr) where {T<:Integer} = T(UInt(x))
## integer to pointer
Base.convert(::Type{ROCPtr{T}}, x::Union{Int,UInt}) where {T} = ROCPtr{T}(x)
Base.Int(x::ROCPtr)  = Base.bitcast(Int, x)
Base.UInt(x::ROCPtr) = Base.bitcast(UInt, x)

# between regular and GPU pointers
Base.convert(::Type{<:Ptr}, p::ROCPtr) =
    throw(ArgumentError("cannot convert a GPU pointer to a CPU pointer"))

# between GPU pointers
Base.convert(::Type{ROCPtr{T}}, p::ROCPtr) where {T} = Base.bitcast(ROCPtr{T}, p)

# defer conversions to unsafe_convert
Base.cconvert(::Type{<:ROCPtr}, x) = x

# fallback for unsafe_convert
Base.unsafe_convert(::Type{P}, x::ROCPtr) where {P<:ROCPtr} = convert(P, x)

# from arrays
Base.unsafe_convert(::Type{ROCPtr{S}}, a::AbstractArray{T}) where {S,T} =
    convert(ROCPtr{S}, Base.unsafe_convert(ROCPtr{T}, a))
Base.unsafe_convert(::Type{ROCPtr{T}}, a::AbstractArray{T}) where {T} =
    error("conversion to pointer not defined for $(typeof(a))")

Base.show(io::IO, p::ROCPtr) =
    print(io, typeof(p), " @0x", string(UInt(p); base=16, pad=2 * sizeof(UInt)))


## limited pointer arithmetic & comparison

Base.isequal(x::ROCPtr, y::ROCPtr) = (x === y)
Base.isless(x::ROCPtr{T}, y::ROCPtr{T}) where {T} = x < y

Base.:(==)(x::ROCPtr, y::ROCPtr) = UInt(x) == UInt(y)
Base.:(<)(x::ROCPtr,  y::ROCPtr) = UInt(x) < UInt(y)
Base.:(-)(x::ROCPtr,  y::ROCPtr) = UInt(x) - UInt(y)

if VERSION >= v"1.12.0-DEV.225"
Base.:(+)(x::ROCPtr{T}, y::Integer) where T =
    reinterpret(ROCPtr{T}, Base.add_ptr(reinterpret(Ptr{T}, x), (y % UInt) % UInt))
Base.:(-)(x::ROCPtr{T}, y::Integer) where T =
    reinterpret(ROCPtr{T}, Base.sub_ptr(reinterpret(Ptr{T}, x), (y % UInt) % UInt))
else
Base.:(+)(x::ROCPtr, y::Integer) = oftype(x, Base.add_ptr(UInt(x), (y % UInt) % UInt))
Base.:(-)(x::ROCPtr, y::Integer) = oftype(x, Base.sub_ptr(UInt(x), (y % UInt) % UInt))
end
Base.:(+)(x::Integer, y::ROCPtr) = y + x



#
# host or device pointer
#

"""
    PtrOrROCPtr{T}

A special pointer type, ABI-compatible with both `Ptr` and `ROCPtr`, for use in `ccall`
expressions to convert values to either a GPU or a CPU type (in that order). This is
required for ROCm APIs which accept pointers that either point to host or device memory.
"""
PtrOrROCPtr

if sizeof(Ptr{Cvoid}) == 8
    primitive type PtrOrROCPtr{T} 64 end
else
    primitive type PtrOrROCPtr{T} 32 end
end

function Base.cconvert(::Type{PtrOrROCPtr{T}}, val) where {T}
    # `cconvert` is always implemented for both `Ptr` and `ROCPtr`, so pick the first result
    # that has done an actual conversion

    gpu_val = Base.cconvert(ROCPtr{T}, val)
    if gpu_val !== val
        return gpu_val
    end

    cpu_val = Base.cconvert(Ptr{T}, val)
    if cpu_val !== val
        return cpu_val
    end

    return val
end

function Base.unsafe_convert(::Type{PtrOrROCPtr{T}}, val) where {T}
    # values that convert to both (arrays and references in unified or host memory) are
    # passed as GPU pointers: that marks the memory as in use by the GPU, while taking the
    # CPU address would wait for the GPU instead
    ptr = if Core.Compiler.return_type(Base.unsafe_convert,
                                       Tuple{Type{ROCPtr{T}}, typeof(val)}) !== Union{}
        Base.unsafe_convert(ROCPtr{T}, val)
    elseif Core.Compiler.return_type(Base.unsafe_convert,
                                     Tuple{Type{Ptr{T}}, typeof(val)}) !== Union{}
        Base.unsafe_convert(Ptr{T}, val)
    else
        throw(ArgumentError("cannot convert to either a CPU or GPU pointer"))
    end

    return Base.bitcast(PtrOrROCPtr{T}, ptr)
end

# avoid ambiguities when passing PtrOrROCPtr instances
# NOTE: this happens with `@gcsafe_ccall` due to the double `ccall`
Base.unsafe_convert(::Type{PtrOrROCPtr{T}}, x::PtrOrROCPtr{T}) where {T} = x
