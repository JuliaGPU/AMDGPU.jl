# Device ID => HIPMemoryPool
const MEMORY_POOLS = AMDGPU.LockedObject(Dict{Int64, HIP.HIPMemoryPool}())
# Device ID => whether the pool was created with an export handle type (IPC-capable). Protected by `MEMORY_POOLS.lock`.
const MEMORY_POOLS_EXPORTABLE = Dict{Int64, Bool}()

# Create the memory pool of `dev`. With the default handle type preference (`"posix_fd"`, see
# `AMDGPU.memory_pool_handle_type!`), the pool is created with `hipMemHandleTypePosixFileDescriptor`: on ROCm >= 7.1,
# memory of a pool without export handle type is backed by a virtual-memory heap that cannot be exported
# (`hipIpcGetMemHandle`), which breaks GPU-aware MPI with `ROCArray`s. If the exportable pool cannot be created
# (e.g. unsupported by the platform or driver), a pool without export handle type is created instead.
function create_pool(dev::HIPDevice, max_size::UInt64)
    if AMDGPU.memory_pool_handle_type() == "posix_fd"
        try
            pool = HIP.HIPMemoryPool(dev; max_size,
                handle_type=HIP.hipMemHandleTypePosixFileDescriptor)
            return pool, true
        catch err
            err isa HIP.HIPError || rethrow()
            @warn """Could not create an exportable (IPC-capable) memory pool on $dev; using a pool without export handle type.
            Device memory from this pool cannot be shared via IPC (e.g. by GPU-aware MPI).
            Use `AMDGPU.memory_pool_handle_type!("none")` to select this pool type explicitly and silence this warning.""" exception=err maxlog=1
        end
    end
    return HIP.HIPMemoryPool(dev; max_size), false
end

function pool_create(dev::HIPDevice)
    mp = MEMORY_POOLS.payload
    did = HIP.device_id(dev)

    existing = get(mp, did, nothing)
    existing ≡ nothing || return existing

    Base.@lock MEMORY_POOLS.lock begin
        get!(mp, HIP.device_id(dev)) do
            max_size::UInt64 = AMDGPU.hard_memory_limit()
            max_size = max_size != typemax(UInt64) ? max_size : UInt64(0)

            pool, exportable = create_pool(dev, max_size)
            MEMORY_POOLS_EXPORTABLE[HIP.device_id(dev)] = exportable
            # Allow pool to use up all device memory.
            soft_limit = AMDGPU.soft_memory_limit()
            HIP.attribute!(pool, HIP.hipMemPoolAttrReleaseThreshold, soft_limit)

            HIP.memory_pool!(dev, pool)
            return pool
        end
    end
end

# a chunk of memory allocated using the HIP APIs. this memory can reside on the host or on
# the GPU. depending on that, the buffer may be `convert`ed to a Ptr or a ROCPtr.

Base.convert(T::Type{<:Union{Ptr,ROCPtr}}, buf::AbstractAMDBuffer) =
    throw(ArgumentError("Illegal conversion of a $(typeof(buf)) to a $T"))

# ccall integration
#
# taking the pointer of a buffer means returning the underlying pointer,
# and not the pointer of the buffer object itself.
Base.unsafe_convert(T::Type{<:Union{Ptr,ROCPtr}}, buf::AbstractAMDBuffer) = convert(T, buf)

struct HIPBuffer <: AbstractAMDBuffer
    device::HIPDevice # TODO not used?
    ctx::HIPContext
    ptr::ROCPtr{Cvoid}
    bytesize::Int
    own::Bool
end

function HIPBuffer(bytesize; stream::HIP.HIPStream)
    dev, ctx = stream.device, stream.ctx
    bytesize == 0 && return HIPBuffer(dev, ctx, ROC_NULL, 0, true)

    pool = pool_create(dev)

    ptr_ref = Ref{ROCPtr{Cvoid}}()
    ptr = alloc_or_retry!(isnothing; stream) do
        try
            HIP.hipMallocFromPoolAsync(ptr_ref, bytesize, pool, stream)
            ptr_ref[] == ROC_NULL && throw(HIP.HIPError(HIP.hipErrorOutOfMemory))
            return ptr_ref[]
        catch err
            # Only retry for OOM. Any other error (e.g. hipErrorLaunchFailure
            # from a prior kernel exception surfacing here) must propagate
            # immediately so the caller sees the real cause.
            err isa HIP.HIPError || rethrow(err)
            err.code in (HIP.hipErrorOutOfMemory, HIP.hipErrorMemoryAllocation) ||
                rethrow(err)
            @debug "hipMallocFromPoolAsync exception. Requested $(Base.format_bytes(bytesize))." exception=(err, catch_backtrace())
            return nothing
        end
    end
    ptr == ROC_NULL && throw(HIP.HIPError(HIP.hipErrorOutOfMemory))

    AMDGPU.account!(AMDGPU.memory_stats(dev), bytesize)
    HIPBuffer(dev, ctx, ptr, bytesize, true)
end

function HIPBuffer(ptr::ROCPtr{Cvoid}, bytesize::Int; own::Bool = false)
    s = AMDGPU.stream()
    HIPBuffer(s.device, s.ctx, ptr, bytesize, own)
end

Base.pointer(buf::HIPBuffer) = buf.ptr
Base.sizeof(b::HIPBuffer) = UInt64(b.bytesize)

Base.convert(::Type{ROCPtr{T}}, buf::HIPBuffer) where T = convert(ROCPtr{T}, pointer(buf))

function view(buf::HIPBuffer, bytesize::Int)
    bytesize > buf.bytesize && throw(BoundsError(buf, bytesize))
    HIPBuffer(buf.device, buf.ctx, buf.ptr + bytesize, buf.bytesize - bytesize, buf.own)
end

function free(buf::HIPBuffer; stream::HIP.HIPStream)
    buf.own || return

    buf.ptr == ROC_NULL && return
    HIP.hipFreeAsync(buf, stream)
    AMDGPU.account!(AMDGPU.memory_stats(buf.device), -buf.bytesize)
    return
end

function memcpy!(dst::Union{Ptr, ROCPtr}, src::Union{Ptr, ROCPtr}, bytesize::Int;
                 stream::HIP.HIPStream)
    bytesize == 0 && return
    dst_attrs = attributes(dst)
    src_attrs = attributes(src)
    kind = if is_managed(dst_attrs) || is_managed(src_attrs)
        # unified memory may reside on either side, so let the runtime figure it out
        HIP.hipMemcpyDefault
    elseif src_attrs.type == HIP.hipMemoryTypeDevice
        dst_attrs.type == HIP.hipMemoryTypeDevice ? HIP.hipMemcpyDeviceToDevice : HIP.hipMemcpyDeviceToHost
    else
        dst_attrs.type == HIP.hipMemoryTypeDevice ? HIP.hipMemcpyHostToDevice : HIP.hipMemcpyHostToHost
    end
    HIP.memcpy(dst, src, bytesize, kind, stream)
    return
end

for (D, S) in ((ROCPtr, Ptr), (Ptr, ROCPtr), (ROCPtr, ROCPtr))
    @eval begin
        """
            unsafe_copyto!(dst::$($D){T}, src::$($S){T}, N::Integer; stream=AMDGPU.stream())

        Copy `N` elements of type `T` from `src` to `dst`. The copy is queued on `stream`:
        synchronize it before using the result on the CPU.
        """
        function Base.unsafe_copyto!(dst::$D{T}, src::$S{T}, N::Integer;
                                     stream::HIP.HIPStream=AMDGPU.stream()) where T
            memcpy!(dst, src, Int(N) * AMDGPU.aligned_sizeof(T); stream)
            return dst
        end
    end
end

"""
Fill `n` elements of `dst` with `value`, whose size selects the HIP memset variant.
"""
function memset!(dst::ROCPtr, value::Union{UInt8, UInt16, UInt32}, n::Int;
                 stream::HIP.HIPStream)
    n == 0 && return
    if value isa UInt8
        HIP.hipMemsetD8Async(dst, value, n, stream)
    elseif value isa UInt16
        HIP.hipMemsetD16Async(dst, value, n, stream)
    else
        HIP.hipMemsetD32Async(dst, reinterpret(Cint, value), n, stream)
    end
    return
end

## Host memory pinning state

const __pin_lock = ReentrantLock()
const __pinned_memory = Dict{Ptr{Cvoid}, Int}()   # ptr => bytesize
const __pin_count = Dict{Ptr{Cvoid}, Int}()       # ptr => refcount

struct HostBuffer <: AbstractAMDBuffer
    device::HIPDevice
    ctx::HIPContext
    ptr::Ptr{Cvoid}
    # the address to use on the device, see `get_device_ptr`
    dev_ptr::ROCPtr{Cvoid}
    bytesize::Int
    own::Bool
end

function HostBuffer()
    s = AMDGPU.stream()
    HostBuffer(s.device, s.ctx, C_NULL, ROC_NULL, 0, true)
end

"""
Allocate host-pinned memory via `hipHostMalloc`.
Freed by `hipHostFree` through [`free`](@ref).
"""
function HostBuffer(
    bytesize::Integer, flags = 0; stream::HIP.HIPStream = AMDGPU.stream(),
)
    bytesize == 0 && return HostBuffer()

    ptr_ref = Ref{Ptr{Cvoid}}()
    HIP.hipHostMalloc(ptr_ref, bytesize, flags)
    ptr = ptr_ref[]
    dev_ptr = get_device_ptr(ptr)
    HostBuffer(stream.device, stream.ctx, ptr, dev_ptr, bytesize, true)
end

"""
Register (pin) an existing host pointer via `hipHostRegister`.
Freed by `hipHostUnregister` through [`free`](@ref).
"""
function HostBuffer(
    ptr::Ptr{Cvoid}, sz::Integer;
    stream::HIP.HIPStream = AMDGPU.stream(), own::Bool = false,
)
    register(ptr, sz)
    dev_ptr = get_device_ptr(ptr)
    HostBuffer(stream.device, stream.ctx, ptr, dev_ptr, sz, own)
end

Base.pointer(buf::HostBuffer) = buf.ptr
Base.sizeof(b::HostBuffer) = UInt64(b.bytesize)

function view(buf::HostBuffer, bytesize::Int)
    bytesize > buf.bytesize && throw(BoundsError(buf, bytesize))
    HostBuffer(
        buf.device, buf.ctx,
        buf.ptr + bytesize, buf.dev_ptr + bytesize,
        buf.bytesize - bytesize, buf.own)
end


Base.convert(::Type{Ptr{T}}, buf::HostBuffer) where T = convert(Ptr{T}, pointer(buf))
Base.convert(::Type{ROCPtr{T}}, buf::HostBuffer) where T = convert(ROCPtr{T}, buf.dev_ptr)

function free(buf::HostBuffer; kwargs...)
    buf.own || return
    buf.ptr == C_NULL && return
    if is_registered(buf.ptr)
        unregister(buf.ptr)
    else
        HIP.hipHostFree(buf.ptr)
    end
    return
end

## unified memory

"""
    UnifiedBuffer

Unified (managed) memory, allocated by `hipMallocManaged`: a single address that is valid
on both the host and the device, with the pages migrating to where they are accessed.

Like host memory it is fine-grained by default (see `is_fine_grained`), so kernels that
are launched with arrays in unified memory don't assume that their atomics can use the
hardware instructions for coarse-grained memory.

    UnifiedBuffer(bytesize; coarse_grained=false)

Allocate `bytesize` bytes of unified memory, optionally making it coarse-grained like
device memory (see [`AMDGPU.coarse_grained!`](@ref)).
"""
struct UnifiedBuffer <: AbstractAMDBuffer
    device::HIPDevice
    ctx::HIPContext
    ptr::ROCPtr{Cvoid}
    bytesize::Int
    own::Bool
    # whether the memory was made coarse-grained (`hipMemAdviseSetCoarseGrain`), which
    # `advise` keeps track of. shared with the views of the buffer. asking HIP instead
    # takes long enough to notice when launching kernels.
    coarse_grained::Base.RefValue{Bool}
end

UnifiedBuffer(device, ctx, ptr, bytesize, own) =
    UnifiedBuffer(device, ctx, ptr, bytesize, own, Ref(false))

function UnifiedBuffer()
    s = AMDGPU.stream()
    UnifiedBuffer(s.device, s.ctx, ROC_NULL, 0, true)
end

function UnifiedBuffer(
    bytesize::Integer, flags = HIP.hipMemAttachGlobal;
    stream::HIP.HIPStream = AMDGPU.stream(), coarse_grained::Bool = false,
)
    dev, ctx = stream.device, stream.ctx
    bytesize == 0 && return UnifiedBuffer(dev, ctx, ROC_NULL, 0, true, Ref(coarse_grained))

    # NOTE: unlike allocations from the memory pool of the device, these can't be part of a
    #       graph: HIP fails them while capturing, which invalidates the capture.
    ptr_ref = Ref{ROCPtr{Cvoid}}()
    ptr = alloc_or_retry!(isnothing; stream) do
        try
            HIP.hipMallocManaged(ptr_ref, bytesize, flags)
            # handled like running out of memory below: logged and retried
            ptr_ref[] == ROC_NULL && throw(HIP.HIPError(HIP.hipErrorOutOfMemory))
            return ptr_ref[]
        catch err
            # only retry when out of memory, see `HIPBuffer`
            err isa HIP.HIPError || rethrow(err)
            err.code in (HIP.hipErrorOutOfMemory, HIP.hipErrorMemoryAllocation) ||
                rethrow(err)
            @debug "hipMallocManaged exception. Requested $(Base.format_bytes(bytesize))." exception=(err, catch_backtrace())
            return nothing
        end
    end

    AMDGPU.account!(AMDGPU.host_stats(), bytesize)
    buf = UnifiedBuffer(dev, ctx, ptr, Int(bytesize), true)
    coarse_grained && advise(buf, HIP.hipMemAdviseSetCoarseGrain; device=dev)
    return buf
end

# wrap existing unified memory, which may have been made coarse-grained
function UnifiedBuffer(ptr::ROCPtr{Cvoid}, bytesize::Integer; own::Bool = false)
    s = AMDGPU.stream()
    UnifiedBuffer(s.device, s.ctx, ptr, Int(bytesize), own,
                  Ref(!is_fine_grained(ptr, bytesize)))
end

Base.pointer(buf::UnifiedBuffer) = buf.ptr
Base.sizeof(b::UnifiedBuffer) = UInt64(b.bytesize)

# the same address is valid on the host and the device
Base.convert(::Type{Ptr{T}}, buf::UnifiedBuffer) where T =
    convert(Ptr{T}, reinterpret(Ptr{Cvoid}, pointer(buf)))
Base.convert(::Type{ROCPtr{T}}, buf::UnifiedBuffer) where T = convert(ROCPtr{T}, pointer(buf))

function view(buf::UnifiedBuffer, bytesize::Int)
    bytesize > buf.bytesize && throw(BoundsError(buf, bytesize))
    UnifiedBuffer(buf.device, buf.ctx, buf.ptr + bytesize, buf.bytesize - bytesize, buf.own,
                  buf.coarse_grained)
end

function free(buf::UnifiedBuffer; kwargs...)
    buf.own || return
    buf.ptr == ROC_NULL && return
    HIP.hipFree(buf.ptr)
    AMDGPU.account!(AMDGPU.host_stats(), -buf.bytesize)
    return
end

"""
    prefetch(buf::UnifiedBuffer, bytes=sizeof(buf); device=AMDGPU.device(), stream=AMDGPU.stream())

Asynchronously migrate the first `bytes` of unified memory to `device`, or to the host if
`device` is `nothing`, so that later accesses from there don't have to fault the pages in.
"""
function prefetch(
    buf::UnifiedBuffer, bytes::Integer = sizeof(buf);
    device::Union{HIPDevice, Nothing} = AMDGPU.device(),
    stream::HIP.HIPStream = AMDGPU.stream(),
)
    bytes > sizeof(buf) && throw(BoundsError(buf, bytes))
    (bytes == 0 || buf.ptr == ROC_NULL) && return
    HIP.hipMemPrefetchAsync(buf, bytes, device_ordinal(device), stream)
    return
end

"""
    advise(buf::UnifiedBuffer, advice::HIP.hipMemoryAdvise, bytes=sizeof(buf); device=AMDGPU.device())

Advise the runtime about the usage pattern of the first `bytes` of unified memory, e.g.
`HIP.hipMemAdviseSetReadMostly` or `HIP.hipMemAdviseSetPreferredLocation`. `device` is the
device the advice applies to, or `nothing` for the host.

`HIP.hipMemAdviseSetCoarseGrain` and `HIP.hipMemAdviseUnsetCoarseGrain` change whether the
memory is fine-grained (see [`AMDGPU.coarse_grained!`](@ref)), which is kept track of.
"""
function advise(
    buf::UnifiedBuffer, advice::HIP.hipMemoryAdvise, bytes::Integer = sizeof(buf);
    device::Union{HIPDevice, Nothing} = AMDGPU.device(),
)
    bytes > sizeof(buf) && throw(BoundsError(buf, bytes))
    if bytes != 0 && buf.ptr != ROC_NULL
        HIP.hipMemAdvise(buf, bytes, advice, device_ordinal(device))
    end
    # the buffer only counts as coarse-grained when all of it is
    if advice == HIP.hipMemAdviseSetCoarseGrain
        bytes == sizeof(buf) && (buf.coarse_grained[] = true)
    elseif advice == HIP.hipMemAdviseUnsetCoarseGrain
        buf.coarse_grained[] = false
    end
    return
end

device_ordinal(dev::HIPDevice) = Cint(HIP.device_id(dev))
device_ordinal(::Nothing) = HIP.hipCpuDeviceId

is_managed(attrs::HIP.hipPointerAttribute_t) =
    attrs.isManaged != 0 || attrs.type == HIP.hipMemoryTypeManaged

"""
    is_managed(ptr) -> Bool

Whether `ptr` points to unified (managed) memory, as allocated by `hipMallocManaged`.
"""
function is_managed(ptr::Union{Ptr, ROCPtr})
    UInt(ptr) == 0 && return false
    return is_managed(pointer_attributes(ptr))
end

"""
    is_fine_grained(B::Type{<:AbstractAMDBuffer}) -> Bool

Whether memory of type `B` is fine-grained: memory that the host and a running kernel can
access coherently, on which the hardware instructions for some atomic operations have no
effect. Host and unified memory are (unified memory unless it was made coarse-grained,
which `is_fine_grained(buf)` takes into account); memory from the pool of a device is
coarse-grained.
"""
is_fine_grained(::Type{<:AbstractAMDBuffer}) = true
is_fine_grained(::Type{HIPBuffer}) = false

# unified memory can be made coarse-grained
is_fine_grained(buf::AbstractAMDBuffer) = is_fine_grained(typeof(buf))
is_fine_grained(buf::UnifiedBuffer) = !buf.coarse_grained[]

"""
    is_fine_grained(ptr::ROCPtr, bytes::Integer) -> Bool

Whether any of the `bytes` of memory at `ptr` are fine-grained, as reported by HIP.
"""
function is_fine_grained(ptr::ROCPtr, bytes::Integer)
    (ptr == ROC_NULL || bytes == 0) && return true
    mode = Ref{HIP.hipMemRangeCoherencyMode}(HIP.hipMemRangeCoherencyModeFineGrain)
    HIP.hipMemRangeGetAttribute(mode, sizeof(HIP.hipMemRangeCoherencyMode),
                                HIP.hipMemRangeAttributeCoherencyMode, ptr, bytes)
    # a range that is partly coarse-grained is reported as indeterminate
    return mode[] != HIP.hipMemRangeCoherencyModeCoarseGrain
end

# the address to access page-locked host memory at from the device
function get_device_ptr(ptr::Ptr{Cvoid})
    ptr == C_NULL && return ROC_NULL
    ptr_ref = Ref{ROCPtr{Cvoid}}()
    HIP.hipHostGetDevicePointer(ptr_ref, ptr, 0)
    ptr_ref[]
end

function attributes(ptr::Union{Ptr, ROCPtr})
    data = Ref{HIP.hipPointerAttribute_t}()
    HIP.hipPointerGetAttributes(data, ptr)
    return data[]
end


"""
    register(ptr::Ptr{Cvoid}, sz::Integer)

Page-lock host memory at `ptr` via `hipHostRegister` with refcounting.
Subsequent calls on the same pointer increment the refcount; the
actual `hipHostUnregister` only happens when the count drops to zero
via [`unregister`](@ref).
"""
function register(ptr::Ptr{Cvoid}, sz::Integer)
    ptr == C_NULL && error("Cannot register `NULL` pointer.")

    Base.@lock __pin_lock begin
        count = get(__pin_count, ptr, 0)
        if count > 0
            # the existing registration can't be extended
            sz > __pinned_memory[ptr] && error("""
                Cannot register $(Base.format_bytes(sz)) at $ptr, which is still registered with a smaller size of $(Base.format_bytes(__pinned_memory[ptr])).
                Make sure that previous wrappers of this memory have been freed, and that their release has finished (it is postponed while the stream that last used them is being captured).""")
            __pin_count[ptr] = count + 1
            return
        end

        memtype = attributes(ptr).type
        if memtype == HIP.hipMemoryTypeUnregistered
            HIP.hipHostRegister(ptr, sz, HIP.hipHostRegisterMapped)
            __pinned_memory[ptr] = Int(sz)
            __pin_count[ptr] = 1
        elseif memtype == HIP.hipMemoryTypeHost
            # Already pinned externally (e.g. hipHostMalloc); nothing to track.
        else
            error("Cannot register pointer with memory type `$memtype`.")
        end
    end
    return
end

# querying host memory that is concurrently being unregistered can crash HIP
pointer_attributes(ptr::Union{Ptr, ROCPtr}) = Base.@lock __pin_lock attributes(ptr)
memory_type(ptr::Union{Ptr, ROCPtr}) = pointer_attributes(ptr).type

"""
    unregister(ptr::Ptr{Cvoid})

Decrement the refcount for `ptr`. When it reaches zero the underlying
`hipHostUnregister` call is issued and tracking state is cleaned up.
"""
function unregister(ptr::Ptr{Cvoid})
    ptr == C_NULL && error("Cannot unregister `NULL` pointer.")

    Base.@lock __pin_lock begin
        count = get(__pin_count, ptr, 0)
        count == 0 && error("Cannot unregister untracked pointer $ptr.")

        if count == 1
            # unregister while holding the lock, or a concurrent `register` could see the
            # memory as registered externally, and not track it
            delete!(__pinned_memory, ptr)
            delete!(__pin_count, ptr)
            HIP.relaxed_capture_mode(() -> HIP.hipHostUnregister(ptr))
        else
            __pin_count[ptr] = count - 1
        end
    end
    return
end

"""
    is_registered(ptr::Ptr) -> Bool

Return `true` if `ptr` is tracked as registered (pinned) memory that
should be freed via `hipHostUnregister` rather than `hipHostFree`.
"""
function is_registered(ptr::Ptr)
    Base.@lock __pin_lock begin
        haskey(__pin_count, Ptr{Cvoid}(ptr))
    end
end

pin(ptr, sz) = register(Ptr{Cvoid}(ptr), sz)
unpin(ptr) = unregister(Ptr{Cvoid}(ptr))

function is_pinned(ptr::Union{Ptr, ROCPtr})
    UInt(ptr) == 0 && return false
    data = attributes(ptr)
    return data.type == HIP.hipMemoryTypeHost
end

"""
Asynchronous 3D array copy.

# Arguments:

- `width::Integer`: Width of 3D memory copy.
- `height::Integer = 1`: Height of 3D memory copy.
- `depth::Integer = 1`: Depth of 3D memory copy.
- `dstPos::ROCDim3 = (1, 1, 1)`:
    Starting position of the destination data for the copy.
- `srcPos::ROCDim3 = (1, 1, 1)`:
    Starting position of the source data for the copy.
- `dstPitch::Integer = 0`: Pitch in bytes of the destination data for the copy.
- `srcPitch::Integer = 0`: Pitch in bytes of the source data for the copy.
- `async::Bool = false`: If `false`, then synchronize `stream` immediately.
- `stream::HIP.HIPStream = AMDGPU.stream()`: Stream on which to perform the copy.
"""
function unsafe_copy3d!(
    dst::Union{Ptr{T}, ROCPtr{T}}, dstTyp::Type{D},
    src::Union{Ptr{T}, ROCPtr{T}}, srcTyp::Type{S},
    width::Integer, height::Integer = 1, depth::Integer = 1;
    dstPos::ROCDim = (1, 1, 1), srcPos::ROCDim = (1, 1, 1),
    dstPitch::Integer = 0, dstWidth::Integer = 0, dstHeight::Integer = 0,
    srcPitch::Integer = 0, srcWidth::Integer = 0, srcHeight::Integer = 0,
    async::Bool = false, stream::HIP.HIPStream = AMDGPU.stream(),
) where {T, D, S}
    (width == 0 || height == 0 || depth == 0) && return dst

    srcPos, dstPos = ROCDim3(srcPos), ROCDim3(dstPos)
    srcPos = HIP.hipPos((srcPos[1] - 1) * Base.aligned_sizeof(T), srcPos[2] - 1, srcPos[3] - 1)
    dstPos = HIP.hipPos((dstPos[1] - 1) * Base.aligned_sizeof(T), dstPos[2] - 1, dstPos[3] - 1)

    extent = HIP.hipExtent(width * Base.aligned_sizeof(T), height, depth)
    kind = if D <: UnifiedBuffer || S <: UnifiedBuffer
        HIP.hipMemcpyDefault
    elseif D <: HIPBuffer && S <: HIPBuffer
        HIP.hipMemcpyDeviceToDevice
    elseif D <: HIPBuffer && S <: HostBuffer
        HIP.hipMemcpyHostToDevice
    elseif D <: HostBuffer && S <: HIPBuffer
        HIP.hipMemcpyDeviceToHost
    elseif D <: HostBuffer && S <: HostBuffer
        HIP.hipMemcpyHostToHost
    end

    srcPtr = HIP.hipPitchedPtr(Ptr{Cvoid}(UInt(src)), srcPitch, srcWidth, srcHeight)
    dstPtr = HIP.hipPitchedPtr(Ptr{Cvoid}(UInt(dst)), dstPitch, dstWidth, dstHeight)
    params = Ref(HIP.hipMemcpy3DParms(
        C_NULL, srcPos, srcPtr,
        C_NULL, dstPos, dstPtr, extent, kind))

    HIP.hipMemcpy3DAsync(params, stream)
    async || AMDGPU.synchronize(stream)
    return dst
end
