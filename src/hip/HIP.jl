module HIP
export HIPError, devices, device_synchronize, default_stream
export HIPGraph, HIPGraphExec, @captured, capture, instantiate, update, is_capturing, launch

using CEnum

import Preferences
import PrettyTables

import ..AMDGPU
import ..AMDGPU.libamdhip64
import .AMDGPU: @check, check

import GPUToolbox: @gcsafe_ccall, @checked, cooperative_wait

include("libhip.jl")
include("error.jl")
include("device.jl")

hipMemLocation(type::hipMemLocationType, id::Integer) = reinterpret(hipMemLocation, (type, Cint(id)))
function hipMemPoolProps(
        type::hipMemAllocationType,
        handle_type::hipMemAllocationHandleType,
        loc::HIP.hipMemLocation,
        p::Ptr{Nothing},
        u::UInt64,
        t::NTuple{56, UInt8},
    )
    return reinterpret(hipMemPoolProps, (type, handle_type, loc, p, u, t))
end

function runtime_version()
    v_ref = Ref{Cint}()
    hipRuntimeGetVersion(v_ref)
    v = v_ref[]
    major = v ÷ 10_000_000
    minor = (v ÷ 100_000) % 100
    patch = v % 100000
    VersionNumber(major, minor, patch)
end

mutable struct HIPContext
    context::hipCtx_t
    valid::Bool
end

const CONTEXTS = AMDGPU.LockedObject(Dict{HIPDevice,HIPContext}())

function HIPContext(device::HIPDevice)
    contexts = CONTEXTS.payload

    existing = get(contexts, device, nothing)
    existing ≡ nothing || return existing

    Base.@lock CONTEXTS.lock begin
        get!(contexts, device) do
            check_system_scope_fences(device)
            ctx_ref = Ref{hipCtx_t}()
            hipCtxCreate(ctx_ref, Cuint(0), device.device)
            ctx = HIPContext(ctx_ref[], true)
            device!(device)
            return ctx
        end
    end
end

HIPContext(device_id::Integer) = HIPContext(HIPDevice(device_id))
HIPContext() = HIPContext(device())

Base.unsafe_convert(::Type{hipCtx_t}, context::HIPContext) = context.context
Base.:(==)(a::HIPContext, b::HIPContext) = a.context == b.context
Base.hash(c::HIPContext, h::UInt) = hash(c.context, h)

function Base.show(io::IO, context::HIPContext)
    print(io, "HIPContext(ptr=$(repr(UInt64(context.context))))")
end

context!(context::HIPContext) = context!(context.context)
context!(context::hipCtx_t) = hipCtxSetCurrent(context)
function context!(f::Base.Callable, context::HIPContext)
    old_context_ref = Ref{hipCtx_t}()
    hipCtxGetCurrent(old_context_ref)
    context!(context)
    try
        f()
    finally
        context!(old_context_ref[])
    end
end

include("stream.jl")
include("event.jl")
include("pool.jl")
include("module.jl")
include("graph.jl")

# callable from any thread; there is no way to poll an entire device
function worker_device_synchronize(dev::HIPDevice)
    res = unchecked_hipSetDevice(device_id(dev))
    res == hipSuccess || return res
    @gcsafe_ccall(libamdhip64.hipDeviceSynchronize()::hipError_t)
end

# wait for all work on the active device, without reporting errors from kernels
function wait_for_device(; blocking::Bool = false)
    if use_nonblocking_synchronize && !blocking && !GC.in_finalizer()
        res = cooperative_wait(worker_device_synchronize, AMDGPU.device())
        check(something(res))
    else
        hipDeviceSynchronize()
    end
    return
end

"""
Blocks until all kernels on all streams have completed.
Uses currently active device.
"""
function device_synchronize(; blocking::Bool = false)
    wait_for_device(; blocking)
    AMDGPU.synchronize() # To trigger any Julia-kernel exception.
    AMDGPU.maybe_collect(; blocking=true)
    return
end

function reclaim(bytes_to_keep::Integer = 0)
    device_synchronize()
    trim(memory_pool(device()), bytes_to_keep)
end

# with `async`, the copy is queued on the stream without waiting for it, and can be captured
# into a graph. `hipMemcpyWithStream` is refused on a stream that is capturing, whatever it
# copies, and invalidates the capture.
function memcpy(dst, src, sz, kind, stream::HIPStream; async::Bool=false)
    sz == 0 && return
    if async
        hipMemcpyAsync(dst, src, sz, kind, stream)
    else
        hipMemcpyWithStream(dst, src, sz, kind, stream)
    end
    return
end

end
