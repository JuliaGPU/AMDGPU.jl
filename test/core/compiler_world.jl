using Test
using AMDGPU
using AMDGPU: @roc, ROCArray
using AMDGPU.Device: workitemIdx
import GPUCompiler

# The compiler runs in the world AMDGPU initialized in: methods added to it later are
# ignored by launches and reflection alike. `check_invocation` is called by AMDGPU before
# compiling, and `get_interpreter` by GPUCompiler.
const late_calls = Ref(0)
function GPUCompiler.get_interpreter(@nospecialize(job::AMDGPU.Compiler.HIPCompilerJob))
    late_calls[] += 1
    @invoke GPUCompiler.get_interpreter(job::GPUCompiler.CompilerJob)
end
function GPUCompiler.check_invocation(@nospecialize(job::AMDGPU.Compiler.HIPCompilerJob))
    late_calls[] += 1
    @invoke GPUCompiler.check_invocation(job::GPUCompiler.CompilerJob)
end

function count_late(f)
    late_calls[] = 0
    f()
    late_calls[]
end

# an IO type defined after AMDGPU was loaded
struct LateIO <: IO
    buf::IOBuffer
end
Base.unsafe_write(io::LateIO, p::Ptr{UInt8}, n::UInt) = unsafe_write(io.buf, p, n)
Base.write(io::LateIO, x::UInt8) = write(io.buf, x)

# a device overlay defined after AMDGPU was loaded
late_value(x) = x
AMDGPU.Device.@device_override late_value(x) = 2x

@testset "compiler world" begin
    x = ROCArray(Float32[1, 2, 3, 4])

    @testset "late compiler methods" begin
        tt = Tuple{typeof(AMDGPU.rocconvert(x))}
        job = GPUCompiler.CompilerJob(GPUCompiler.methodinstance(typeof(identity), tt),
                                      AMDGPU.compiler_config(AMDGPU.device()))
        # the late methods apply in the latest world
        @test count_late(() -> GPUCompiler.get_interpreter(job)) == 1
        @test count_late(() -> GPUCompiler.check_invocation(job)) == 1

        launch_kernel(x) = (@inbounds x[workitemIdx().x] += 1f0; return)
        @test count_late(() -> @roc groupsize=4 launch_kernel(x)) == 0
        @test Array(x) == [2, 3, 4, 5]

        kernel(x) = (@inbounds x[workitemIdx().x] *= 2f0; return)
        for code in (AMDGPU.code_typed, AMDGPU.code_warntype, AMDGPU.code_llvm,
                     AMDGPU.code_gcn)
            @test count_late() do
                code === AMDGPU.code_typed ? code(kernel, tt; kernel=true) :
                                             code(devnull, kernel, tt; kernel=true)
            end == 0
        end
        @test count_late(() -> @device_code_typed @roc launch=false kernel(x)) == 0
        @test count_late(() -> @device_code_warntype io=devnull @roc launch=false kernel(x)) == 0
        @test count_late(() -> @device_code_llvm io=devnull @roc launch=false kernel(x)) == 0
        @test count_late(() -> @device_code_gcn io=devnull @roc launch=false kernel(x)) == 0
        mktempdir() do dir
            @test count_late(() -> @device_code dir=dir @roc launch=false kernel(x)) == 0
        end
    end

    @testset "printing to a late IO" begin
        kernel(x) = (@inbounds x[workitemIdx().x] -= 1f0; return)
        tt = Tuple{typeof(AMDGPU.rocconvert(x))}
        for code in (AMDGPU.code_warntype, AMDGPU.code_llvm, AMDGPU.code_gcn)
            io = LateIO(IOBuffer())
            code(io, kernel, tt; kernel=true)
            @test !isempty(take!(io.buf))
        end
        io = LateIO(IOBuffer())
        @device_code_llvm io=io @roc launch=false kernel(x)
        @test occursin("define", String(take!(io.buf)))
    end

    @testset "late kernels and overlays" begin
        kernel(y, x) = (i = workitemIdx().x; @inbounds y[i] = late_value(x[i]); return)
        y = similar(x)
        @roc groupsize=4 kernel(y, x)
        @test Array(y) == 2 .* Array(x)
    end
end
