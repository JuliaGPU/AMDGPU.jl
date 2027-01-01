const ROCm_Runtime_uuid = Base.UUID("3129f4d2-de71-4ff3-9833-76037e3ea355")
const rocm_toolkits = VersionNumber[v"10.1.0", v"10.2.0"]
# Platform augmentation for ROCm_Runtime.
#
# Artifacts are selected based on two platform tags:
#  - "rocm_arch": the GPU architecture family of the bundle (e.g. "gfx110x_all"),
#    matched against the devices detected on the host;
#  - "rocm": the major.minor version of the ROCm distribution the libraries were
#    taken from, selectable through the "version" preference.

using Base.BinaryPlatforms
using Base: thismajor, thisminor
using Libdl

const preferences = Base.get_preferences(ROCm_Runtime_uuid)
foreach(pref -> Base.record_compiletime_preference(ROCm_Runtime_uuid, pref),
        ("version", "local", "arch"))

function load_preference(name, expected, parse)
    haskey(preferences, name) || return missing
    parsed = parse(preferences[name])
    parsed === nothing || return parsed
    @error "ROCm $name preference is not valid; expected $expected, but got '$(preferences[name])'"
    return missing
end
const local_preference = load_preference("local", "a boolean",
    v -> v isa Bool ? v : v isa String ? tryparse(Bool, v) : nothing)
const version_preference = load_preference("version", "a version number",
    v -> v isa String ? tryparse(VersionNumber, v) : nothing)
const arch_preference = load_preference("arch", "a string (e.g. 'gfx1100')",
    v -> v isa String ? v : nothing)


## device detection

rocm_arch_string(major::Integer, minor::Integer, stepping::Integer) =
    "gfx$(major)$(minor)$(string(stepping, base = 16))"
rocm_arch_string(target::Integer) =
    rocm_arch_string(div(target, 10000), div(target, 100) % 100, target % 100)

# Apply `HSA_OVERRIDE_GFX_VERSION=major.minor.stepping` (or the per-node
# `HSA_OVERRIDE_GFX_VERSION_<node>`, which takes precedence) like libhsakmt does.
# Overrides it would reject (malformed, or changing the major version) are ignored.
#
# XXX: the runtime numbers nodes after dropping inaccessible ones (e.g. device cgroups),
#      so the per-node variable can refer to another node in that case.
function rocm_arch_override(node::AbstractString, target::Integer, env = ENV)
    for name in ("HSA_OVERRIDE_GFX_VERSION_$node", "HSA_OVERRIDE_GFX_VERSION")
        value = get(env, name, "")
        isempty(value) && continue

        m = match(r"^\s*(\d+)\.(\d+)\.(\d+)\z", value)
        version = m === nothing ? nothing :
            ntuple(i -> tryparse(Int, m[i]::SubString{String}), Val(3))
        if version === nothing || any(isnothing, version) ||
                version[1] > 63 || version[2] > 255 || version[3] > 255
            @warn "Ignoring invalid $name '$value'; expected 'major.minor.stepping'" maxlog=1
            return nothing
        end
        major, minor, stepping = version
        if major != div(target, 10000)
            @warn "Ignoring $name '$value': the device is $(rocm_arch_string(target)), and the ROCm runtime does not allow overriding the major version" maxlog=1
            return nothing
        end
        return rocm_arch_string(major, minor, stepping)
    end
    return nothing
end

# marketing-name substrings => gfx architecture family, for adapters whose PCI device ID
# is not in `device_id_archs` below
const device_name_archs = [
    # CDNA2: Instinct MI210 / MI250 / MI250X
    ["mi210", "mi250"] => "gfx90a",
    # CDNA: Instinct MI100
    ["mi100"] => "gfx908",
    # STX Halo iGPUs: Radeon 8050S / 8060S Graphics
    ["8050s", "8060s"] => "gfx1151",
    # STX Point iGPUs: Radeon 880M / 890M Graphics
    ["880m", "890m"] => "gfx1150",
    # Krackan Point iGPUs: Radeon 860M (gfx1152), 820M (gfx1153). The 840M is either, so
    # its name decides nothing.
    ["860m"] => "gfx1152",
    ["820m"] => "gfx1153",
    # RDNA4: Radeon AI PRO R9700, RX 9070 XT/GRE, RX 9070, RX 9060 XT
    ["r9700", "9060", "9070"] => "gfx120X",
    # RDNA3: Radeon PRO V710/W7900/W7800/W7700, RX 7900 XTX/XT/GRE, RX 7800 XT, RX 7700 XT
    ["7700", "7800", "7900", "v710"] => "gfx110X",
    # RDNA2: RX 6800 XT/6800, RX 6700 XT/6700, RX 6600 XT/6600, RX 6500 XT/6500
    ["6800", "6700", "6600", "6500"] => "gfx103X",
]

function rocm_arch_from_device_name(device_name::AbstractString)
    name = lowercase(device_name)
    occursin("radeon", name) || occursin("amd", name) || return ""
    for (substrings, arch) in device_name_archs
        any(s -> occursin(s, name), substrings) && return arch
    end
    return ""
end

function rocm_arch_linux(topology_root = "/sys/class/kfd/kfd/topology/nodes/", env = ENV)
    isdir(topology_root) || return String[]

    arch = String[]
    for dir in readdir(topology_root; join = true)
        props = joinpath(dir, "properties")
        isfile(props) || continue

        for s in eachline(props)
            m = match(r"^gfx_target_version (\d+)$", s)
            m === nothing && continue

            target = parse(Int, m[1]::SubString{String})
            target == 0 && continue

            override = rocm_arch_override(basename(dir), target, env)
            push!(arch, something(override, rocm_arch_string(target)))
        end
    end
    return arch
end

# PCI device IDs of AMD GPUs (vendor 0x1002) whose gfx target is unambiguous, for hosts
# where we only see the adapter through the display driver (Windows and WSL2). Seeded from
# rocm-cli's table (ROCm/rocm-cli, crates/rocm-core/src/gfx_target.rs) and the PCI ID
# Repository. IDs shared by parts with different targets (e.g. 0x1902, the Radeon 820M
# gfx1153 and 840M gfx1152) are left out, so that the name table below decides.
const device_id_archs = Dict{UInt32,String}(
    id => arch for (arch, ids) in [
        "gfx908"  => [0x738c, 0x738e],                                  # Instinct MI100
        "gfx90a"  => [0x7408, 0x740c, 0x740f],                          # Instinct MI210/MI250(X)
        "gfx1010" => [0x7310, 0x7312, 0x7319, 0x731b, 0x731f],          # Navi 10
        "gfx1011" => [0x7360, 0x7362],                                  # Navi 12
        "gfx1012" => [0x7340, 0x7341, 0x7347, 0x734f],                  # Navi 14
        "gfx1030" => [0x73a0, 0x73a1, 0x73a2, 0x73a3, 0x73a5, 0x73a8,   # Navi 21
                      0x73a9, 0x73ab, 0x73ac, 0x73ad, 0x73ae, 0x73af, 0x73bf],
        "gfx1031" => [0x73c0, 0x73c1, 0x73c3, 0x73df],                  # Navi 22
        "gfx1032" => [0x73e0, 0x73e1, 0x73e2, 0x73e3, 0x73e8, 0x73e9,   # Navi 23
                      0x73ea, 0x73eb, 0x73ec, 0x73ed, 0x73ef, 0x73ff],
        "gfx1033" => [0x163f],                                          # Van Gogh
        "gfx1034" => [0x7420, 0x7421, 0x7422, 0x7423, 0x7424, 0x743f],  # Navi 24
        "gfx1035" => [0x164d, 0x1681],                                  # Rembrandt
        "gfx1036" => [0x164e, 0x13c0],                                  # Raphael, Granite Ridge
        "gfx1037" => [0x1506],                                          # Mendocino
        "gfx1100" => [0x7448, 0x7449, 0x744a, 0x744b, 0x744c, 0x745e],  # Navi 31
        "gfx1101" => [0x7460, 0x7461, 0x7470, 0x747e],                  # Navi 32
        "gfx1102" => [0x73f0, 0x7480, 0x7483, 0x7489, 0x7499, 0x749f],  # Navi 33
        "gfx1103" => [0x15bf, 0x15c8, 0x164f, 0x1900, 0x1901],          # Phoenix, Hawk Point
        "gfx1150" => [0x150e],                                          # Strix Point
        "gfx1151" => [0x1586],                                          # Strix Halo
        "gfx1152" => [0x1114],                                          # Krackan Point
        "gfx1200" => [0x7590],                                          # Navi 44
        "gfx1201" => [0x7550, 0x7551],                                  # Navi 48
    ] for id in ids)

# A GPU as the display driver describes it, i.e. without knowing its gfx target.
struct DisplayAdapter
    vendor_id::UInt32
    device_id::UInt32
    description::String
    integrated::Bool
end

function rocm_arch_from_adapters(adapters::AbstractVector{DisplayAdapter})
    found = Pair{Bool,String}[]
    for adapter in adapters
        adapter.vendor_id == 0x1002 || continue
        arch = get(device_id_archs, adapter.device_id) do
            rocm_arch_from_device_name(adapter.description)
        end
        isempty(arch) || push!(found, adapter.integrated => arch)
    end
    # several architectures select an arbitrary one of their artifacts, so a supported
    # discrete GPU has to win over the iGPU of the same machine
    any(!first, found) && filter!(!first, found)
    return map(last, found)
end

# DXCore (dxcore.dll on Windows 10 2004+; libdxcore.so on WSL2, where it forwards to the
# Windows driver) lists the GPUs without an interactive session and without loading a GPU
# runtime, which would conflict with the HIP libraries loaded from the artifact later on.
struct DXCoreGUID
    d1::UInt32
    d2::UInt16
    d3::UInt16
    d4::NTuple{8,UInt8}
end
const IID_IDXCoreAdapterFactory =
    DXCoreGUID(0x78ee5945, 0xc36e, 0x4b13, (0xa6, 0x69, 0x00, 0x5d, 0xd1, 0x1c, 0x0f, 0x06))
const IID_IDXCoreAdapterList =
    DXCoreGUID(0x526c7776, 0x40e9, 0x459b, (0xb7, 0x11, 0xf3, 0x2a, 0xd7, 0x6d, 0xfc, 0x28))
const IID_IDXCoreAdapter =
    DXCoreGUID(0xf0db4c7f, 0xfe5a, 0x42a2, (0xbd, 0x62, 0xf2, 0xa6, 0xcf, 0x6f, 0xc8, 0x3e))
const DXCORE_ADAPTER_ATTRIBUTE_D3D12_CORE_COMPUTE =
    DXCoreGUID(0x248e2800, 0xa793, 0x4724, (0xab, 0xaa, 0x23, 0xa6, 0xde, 0x1b, 0xe0, 0x90))

# DXCoreAdapterProperty
const DXCORE_DRIVER_DESCRIPTION = UInt32(2)
const DXCORE_HARDWARE_ID = UInt32(3)
const DXCORE_IS_HARDWARE = UInt32(11)
const DXCORE_IS_INTEGRATED = UInt32(12)

# the `index`th method (0-based, IUnknown's included) of a COM object's vtable
com_method(obj::Ptr{Cvoid}, index) =
    unsafe_load(unsafe_load(Ptr{Ptr{Ptr{Cvoid}}}(obj)), index + 1)
com_release(obj::Ptr{Cvoid}) =
    obj == C_NULL || ccall(com_method(obj, 2), UInt32, (Ptr{Cvoid},), obj)

# IDXCoreAdapter::GetProperty, or `nothing` if the driver does not report it
function dxcore_property(adapter::Ptr{Cvoid}, property::UInt32, buf::Union{Ref,Array})
    status = ccall(com_method(adapter, 6), Int32, (Ptr{Cvoid}, UInt32, Csize_t, Ptr{Cvoid}),
                   adapter, property, sizeof(buf), buf)
    return status == 0 ? buf : nothing
end

function dxcore_adapter(adapter::Ptr{Cvoid})
    hardware = dxcore_property(adapter, DXCORE_IS_HARDWARE, Ref{UInt8}(0))
    (hardware === nothing || hardware[] == 0) && return nothing  # e.g. Basic Render Driver
    ids = dxcore_property(adapter, DXCORE_HARDWARE_ID, zeros(UInt32, 4))
    ids === nothing && return nothing

    # IDXCoreAdapter::GetPropertySize
    len = Ref{Csize_t}(0)
    status = ccall(com_method(adapter, 7), Int32, (Ptr{Cvoid}, UInt32, Ptr{Csize_t}),
                   adapter, DXCORE_DRIVER_DESCRIPTION, len)
    description = status == 0 ?
        dxcore_property(adapter, DXCORE_DRIVER_DESCRIPTION, zeros(UInt8, len[])) : nothing
    description = description === nothing ? "" :
        String(description[1:something(findfirst(iszero, description), length(description) + 1) - 1])

    integrated = dxcore_property(adapter, DXCORE_IS_INTEGRATED, Ref{UInt8}(0))
    return DisplayAdapter(ids[1], ids[2], description,
                          integrated !== nothing && integrated[] != 0)
end

function dxcore_adapters()::Vector{DisplayAdapter}
    adapters = DisplayAdapter[]
    # COM calls below assume the x64/aarch64 calling convention (no stdcall on 32-bit)
    Sys.WORD_SIZE == 64 || return adapters
    lib = Libdl.dlopen(Sys.iswindows() ? "dxcore" : "/usr/lib/wsl/lib/libdxcore.so";
                       throw_error = false)
    # stays loaded: unloading a system library that may have started threads is riskier
    # than the reference each call leaves
    lib === nothing && return adapters
    create = Libdl.dlsym(lib, :DXCoreCreateAdapterFactory; throw_error = false)
    create === nothing && return adapters

    factory = Ref{Ptr{Cvoid}}(C_NULL)
    list = Ref{Ptr{Cvoid}}(C_NULL)
    try
        ccall(create, Int32, (Ref{DXCoreGUID}, Ptr{Ptr{Cvoid}}),
              IID_IDXCoreAdapterFactory, factory) == 0 || return adapters
        # IDXCoreAdapterFactory::CreateAdapterList
        ccall(com_method(factory[], 3), Int32,
              (Ptr{Cvoid}, UInt32, Ref{DXCoreGUID}, Ref{DXCoreGUID}, Ptr{Ptr{Cvoid}}),
              factory[], 1, DXCORE_ADAPTER_ATTRIBUTE_D3D12_CORE_COMPUTE,
              IID_IDXCoreAdapterList, list) == 0 || return adapters
        # IDXCoreAdapterList::GetAdapterCount
        count = ccall(com_method(list[], 4), UInt32, (Ptr{Cvoid},), list[])
        for i in 0:Int(count)-1
            adapter = Ref{Ptr{Cvoid}}(C_NULL)
            # IDXCoreAdapterList::GetAdapter
            ccall(com_method(list[], 3), Int32,
                  (Ptr{Cvoid}, UInt32, Ref{DXCoreGUID}, Ptr{Ptr{Cvoid}}),
                  list[], i, IID_IDXCoreAdapter, adapter) == 0 || continue
            try
                info = dxcore_adapter(adapter[])
                info === nothing || push!(adapters, info)
            finally
                com_release(adapter[])
            end
        end
    finally
        com_release(list[])
        com_release(factory[])
    end
    return adapters
end

function rocm_arch()
    arch_preference !== missing && return split(arch_preference, ',')

    arch = if Sys.islinux()
        arch = rocm_arch_linux()
        # WSL2 has no KFD: ROCr reaches the GPU through /dev/dxg (librocdxg)
        isempty(arch) && ispath("/dev/dxg") ? rocm_arch_from_adapters(dxcore_adapters()) : arch
    elseif Sys.iswindows()
        rocm_arch_from_adapters(dxcore_adapters())
    else
        String[]
    end
    filter!(!isempty, arch)
    unique!(arch)
    sort!(arch; rev = true)
    return arch
end


## "rocm_arch" tag comparison

function rocm_arch_comparison_strategy(a::String, b::String, a_requested::Bool, b_requested::Bool)
    a == "none" && return false
    b == "none" && return false

    a_arches = split(a, ',')
    b_arches = split(b, ',')
    for a_arch in a_arches
        for b_arch in b_arches
            rocm_arch_matches(a_arch, b_arch) && return true
            rocm_arch_matches(b_arch, a_arch) && return true
        end
    end
    return false
end

function rocm_arch_core(arch::AbstractString)
    return match(r"gfx(.*)", first(split(arch, r"[_-]", limit = 2)))[1]::SubString{String}
end

function rocm_arch_matches(pattern::AbstractString, arch::AbstractString)
    pattern = rocm_arch_core(pattern)
    arch = rocm_arch_core(arch)

    length(pattern) == length(arch) || return false
    for (pattern_char, arch_char) in zip(pattern, arch)
        if lowercase(pattern_char) == 'x'
            isxdigit(arch_char) || lowercase(arch_char) == 'x' || return false
        elseif pattern_char != arch_char
            return false
        end
    end
    return true
end


## "rocm" version tag

# get the version of a local ROCm installation by querying the HIP runtime, if present
function get_hip_runtime_version()
    libhip = Libdl.find_library(Sys.iswindows() ? ["amdhip64_7", "amdhip64_6", "amdhip64"] :
                                                  ["libamdhip64.so.7", "libamdhip64.so.6", "libamdhip64.so"])
    if libhip == ""
        @debug "No system HIP runtime library found"
        return nothing
    end
    @debug "Found HIP runtime library at '$libhip'"

    handle = Libdl.dlopen(libhip; throw_error=false)
    handle === nothing && return nothing
    hipRuntimeGetVersion = Libdl.dlsym(handle, "hipRuntimeGetVersion"; throw_error=false)
    hipRuntimeGetVersion === nothing && return nothing

    version_ref = Ref{Cint}()
    status = ccall(hipRuntimeGetVersion, Cint, (Ptr{Cint},), version_ref)
    if status != 0
        @debug "Call to 'hipRuntimeGetVersion' failed with status $status"
        return nothing
    end
    v = version_ref[]
    major = v ÷ 10_000_000
    minor = (v ÷ 100_000) % 100
    patch = v % 100_000
    return VersionNumber(major, minor, patch)
end

# returns the value for the "rocm" tag we should use in the platform ("$MAJOR.$MINOR"),
# or nothing if no compatible ROCm distribution is available.
function rocm_version_tag()
    override = version_preference

    if local_preference === true
        # the artifact selection below never matches when using a local ROCm
        # (see `rocm_comparison_strategy`), so the tag value doesn't matter much,
        # but try to still reflect the local version
        if override === missing
            version = get_hip_runtime_version()
            version === nothing && return nothing
            override = version
        end
        return "$(override.major).$(override.minor)"
    end

    compatible_toolkits = override === missing ? rocm_toolkits :
        filter(toolkit -> thisminor(toolkit) == thisminor(override), rocm_toolkits)
    if isempty(compatible_toolkits)
        @error "Requested ROCm version $override does not match any supported ROCm distribution ($(join(rocm_toolkits, ", ", " or ")))"
        return nothing
    end

    rocm_toolkit = thisminor(last(compatible_toolkits))
    @debug "Selected ROCm distribution: $rocm_toolkit"
    return "$(rocm_toolkit.major).$(rocm_toolkit.minor)"
end

function rocm_comparison_strategy(a::String, b::String, a_requested::Bool, b_requested::Bool)
    # bail out from downloading artifacts if the user requested a local ROCm installation
    local_preference === true && return false

    # the tag is known to exactly match one of the available distributions
    return a == b
end


## entry point

function augment_platform!(platform::Platform)
    if !haskey(platform, "rocm_arch")
        arch = rocm_arch()
        platform["rocm_arch"] = isempty(arch) ? "none" : join(arch, ',')
    end
    BinaryPlatforms.set_compare_strategy!(platform, "rocm_arch", rocm_arch_comparison_strategy)

    if !haskey(platform, "rocm")
        # XXX: use "none" when we couldn't select a distribution.
        #      we can't just leave off the platform tag or Pkg would select *any* artifact.
        platform["rocm"] = something(rocm_version_tag(), "none")
    end
    BinaryPlatforms.set_compare_strategy!(platform, "rocm", rocm_comparison_strategy)

    return platform
end
