using Test
using AMDGPU
import GPUCompiler
import LLVM

@testset "Device library selection" begin
    for (dev_isa, wave64) in (("gfx1030", false), ("gfx90a", true), ("gfx1030", true))
        target = GPUCompiler.GCNCompilerTarget(; dev_isa)
        params = AMDGPU.Compiler.HIPCompilerParams(wave64, true, true)
        config = GPUCompiler.CompilerConfig(target, params; kernel=false)
        source = GPUCompiler.methodinstance(typeof(identity), Tuple{Float32})
        job = GPUCompiler.CompilerJob(source, config)
        libraries = GPUCompiler.device_libraries(job)
        @test first(libraries).name == :AMDGPU
        names = [library.name for library in libraries]
        @test allunique(names)
        @test findfirst(==(:opencl), names) < findfirst(==(:ocml), names) <
              findfirst(==(:ockl), names)
        isa_name = Symbol("oclc_isa_version_", replace(dev_isa, "gfx" => ""))
        isa_library = only(filter(library -> library.name == isa_name, libraries))
        @test isa_library.bitcode == AMDGPU.Compiler.locate_lib(String(isa_name))
        @test !isa_library.always_inline
        @test only(filter(library -> library.name == :ocml, libraries)).always_inline
        wave_name = Symbol("oclc_wavefrontsize64_", wave64 ? "on" : "off")
        @test wave_name in names
        @test !(Symbol("oclc_wavefrontsize64_", wave64 ? "off" : "on") in names)
    end
end

opencl_sin(value::Float32) =
    ccall("extern _Z3sinf", llvmcall, Float32, (Float32,), value)
opencl_global_id() =
    ccall("extern _Z13get_global_idj", llvmcall, UInt64, (UInt32,), UInt32(0))

@testset "Transitive ROCm imports" begin
    input = Float32[0, 0.5, 1, 2]
    @test Array(opencl_sin.(ROCArray(input))) ≈ sin.(input)
    function index_kernel(output)
        index = AMDGPU.Device.workitemIdx().x
        @inbounds output[index] = opencl_global_id()
        return
    end
    output = AMDGPU.zeros(UInt64, 4)
    @roc groupsize=4 gridsize=1 index_kernel(output)
    @test Array(output) == UInt64[0, 1, 2, 3]
    types = Tuple{AMDGPU.Device.ROCDeviceVector{UInt64, AMDGPU.Device.AS.Global}}
    ir = sprint(io -> AMDGPU.code_llvm(io, index_kernel, types;
                                      kernel=true, dump_module=true))
    @test !occursin("@__oclc_", ir)
    @test !occursin("call i32 @llvm.amdgcn.wavefrontsize", ir)
end

@testset "Convergent calls in divergent control flow" begin
    function divergent_lane(output)
        index = AMDGPU.Device.workitemIdx().x
        if iseven(index)
            result = AMDGPU.Device.activelane() + UInt32(100)
        else
            result = AMDGPU.Device.activelane() + UInt32(200)
        end
        @inbounds output[index] = result
        return
    end
    width = Int(AMDGPU.HIP.wavefrontsize(AMDGPU.device()))
    output = AMDGPU.zeros(UInt32, width)
    @roc groupsize=width gridsize=1 divergent_lane(output)
    expected = [(index - 1) ÷ 2 + (iseven(index) ? 100 : 200) for index in 1:width]
    # LLVM 15 merges the two `activelane` calls, which changes the lanes they count
    if LLVM.version() < v"16"
        @test_broken Array(output) == expected
    else
        @test Array(output) == expected
    end
end

@testset "Preparing library code" begin
    features = "+wavefrontsize32,-wavefrontsize64"
    target = GPUCompiler.GCNCompilerTarget(; dev_isa="gfx1030", features)
    params = AMDGPU.Compiler.HIPCompilerParams(false, true, true)
    config = GPUCompiler.CompilerConfig(target, params; kernel=false)
    source = GPUCompiler.methodinstance(typeof(identity), Tuple{Float32})
    job = GPUCompiler.CompilerJob(source, config)
    GPUCompiler.JuliaContext() do _
        LLVM.@dispose mod=parse(LLVM.Module, """
            declare i32 @llvm.amdgcn.wavefrontsize()
            define i32 @__ocml_fabs_f32() alwaysinline {
                %size = call i32 @llvm.amdgcn.wavefrontsize()
                ret i32 %size
            }
            define void @__ockl_hsa_signal_test() alwaysinline { ret void }
            define void @__ockl_dpp_test() "target-features"="+dpp" { ret void }
            """) begin
            # GPUCompiler can prepare the same code more than once
            GPUCompiler.prepare_device_ir!(job, mod)
            GPUCompiler.prepare_device_ir!(job, mod)
            @test occursin("ret i32 32", string(mod.functions["__ocml_fabs_f32"]))
            @test haskey(mod.functions["__ocml_fabs_f32"].function_attributes, :alwaysinline)
            @test !haskey(mod.functions["__ockl_hsa_signal_test"].function_attributes,
                          :alwaysinline)
            attrs = mod.functions["__ockl_dpp_test"].function_attributes
            @test LLVM.value(attrs["target-features"]) == "$features,+dpp"
            @test LLVM.verify(mod) === nothing
        end
    end
end

@testset "Library calls are inlined" begin
    function sin_kernel(output, x)
        @inbounds output[1] = sin(x)
        return
    end
    types = Tuple{AMDGPU.Device.ROCDeviceVector{Float32, AMDGPU.Device.AS.Global}, Float32}
    ir = sprint(io -> AMDGPU.code_llvm(io, sin_kernel, types; kernel=true, dump_module=true))
    @test !occursin("__ocml_sin_f32", ir)
end
