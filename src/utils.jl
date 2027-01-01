# `"err"` = present but the version query threw, so a broken or mismatched
# install cannot crash `versioninfo()` itself.
function _ver(is_functional::Bool, ver_fn; on_error = Returns(nothing))
    is_functional || return "-"
    try
        return string(ver_fn())
    catch e
        on_error(e)
        return "err"
    end
end
# No library can be queried without a HIP runtime.
_ver(lib::Symbol, ver_fn, errors::Vector{Pair{Symbol, String}}) = _ver(
    functional(:hip) && functional(lib), ver_fn;
    on_error = e -> push!(errors, lib => sprint(showerror, e)))

# Abbreviate a path inside a depot's artifact or scratchspace store to
# `@artifacts/12345678…/lib/libfoo.so`: the depot location and the full
# hash/UUID only widen the table. Other paths are returned unchanged.
function _shortpath(path::AbstractString)
    for depot in Base.DEPOT_PATH, store in ("artifacts", "scratchspaces")
        prefix = joinpath(depot, store, "")
        startswith(path, prefix) || continue
        parts = splitpath(path[nextind(path, lastindex(prefix)):end])
        isempty(parts) && continue
        length(parts[1]) > 8 && (parts[1] = first(parts[1], 8) * "…")
        return join(("@" * store, parts...), '/')
    end
    return String(path)
end

"""
    versioninfo(io::IO=stdout)

Print a report of the AMDGPU.jl setup: detected ROCm libraries and their
versions, tool paths, and the available GPU devices. Useful as a first
diagnostic when something is missing or not working.
"""
function versioninfo(io::IO=stdout)
    println(io, "AMDGPU versioninfo")
    println(io, "ROCm provider: ", local_rocm ?
        "local ROCm installation" : "downloaded artifacts")
    if !local_rocm
        # the tags the ROCm_Runtime artifact is selected with
        platform = ROCm_Runtime.augment_platform!(Base.BinaryPlatforms.HostPlatform())
        println(io, "Artifact platform tags: rocm = ", platform["rocm"],
            ", rocm_arch = ", platform["rocm_arch"])
    end
    hip_error = HIP_INIT_ERROR[]
    isnothing(hip_error) || println(io, "HIP initialization failed: ", hip_error)

    # Artifact-mode hygiene: what a ROCm elsewhere in the environment is doing
    # to this process. Printed before the queries, which can crash in such a mix.
    foreign = String[]
    mixed = false
    if !local_rocm
        println(io)
        redirects = ROCm_Runtime.redirect_env()
        if isempty(redirects)
            println(io, "Device-library redirects: none")
        else
            println(io, "Device-library redirects (override the artifact's own):")
            for (name, value) in redirects
                println(io, "  $name = $value")
            end
        end

        # loaded by the HSA runtime, they bring their own ROCm along
        tools = get(ENV, "HSA_TOOLS_LIB", "")
        isempty(tools) || println(io, "Tool libraries (HSA_TOOLS_LIB): ", tools)

        foreign = ROCm_Runtime.foreign_libraries()
        if isempty(foreign)
            println(io, "Foreign ROCm libraries loaded: none")
        else
            println(io, "Foreign ROCm libraries loaded (two ROCm versions at once):")
            for path in foreign
                println(io, "  $path")
            end
        end
        println(io)
        flush(io)
        mixed = !isempty(redirects) || !isempty(foreign)
    end

    _status(st::Bool) = st ? "+" : "-"
    _libpath(p::String) = isempty(p) ? "-" : _shortpath(p)

    errs = Pair{Symbol, String}[]
    # rocSPARSE's version query creates a handle, which launches a kernel: a crash with
    # another ROCm's device libraries
    rocsparse_version = mixed && functional(:hip) && functional(:rocsparse) ?
        "skipped" : _ver(:rocsparse, rocSPARSE.version, errs)

    data = String[
        _status(functional(:lld))         "LLD"              "-"                                       _libpath(functional(:lld) ? AMDGPU_LLVM_Backend_jll.libamdgpu : "");
        _status(functional(:device_libs)) "Device Libraries" "-"                                       _libpath(libdevice_libs);
        _status(functional(:hip))         "HIP"              _ver(:hip, HIP.runtime_version, errs)     _libpath(libamdhip64);
        _status(functional(:rocblas))     "rocBLAS"          _ver(:rocblas, rocBLAS.version, errs)     _libpath(librocblas);
        _status(functional(:rocsolver))   "rocSOLVER"        _ver(:rocsolver, rocSOLVER.version, errs) _libpath(librocsolver);
        _status(functional(:rocsparse))   "rocSPARSE"        rocsparse_version                         _libpath(librocsparse);
        _status(functional(:rocrand))     "rocRAND"          _ver(:rocrand, rocRAND.version, errs)     _libpath(librocrand);
        _status(functional(:rocfft))      "rocFFT"           _ver(:rocfft, rocFFT.version, errs)       _libpath(librocfft);
        _status(functional(:hiptensor))   "hipTENSOR"        _ver(:hiptensor, hipTENSOR.version, errs) _libpath(libhiptensor);
        _status(functional(:MIOpen))      "MIOpen"           _ver(:MIOpen, MIOpen.version, errs)       _libpath(libMIOpen);
    ]

    PrettyTables.pretty_table(io, data; column_labels=[
        "Available", "Name", "Version", "Path"],
        alignment=[:c, :l, :l, :l])

    if !isempty(errs)
        @warn """Some installed libraries failed their version query. Check the \
            foreign-library report above: a ROCm from the environment mixed into \
            this process is the usual cause. See \
            https://github.com/JuliaGPU/AMDGPU.jl/issues/920.
            $(join(("  $lib: $msg" for (lib, msg) in errs), "\n"))"""
    end

    if !local_rocm
        # a library loaded for its query may have pulled in more of them
        late = setdiff(ROCm_Runtime.foreign_libraries(), foreign)
        if !isempty(late)
            println(io)
            println(io, "Foreign ROCm libraries loaded by the queries above:")
            for path in late
                println(io, "  $path")
            end
        end
        println(io)
    end

    get_module(name::Symbol) = (name, getfield(AMDGPU, name))
    function get_module(pkg::Tuple{String, String})
        id = Base.PkgId(Base.UUID(pkg[1]), pkg[2])
        (pkg[2], get(Base.loaded_modules, id, nothing))
    end

    println(io, "Julia packages: ")
    println(io, "- AMDGPU.jl: $(Base.pkgversion(AMDGPU))")
    for pkg in [:GPUArrays, :GPUCompiler, :KernelInterface,
                 ("63c18a36-062a-441e-b654-da1e3ab1ce7c", "KernelAbstractions"),
                 :LLVM, :AMDGPU_LLVM_Backend_jll, :LLVMDowngrader_jll, :ROCm_Runtime]
        name, mod = get_module(pkg)
        isnothing(mod) || println(io, "- $(name): $(Base.pkgversion(mod))")
    end
    # only loaded when a local ROCm installation is used
    println(io, "- ROCm_Runtime_Discovery: ", local_rocm ?
        Base.pkgversion(ROCm_Runtime_Discovery) : "not loaded")
    println(io)

    println(io, "Toolchain:")
    println(io, "- Julia: $VERSION")
    println(io, "- LLVM: $(LLVM.version())")
    println(io)

    if functional(:hip)
        println(io)
        println(io, "AMDGPU devices")
        show(io, MIME"text/plain"(), AMDGPU.devices())
        println(io)
    end
    return
end

# The error of a failed HIP initialization at load time (see `init_hip!`), or `nothing`.
const HIP_INIT_ERROR = Ref{Union{Nothing, String}}(nothing)

"""
    functional() -> Bool

Returns `true` if AMDGPU is nominally functional; "functional" currently means
that HSA, HIP, lld, and device libraries are available and that HIP could be
initialized (although it does not imply that usages of these components will be
successful).

Packages may use the result of this query to determine whether it is safe to:
- Use AMDGPU to compile code
- Query devices, queues, and other runtime state
- Launch compiled kernels on a device
- Wait on launched kernels to complete
- Utilize external ROCm libraries (rocBLAS et. al)

If the full compilation and launch pipeline is desired, then this query should
be sufficient for most packages and applications. This query combines
sub-queries of multiple components; a failing sub-query will propagate to a
`false` return value. For more fine-grained queries, use `functional(::Symbol)`.

This query should never throw.
"""
functional() = functional(:hip) && functional(:lld) && functional(:device_libs)

"""
    functional(component::Symbol) -> Bool

Returns `true` if the ROCm component `component` is configured and expected to
function correctly. Available `component` values are:

- `:hip`         - Queries HIP library availability, and whether the HIP
                   runtime could be initialized when AMDGPU.jl was loaded
- `:lld`         - Queries kernel linker (`libamdgpu`) availability
- `:device_libs` - Queries ROCm device libraries availability
- `:rocblas`     - Queries rocBLAS library availability
- `:rocsolver`   - Queries rocSOLVER library availability
- `:rocsparse`   - Queries rocSPARSE library availability
- `:rocrand`     - Queries rocRAND library availability
- `:rocfft`      - Queries rocFFT library availability
- `:hiptensor`   - Queries hipTENSOR library availability, whether every
                   present device has an architecture supported by it, and
                   whether it exports the C API (ROCm 7.2+) at a version at
                   least that of the headers the bindings were generated from
- `:MIOpen`      - Queries MIOpen library availability
- `:all`         - Queries all above components

This query should never throw for valid `component` values.
"""
function functional(component::Symbol)
    if component == :hip
        return !isempty(libamdhip64) && isnothing(HIP_INIT_ERROR[])
    elseif component == :lld
        return AMDGPU_LLVM_Backend_jll.is_available()
    elseif component == :device_libs
        return !isempty(libdevice_libs)
    elseif component == :rocblas
        return !isempty(librocblas)
    elseif component == :rocsolver
        return !isempty(librocsolver)
    elseif component == :rocsparse
        return !isempty(librocsparse)
    elseif component == :rocrand
        return !isempty(librocrand)
    elseif component == :rocfft
        return !isempty(librocfft)
    elseif component == :hiptensor
        isempty(libhiptensor) && return false
        functional(:hip) || return false
        # Having the library is not enough: it only carries kernels for a few
        # architectures. Require every device to be supported, so that this
        # stays valid no matter which one is current. Enumerating devices may
        # throw on a broken install.
        supported = try
            devs = devices()
            !isempty(devs) && all(hiptensor_supported, devs)
        catch
            false
        end
        supported || return false
        # Only load the library once the arch check has passed: on an
        # unsupported device hipTENSOR's init calls `exit()`, killing Julia.
        return _hiptensor_api_compatible()
    elseif component == :MIOpen
        return !isempty(libMIOpen)
    elseif component == :all
        for component in (
            :hip, :lld, :device_libs, :rocblas, :rocsolver,
            :rocsparse, :rocrand, :rocfft, :MIOpen,
        )
            functional(component) || return false
        end
        return true
    else
        throw(ArgumentError("Unknown component $(repr(component))"))
    end
end

# hipTENSOR only ships kernels for the architectures listed in
# `hiptensorSupportedArchitectures.cmake` of the ROCm install (Composable Kernel
# only generates CDNA instances); elsewhere its calls fail at runtime with
# `HIPTENSOR_STATUS_ARCH_MISMATCH`. gfx940/gfx941 are pre-release MI300 variants
# that ROCm 6.x builds still supported.
const HIPTENSOR_ARCHS = (
    "gfx908", "gfx90a", "gfx940", "gfx941", "gfx942", "gfx950")

# hipTENSOR only exports a C API since 2.2 (ROCm 7.2); older versions only have
# C++-mangled names, so none of our bindings resolve. The bindings are generated
# from newer headers, which only add functions: don't require their version, or a
# local ROCm 7.2 would lose hipTENSOR. Cached: hit on every handle creation.
const HIPTENSOR_MIN_VERSION = v"2.2"
const _HIPTENSOR_API_COMPATIBLE = Ref{Union{Nothing, Bool}}(nothing)
function _hiptensor_api_compatible()
    cached = _HIPTENSOR_API_COMPATIBLE[]
    cached === nothing || return cached
    ok = try
        Libdl.dlsym_e(Libdl.dlopen(libhiptensor), :hiptensorGetVersion) != C_NULL &&
            hipTENSOR.version() >= HIPTENSOR_MIN_VERSION
    catch
        false
    end
    _HIPTENSOR_API_COMPATIBLE[] = ok
    return ok
end

"""
    hiptensor_supported(arch::AbstractString) -> Bool
    hiptensor_supported(device::HIP.HIPDevice) -> Bool

Return `true` if hipTENSOR provides kernels for the GCN architecture `arch`
(e.g. `"gfx90a"`; trailing target features as in `"gfx90a:sramecc+:xnack-"` are
ignored) or for the architecture of `device`.

This only inspects the architecture; use `AMDGPU.functional(:hiptensor)` to also
check that the hipTENSOR library itself was found.
"""
hiptensor_supported(arch::AbstractString) =
    first(split(arch, ':')) in HIPTENSOR_ARCHS

hiptensor_supported(device) = hiptensor_supported(HIP.gcn_arch(device))


"""
    has_rocm_gpu() -> Bool

Return `true` if HIP is functional and at least one GPU device is present.
Use this to guard code that specifically requires GPU hardware; for a general
"can AMDGPU.jl run here" check prefer [`AMDGPU.functional`](@ref).
"""
has_rocm_gpu() = functional(:hip) && length(devices()) > 0

# the name of group `gid`, or its number if it has none
function group_name(gid::Integer)
    # `struct group` starts with `char *gr_name`
    group = ccall(:getgrgid, Ptr{Ptr{UInt8}}, (Cuint,), gid)
    return group == C_NULL ? string(gid) : unsafe_string(unsafe_load(group))
end

function print_build_diagnostics()
    println(Core.stdout, "Diagnostics:")
    println(Core.stdout, "-- permissions")
    function permissions(path)
        info = stat(path)
        println(Core.stdout, path, ": mode=", string(info.mode; base=8),
                " uid=", info.uid, " group=", group_name(info.gid))
    end
    # /dev/kfd and /dev/dri/renderD* on native Linux, /dev/dxg on WSL2
    for path in ("/dev/kfd", "/dev/dxg", "/dev/dri")
        ispath(path) || continue
        permissions(path)
        isdir(path) && foreach(file -> permissions(joinpath(path, file)), readdir(path))
    end
    if Sys.isunix()
        # access needs membership of the group that owns the devices (often render or video)
        groups = Vector{Cuint}(undef, max(0, ccall(:getgroups, Cint, (Cint, Ptr{Cuint}), 0, C_NULL)))
        resize!(groups, max(0, ccall(:getgroups, Cint, (Cint, Ptr{Cuint}), length(groups), groups)))
        print(Core.stdout, "-- uid=", Libc.getuid(), " groups=", group_name(ccall(:getgid, Cuint, ())))
        foreach(gid -> print(Core.stdout, ",", group_name(gid)), groups)
        println(Core.stdout)
    end
end

function check end

# Used by `GPUToolbox.@checked`.
@inline function check(f::Base.Callable)
    err = f()
    check(err)
    return err
end

macro check(f)
    quote
        local err
        err = $(esc(f::Expr))
        $check(err)
        err
    end
end
