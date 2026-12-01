using AMDGPU
using Documenter
using DocumenterVitepress

const deploy_url = "https://amdgpu.juliagpu.org/"
const repo = "https://github.com/JuliaGPU/AMDGPU.jl"

# DocumenterVitepress bakes the deployment folder into the site, so it has to be decided
# while building. On Buildkite (which has no deploy key) we decide from its environment;
# .github/workflows/Documentation.yml then deploys only what GitHub's data agrees with.
function buildkite_deploy_decision()
    tag = get(ENV, "BUILDKITE_TAG", "")
    branch = get(ENV, "BUILDKITE_BRANCH", "")
    pr = get(ENV, "BUILDKITE_PULL_REQUEST", "false")
    subfolder = if occursin(r"^v\d", tag)
        tag
    elseif pr != "false"
        "previews/PR$pr"
    elseif branch == "main"
        "dev"
    else
        ""  # e.g. `ci/pr-*` builds of fork PRs: built, never deployed
    end
    return Documenter.DeployDecision(; all_ok=!isempty(subfolder), branch="gh-pages", repo,
                                     subfolder, is_preview=startswith(subfolder, "previews/"))
end

function main()
    ci = get(ENV, "CI", "") == "true"
    DocMeta.setdocmeta!(AMDGPU, :DocTestSetup, :(using AMDGPU); recursive=true)

    deploy_decision = buildkite_deploy_decision()

    makedocs(;
        modules=[AMDGPU],
        sitename="AMDGPU.jl",
        format=DocumenterVitepress.MarkdownVitepress(;
            repo,
            deploy_url,
            devbranch="main",
            devurl="dev",
            deploy_decision,
            # keep one build per minor release (v2.10, v2.11, ...) next to `stable` and `v2`
            keep=:minor,
        ),
        pages=[
            "Home" => "index.md",
            "Getting Started" => [
                "Quick Start" => "tutorials/quickstart.md",
                "Installation" => "install_tips.md",
            ],
            "Usage" => [
                "Array Programming" => "usage/arrays.md",
                "Tasks and Streams" => "usage/multitasking.md",
                "KernelAbstractions" => "usage/kernelabstractions.md",
                "Custom Structs in Kernels" => "tutorials/custom_structs.md",
                "Performance Tips" => "tutorials/perf.md",
                "Profiling" => "tutorials/profiling.md",
            ],
            "API" => [
                "Devices" => "api/devices.md",
                "System and Configuration" => "api/system.md",
                "Streams" => "api/streams.md",
                "Kernel Programming" => "api/kernel_programming.md",
                "Reflection" => "api/reflection.md",
                "Graphs" => "api/graphs.md",
                "Exceptions" => "api/exceptions.md",
                "Memory" => "api/memory.md",
                "Host-Call" => "api/hostcall.md",
                "Printing" => "api/printing.md",
                "Intrinsics" => "api/intrinsics.md",
            ],
            "Libraries" => [
                "Linear Algebra" => "libraries/linalg.md",
                "Sparse Arrays" => "libraries/sparse.md",
                "Fourier Transforms" => "libraries/fft.md",
                "Random Numbers" => "libraries/rand.md",
                "Deep Learning (MIOpen)" => "libraries/dnn.md",
                "Tensor Operations" => "libraries/tensor.md",
            ],
            "FAQ" => "faq.md",
            "Testing" => "testing.md",
        ],
        doctest=true,
        warnonly=[:missing_docs],
    )
    # deployment happens in .github/workflows/Documentation.yml
end
isinteractive() || main()
