# Regenerate the wrappers of the ROCm libraries from their headers:
#
#     julia --project=gen gen/generate.jl [library...]
#
# Without arguments, the wrappers of all libraries are regenerated. The headers are those
# of the ROCm installation at `ROCM_PATH`, or else those of the ROCm distribution that
# `ROCm_Runtime` provides.

using Artifacts, LazyArtifacts
using Base.BinaryPlatforms: HostPlatform
import ROCm_Runtime

const libraries = ["hip", "hiptensor", "miopen", "rocblas", "rocfft", "rocrand", "rocsolver",
                   "rocsparse"]

# The distribution to take the headers from on a system without a GPU: they are the same
# for every GPU architecture.
const default_arch = "gfx1150"

"""
    rocm_runtime() -> String

The ROCm distribution that `ROCm_Runtime` selects for this system, or the one for
`default_arch` if it doesn't select any, which is downloaded if needed.
"""
function rocm_runtime()
    ROCm_Runtime.is_available() && return ROCm_Runtime.artifact_dir

    platform = ROCm_Runtime.augment_platform!(HostPlatform())
    platform["rocm_arch"] = default_arch
    artifacts_toml = joinpath(pkgdir(ROCm_Runtime), "Artifacts.toml")
    @info "No ROCm distribution for this system, using the one for $default_arch"
    return LazyArtifacts.ensure_artifact_installed("ROCm_Runtime", artifacts_toml; platform)
end

function main(selected)
    unknown = setdiff(selected, libraries)
    isempty(unknown) || error("Unknown libraries $unknown, expected some of $libraries")
    rocm_path = get(rocm_runtime, ENV, "ROCM_PATH")

    for library in (isempty(selected) ? libraries : selected)
        @info "Generating the wrappers of $library"
        generator = joinpath(library, "generator.jl")
        cmd = `$(Base.julia_cmd()) --project=$(@__DIR__) $generator`
        run(setenv(cmd, "ROCM_PATH" => rocm_path; dir=@__DIR__))
    end
end

main(ARGS)
