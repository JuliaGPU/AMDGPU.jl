import AMDGPU: libdevice_libs

function locate_lib(file)
    isempty(libdevice_libs) && return nothing
    for extension in (".bc", ".amdgcn.bc")
        path = joinpath(libdevice_libs, file * extension)
        isfile(path) && return path
    end
    return nothing
end

# Force these libraries to inline, because calls can require a lot of scratch memory.
const rocm_language_libraries = ("hc", "hip", "opencl", "ocml", "ockl", "irif")

# Cache the selection, so that compilations don't have to search the library directory.
const rocm_libraries_lock = ReentrantLock()
const rocm_libraries = Dict{Tuple{String,String,Bool},Tuple}()

# The language libraries, and the `oclc` libraries with target-specific constants they use.
# A missing library only matters if a kernel needs a symbol from it.
function rocm_device_libraries(target::GCNCompilerTarget, wavefrontsize64::Bool)
    key = (libdevice_libs, target.dev_isa, wavefrontsize64)
    Base.@lock rocm_libraries_lock begin
        get!(rocm_libraries, key) do
            _rocm_device_libraries(target, wavefrontsize64)
        end
    end
end

function _rocm_device_libraries(target::GCNCompilerTarget, wavefrontsize64::Bool)
    isa_short = replace(target.dev_isa, "gfx" => "")
    controls = ["oclc_isa_version_$isa_short", "oclc_abi_version_500"]
    for (option, value) in (
        (:finite_only, false),
        (:unsafe_math, false),
        (:correctly_rounded_sqrt, true),
        (:daz_opt, false),
        (:wavefrontsize64, wavefrontsize64),
    )
        push!(controls, "oclc_$(option)_$(value ? "on" : "off")")
    end
    libraries = GPUCompiler.DeviceLibrary[]
    for (names, always_inline) in ((rocm_language_libraries, true), (controls, false))
        for name in names
            path = locate_lib(name)
            path === nothing && continue
            push!(libraries,
                  GPUCompiler.BitcodeLibrary(Symbol(name), path; always_inline))
        end
    end
    return Tuple(libraries)
end

# Target features the device libraries put on their functions, by the LLVM version that
# introduced them. The libraries are built for the external back-end's LLVM, and an older
# LLVM in Julia prints a warning for every feature it doesn't know.
const NEW_TARGET_FEATURES = (
    v"18" => ("dot10-insts", "gws"),
    v"21" => ("gfx1250-insts",),
    v"22" => ("cube-insts", "lerp-inst", "qsad-insts", "sad-insts"),
    v"23" => ("dpp-row-bcast", "dpp-wavefront-shifts", "mqsad-pk-insts", "msad-insts"),
)

function unknown_target_features(llvm::VersionNumber = Base.libllvm_version)
    unknown = Set{String}()
    for (version, features) in NEW_TARGET_FEATURES
        llvm < version && union!(unknown, features)
    end
    return unknown
end

const UNKNOWN_TARGET_FEATURES = unknown_target_features()

# Drop the target features Julia's LLVM would only warn about and ignore.
function drop_unknown_target_features!(f::LLVM.Function, unknown = UNKNOWN_TARGET_FEATURES)
    attrs = f.function_attributes
    haskey(attrs, "target-features") || return
    features = split(LLVM.value(attrs["target-features"]), ',')
    known = filter(feature -> chop(feature; head=1, tail=0) ∉ unknown, features)
    length(known) == length(features) && return
    delete!(attrs, "target-features")
    isempty(known) || push!(attrs, StringAttribute("target-features", join(known, ',')))
    return
end

# LLVM uses a function's target features in place of the target machine's, so combine both
# for library functions that have their own. Otherwise, e.g., the wavefront size gets lost.
function merge_target_features!(f::LLVM.Function, target_features::String)
    attrs = f.function_attributes
    haskey(attrs, "target-features") && !isempty(target_features) || return
    features = LLVM.value(attrs["target-features"])
    # the target's features come first, unless this function was already handled
    startswith(features, target_features) && return
    delete!(attrs, "target-features")
    push!(attrs, StringAttribute("target-features", string(target_features, ',', features)))
    return
end
