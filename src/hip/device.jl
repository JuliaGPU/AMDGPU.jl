struct HIPDevice
    device::hipDevice_t
    device_id::Cint
    gcn_arch::String
    wavefrontsize::Cint
    max_workgroup_dims::NTuple{3, Int}
    max_workgroup_size::Int
end

const DEFAULT_DEVICE = Ref{Union{Nothing, HIPDevice}}(nothing)
const ALL_DEVICES = Vector{HIPDevice}()

# HIP properties contain fixed-size character arrays, which need not be NUL-terminated.
function property_string(bytes::NTuple{N, Cchar}) where {N}
    stop = something(findfirst(iszero, bytes), N + 1)
    return String(UInt8[bytes[i] % UInt8 for i in 1:(stop - 1)])
end

function HIPDevice(device_id::Integer)
    isempty(ALL_DEVICES) || return ALL_DEVICES[device_id]

    device_ref = Ref{hipDevice_t}()
    hipDeviceGet(device_ref, device_id - 1)

    props = properties(device_id - 1)
    gcn_arch = property_string(props.gcnArchName)

    wavefrontsize = props.warpSize
    max_workgroup_dims = Int.(props.maxThreadsDim)
    max_workgroup_size = Int(props.maxThreadsPerBlock)
    HIPDevice(device_ref[], device_id, gcn_arch, wavefrontsize, max_workgroup_dims,
              max_workgroup_size)
end

"""
    device_id(d::HIPDevice)

Zero-based device ID as expected by HIP functions.
Differs from [`AMDGPU.device_id`](@ref) method by `1`.
"""
device_id(d::HIPDevice) = d.device_id - 1

"""
    wavefrontsize(d::HIPDevice)::Cint

Get size of the wavefront. AMD GPUs support either 32 or 64.
"""
wavefrontsize(d::HIPDevice)::Cint = d.wavefrontsize

"""
    max_workgroup_dims(d::HIPDevice)::NTuple{3, Int}

Get the maximum number of work-items along each dimension of a workgroup.
"""
max_workgroup_dims(d::HIPDevice)::NTuple{3, Int} = d.max_workgroup_dims

"""
    max_workgroup_size(d::HIPDevice)::Int

Get the maximum number of work-items in a workgroup.
"""
max_workgroup_size(d::HIPDevice)::Int = d.max_workgroup_size

"""
    gcn_arch(d::HIPDevice)::String

Get GCN architecture for the device.
"""
gcn_arch(d::HIPDevice)::String = d.gcn_arch

# Warn when using a GPU that needs system-scope fences while HIP doesn't use them.
function check_system_scope_fences(dev::HIPDevice)
    AMDGPU.system_scope_fences && return
    affected = AMDGPU.system_scope_fence_devices
    isempty(affected) && return
    props = properties(dev)
    (props.pciDomainID, props.pciBusID, props.pciDeviceID) in affected || return

    reason, fix = if AMDGPU.system_scope_fences_source == :environment
        "the `AMD_OPT_FLUSH` environment variable is set to $(repr(AMDGPU.amd_opt_flush))",
        "unset it or set it to 0"
    elseif AMDGPU.system_scope_fences_source == :preference
        return  # explicitly disabled
    else
        "other AMD GPUs in this system don't need them, and would be slowed down",
        "call `AMDGPU.system_scope_fences!(true)`"
    end
    @warn("""Your $(name(dev)) GPU ($(gcn_arch(dev))) can silently lose kernel results unless HIP uses system-scope fences, which are not enabled because $reason.
             To enable them, $fix and restart Julia. See the FAQ in the AMDGPU.jl documentation for details.""",
          maxlog=1, _id=(:amdgpu_system_scope_fences, device_id(dev)))
end

function stack_size()
    value = Ref{Csize_t}()
    hipDeviceGetLimit(value, hipLimitStackSize)
    value[]
end

function stack_size!(value::Integer)
    hipDeviceSetLimit(hipLimitStackSize, value)
end

function heap_size()
    value = Ref{Csize_t}()
    hipDeviceGetLimit(value, hipLimitMallocHeapSize)
    value[]
end

function heap_size!(value::Integer)
    hipDeviceSetLimit(hipLimitMallocHeapSize, value)
end

Base.unsafe_convert(::Type{hipDevice_t}, device::HIPDevice) = device.device
Base.:(==)(a::HIPDevice, b::HIPDevice) = a.device == b.device
Base.hash(dev::HIPDevice, h::UInt) = hash(dev.device, h)

"""
    name(dev::HIPDevice)::String

Get name of the device.
"""
function name(dev::HIPDevice)::String
    name_vec = zeros(Cuchar, 64)
    GC.@preserve name_vec hipDeviceGetName(pointer(name_vec), Cint(64), dev.device)
    return strip(String(name_vec), '\0')
end

"""
    properties(dev::HIPDevice)::hipDeviceProp_t

Get all properties for the device.
See HIP documentation for `hipDeviceProp_t` for the meaning of each field.
"""
properties(dev::HIPDevice) = properties(device_id(dev))

function properties(dev_id::Int)
    props_ref = Ref{hipDeviceProp_t}()
    hipGetDeviceProperties(props_ref, dev_id)
    props_ref[]
end

function attribute(dev::HIPDevice, attr)
    v = Ref{Cint}()
    hipDeviceGetAttribute(v, attr, device_id(dev))
    v[]
end

function ndevices()::Int
    count_ref = Ref{Cint}()
    hipGetDeviceCount(count_ref)
    count_ref[]
end

"""
    devices()

Get list of all devices.
"""
function devices()
    isempty(ALL_DEVICES) || return copy(ALL_DEVICES)

    devs = Vector{HIPDevice}(undef, ndevices())
    for i in 1:length(devs)
        d = HIPDevice(i)

        arch = gcn_arch(d)
        devs[i] = d
    end
    append!(ALL_DEVICES, devs)
    return devs
end

function device()
    device_id_ref = Ref{Cint}()
    hipGetDevice(device_id_ref)
    return HIPDevice(device_id_ref[] + 1)
end

device!(device::HIPDevice) = hipSetDevice(device_id(device))

device!(device_id::Integer) = hipSetDevice(device_id - 1)

function device!(f::Base.Callable, device::HIPDevice)
    old_device_id_ref = Ref{Cint}()
    hipGetDevice(old_device_id_ref)
    device!(device)
    try
        f()
    finally
        device!(old_device_id_ref[] + 1)
    end
end

function can_access_peer(dev::HIPDevice, peer::HIPDevice)
    result = Ref{Cint}(0)
    hipDeviceCanAccessPeer(result, device_id(dev), device_id(peer))
    return result[] == 1
end

# Pretty-printing.

function Base.show(io::IO, dev::HIPDevice)
    print(io, "HIPDevice(id=$(dev.device_id), name=$(name(dev)), gcn_arch=$(dev.gcn_arch))")
end

function __pretty_data(dev::HIPDevice)
    props = properties(dev)
    name = property_string(props.name)
    reshape(String[
        "$(dev.device_id)", name, dev.gcn_arch, "$(dev.wavefrontsize)",
        Base.format_bytes(props.totalGlobalMem),
        Base.format_bytes(props.sharedMemPerBlock),
    ], 1, :)
end

function Base.show(io::IO, mime::MIME{Symbol("text/plain")}, dev::HIPDevice)
    PrettyTables.pretty_table(io, __pretty_data(dev); column_labels=[
        "Id", "Name", "GCN arch", "Wavefront", "Memory", "Shared Memory"])
end

function Base.show(io::IO, mime::MIME{Symbol("text/plain")}, devs::Vector{HIPDevice})
    PrettyTables.pretty_table(io, vcat(__pretty_data.(devs)...); column_labels=[
        "Id", "Name", "GCN arch", "Wavefront", "Memory", "Shared Memory"])
end
