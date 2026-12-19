# Set-up shared by the tests, run once per worker process (and by `runtests.jl` itself).
# Defining `TestSuite` here rather than in every test's sandbox module lets the tests that
# run on a worker reuse its code, instead of each test evaluating and compiling it again.

using AMDGPU
import GPUArrays

# GPUArrays has a test suite that isn't part of the package; include it directly.
include(joinpath(pkgdir(GPUArrays), "test", "testsuite.jl"))

const eltypes = [Int16, Int32, Int64, Int128,
                 Float16, Float32, Float64,
                 ComplexF16, ComplexF32, ComplexF64,
                 Complex{Int16}, Complex{Int32}, Complex{Int64}]
TestSuite.supported_eltypes(::Type{<:AMDGPU.ROCArray}) = eltypes
