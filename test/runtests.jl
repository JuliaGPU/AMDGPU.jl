using AMDGPU
using AMDGPU: Device, Runtime, @allowscalar
import AMDGPU.Device: HostCallHolder, hostcall!

using ParallelTestRunner
using Test

import Pkg
import InteractiveUtils

AMDGPU.allowscalar(false)

# Force 4 workers if running on buildkite
if parse(Bool, get(ENV, "BUILDKITE", "false"))
    if !any(startswith("--jobs"), ARGS)
        push!(ARGS, "--jobs=4")
    end
end

# Default to 4 workers if running on machine with <= 32GB RAM and not on CI
if !any(startswith("--jobs"), ARGS) && (Sys.total_memory() <= 32*2^30)
   push!(ARGS, "--jobs=4")
end

@info "System information:\n"
InteractiveUtils.versioninfo()
AMDGPU.versioninfo()

# Autodiscovered tests
testsuite = find_tests(@__DIR__)

include("setup.jl")
delete!(testsuite, "setup")
delete!(testsuite, "helpers")

## GPUArrays test suite
for name in keys(TestSuite.tests)
    testsuite["gpuarrays/$name"] = :(TestSuite.tests[$name](AMDGPU.ROCArray))
end

# Filter tests for HIP libraries that are not available.
for (lib, pred) in [
    :MIOpen    => name -> startswith(name, "hip_dnn/"),
    :rocsparse => name -> startswith(name, "hip_rocsparse/"),
    :rocblas   => name -> startswith(name, "hip_rocarray/blas"),
    :rocfft    => name -> name == "hip_rocarray/fft",
    :rocrand   => name -> name == "hip_rocarray/random",
    :rocsolver => name -> startswith(name, "hip_rocarray/solver/"),
    :hiptensor => name -> startswith(name, "hiptensor/"),
]
    if !AMDGPU.functional(lib)
        @info "$lib is unavailable, skipping related tests."
        filter!(((name, _),) -> !pred(name), testsuite)
    end
end

@info "Available tests:\n" * join(sort(collect(keys(testsuite))), "\n")

args = parse_args(ARGS)

# Don't run Enzyme tests by default
if filter_tests!(testsuite, args)
    delete!(testsuite, "enzyme_tests")
end

if any(name -> startswith(name, "enzyme"), keys(testsuite))
    @info "Running Enzyme tests\n"
    Pkg.add(["EnzymeCore", "Enzyme"])
end

# Hostcall tests must run on main thread (not in parallel workers). To be addressed by https://github.com/JuliaTesting/ParallelTestRunner.jl/issues/77
delete!(testsuite, "device/hostcall")
delete!(testsuite, "device/output")

const init_worker_code = quote
    include($(joinpath(@__DIR__, "setup.jl")))
end

# Code to run in each test's sandbox module before running the test
const init_code = quote
    include($(joinpath(@__DIR__, "helpers.jl")))
end

runtests(AMDGPU, args; testsuite, init_code, init_worker_code)

# Hostcall tests must run on main thread (not in parallel workers). To be addressed by https://github.com/JuliaTesting/ParallelTestRunner.jl/issues/77
if any(name -> startswith(name, "core"), keys(testsuite))
    @info "Testing `Hostcalls` on the main thread."
    @testset "Hostcalls" begin
        include("device/hostcall.jl")
        include("device/output.jl")
    end
end
