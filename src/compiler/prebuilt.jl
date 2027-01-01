# GPUCompiler calls these methods to compile kernels while building a trimmed program
# and load them without a compiler. AMD machine code only runs on its target ISA, so
# projects must list their GPU architectures; there is no default portable target.
function prebuilt_target(; archs=Preferences.load_preference(AMDGPU, "prebuilt_arch", nothing))
    archs === nothing && throw(ArgumentError(
        "trimmed programs need the `prebuilt_arch` preference of AMDGPU: the GPU architectures to compile kernels for, such as [\"gfx942\"]"))
    archs isa String && (archs = [archs])
    archs isa Vector && !isempty(archs) &&
        all(arch -> arch isa String && occursin(r"^gfx[0-9a-f]+$", arch), archs) ||
        throw(ArgumentError("invalid `prebuilt_arch` preference $(repr(archs)): expected a GPU architecture such as \"gfx942\", or a list of them"))
    foreach(default_wavefrontsize64, archs)
    return String[archs...]
end

const PREBUILT_OPTIONS = (;
    # compiled for each value
    wavefrontsize64=Bool, unsafe_fp_atomics=Bool, atomic_memory_assumptions=Bool,
    # optimization hints are accepted but ignored for machine code
    minthreads=Union{Nothing,Int,Dims}, maxthreads=Union{Nothing,Int,Dims},
    # default-only; KernelAbstractions always passes name=nothing
    name=Nothing, kernel=Bool, waves_per_eu=Int)

struct PrebuiltKernel
    arch::String
    wavefrontsize64::Bool
    unsafe_fp_atomics::Bool
    atomic_memory_assumptions::Bool
    obj::Vector{UInt8} # shared by variants with the same code
    entry::String
    relocations::GPUCompiler.Relocations
    exception_sites::Vector{GPUCompiler.ExceptionSite}
    # loaded functions by device, protected by hipfunction_lock; the lookup cache
    # only keeps a few results, while these images can serve several launch sites
    functions::Vector{Tuple{HIP.HIPDevice,HIP.HIPFunction}}
end

GPUCompiler.prebuilt_type(::Type{<:KernelLinker}) = Vector{PrebuiltKernel}

# explicit hostcall arguments and captures have no global hostcall marker
function prebuilt_uses_hostcall(@nospecialize(T), seen=Set{Any}())
    T isa Type || return false
    T <: Device.HostCall && return true
    T isa Union && return any(t -> prebuilt_uses_hostcall(t, seen), Base.uniontypes(T))
    T isa DataType && isconcretetype(T) || return false
    T in seen && return false
    push!(seen, T)
    return any(t -> prebuilt_uses_hostcall(t, seen), fieldtypes(T))
end

function GPUCompiler.prebuild(::Type{<:KernelLinker}, ft::Type, tt::Type,
    ::Type{Tuple{HIP.HIPDevice,NamedTuple{names,types}}},
) where {names,types}
    archs = prebuilt_target()
    for (name, T) in zip(names, fieldtypes(types))
        T <: get(PREBUILT_OPTIONS, name, Union{}) ||
            throw(ArgumentError("trimmed programs don't support the compiler option `$name::$T`"))
    end
    (prebuilt_uses_hostcall(ft) || prebuilt_uses_hostcall(tt)) &&
        throw(ArgumentError("trimmed programs don't support kernels that call host functions"))
    variants = [(;)]
    for name in (:wavefrontsize64, :unsafe_fp_atomics, :atomic_memory_assumptions)
        name in names || continue
        variants = [merge(kw, NamedTuple{(name,)}((value,))) for kw in variants
                                                            for value in (false, true)]
    end
    objs = Dict{Vector{UInt8},Vector{UInt8}}()
    kernels = PrebuiltKernel[]
    for arch in archs, kw in variants
        default_wavefrontsize64(arch) && !get(kw, :wavefrontsize64, true) && continue
        push!(kernels, prebuild_variant(ft, tt, arch, objs; kw...))
    end
    return kernels
end

function prebuild_variant(ft::Type, tt::Type, arch::String, objs;
    wavefrontsize64::Bool=default_wavefrontsize64(arch),
    unsafe_fp_atomics::Bool=true, atomic_memory_assumptions::Bool=true,
)
    config = _compiler_config(arch; wavefrontsize64, unsafe_fp_atomics, atomic_memory_assumptions)
    res = hipcompile(CompilerJob(methodinstance(ft, tt), config))
    isempty(res.global_hostcalls) ||
        throw(ArgumentError("trimmed programs don't support kernels that call host functions"))
    return PrebuiltKernel(arch, wavefrontsize64, unsafe_fp_atomics, atomic_memory_assumptions,
        get!(objs, res.obj, res.obj), res.entry, res.relocations, res.exception_sites, [])
end

function GPUCompiler.load_prebuilt(variants::Vector{PrebuiltKernel},
    (dev, kw)::Tuple{HIP.HIPDevice,NamedTuple},
)
    get(kw, :kernel, true) || throw(ArgumentError("trimmed programs don't support `kernel=false`"))
    get(kw, :waves_per_eu, 0) == 0 ||
        throw(ArgumentError("trimmed programs don't support `waves_per_eu`"))
    arch = first(split(HIP.gcn_arch(dev), ':'))
    wavefrontsize64 = get(kw, :wavefrontsize64, HIP.wavefrontsize(dev) == 64)
    found = false
    for kernel in variants
        kernel.arch == arch || continue
        found = true
        kernel.wavefrontsize64 == wavefrontsize64 || continue
        get(kw, :unsafe_fp_atomics, kernel.unsafe_fp_atomics) == kernel.unsafe_fp_atomics || continue
        get(kw, :atomic_memory_assumptions, kernel.atomic_memory_assumptions) == kernel.atomic_memory_assumptions || continue
        return load_variant(kernel, dev)
    end
    found && throw(ArgumentError("trimmed programs don't support `wavefrontsize64=$wavefrontsize64` on $arch"))
    throw(ArgumentError("this program has no kernels for $arch: add it to the `prebuilt_arch` preference of AMDGPU and build it again"))
end

# not specialized on the options, so only compiled once
function load_variant(kernel::PrebuiltKernel, dev::HIP.HIPDevice)
    Base.@lock hipfunction_lock begin
        for (cached_dev, fun) in kernel.functions
            cached_dev == dev && return fun
        end
        fun = hiplink(kernel.obj, kernel.entry, Symbol[], kernel.relocations, kernel.exception_sites)
        push!(kernel.functions, (dev, fun))
        return fun
    end
end
