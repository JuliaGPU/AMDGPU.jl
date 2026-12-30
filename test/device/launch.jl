using Test
using AMDGPU
import KernelInterface as KI
using AMDGPU: Device, Runtime, ROCArray, @roc, @ROCStaticLocalArray, HIPStream
using AMDGPU.Device: workitemIdx, workgroupIdx, workgroupDim, gridItemDim, gridGroupDim

@testset "Launch Options" begin
    kernel() = nothing

    # Group/grid size selection and aliases
    for (groupsize,gridsize) in (
        (1,1),
        (2,4),
        (1024,1024),

        ((1,1),(2,2)),
        ((1024,1),(1024,2)),

        ((1,1,1),(2,2,2)),
        ((1024,1,1),(1024,2,2)),

        ((1,1,1),2),
        (1,(1024,1,1)),
    )
        @roc groupsize=groupsize kernel()
        @roc groupsize=groupsize gridsize=gridsize kernel()
        @roc gridsize=gridsize kernel()
    end

    stream = AMDGPU.stream()
    @roc stream=stream kernel()
    AMDGPU.synchronize()

    # Non-default stream
    stream2 = HIPStream()
    @roc stream=stream2 kernel()
    AMDGPU.synchronize(stream2)

    # Group size validity
    @test_throws AMDGPU.HIP.HIPError @roc groupsize=0 kernel()
    @test_throws AMDGPU.HIP.HIPError @roc groupsize=1025 kernel()
    @test_throws AMDGPU.HIP.HIPError @roc groupsize=(1024, 2) kernel()
    @test_throws AMDGPU.HIP.HIPError @roc groupsize=(512, 2, 2) kernel()

    # No-launch
    host_kernel = @roc launch=false kernel()
    @test isa(host_kernel, Runtime.HIPKernel)
    @test_throws Exception eval(:(@roc launch=1 $kernel())) # TODO: ArgumentError
end

@testset "Kernel argument alignment" begin
    function kernel(x, y)
        if Int64(x) != y
            error("Fail!")
        end
        nothing
    end
    x = rand(UInt32)
    y = Int64(x)
    @roc kernel(x, y)
    AMDGPU.synchronize()
end

# https://github.com/JuliaGPU/AMDGPU.jl/issues/1002
@testset "Int128 layout matches the host" begin
    # a kernel argument with fields after an Int128
    function kernel(out, s)
        out[1] = s[1]
        out[2] = s[2]
        out[3] = s[3]
        return
    end
    s = (Int32(-7), typemax(Int128) - 3, Int64(42))
    out = ROCArray{Int128}(undef, 3)
    @roc kernel(out, s)
    @test Array(out) == [-7, typemax(Int128) - 3, 42]

    # device memory holding such values, as laid out by the host
    xs = [(Int32(i), Int128(i) << 70, Int64(-i)) for i in 1:4]
    @test Array(map(x -> x[1] + x[2] + x[3], ROCArray(xs))) == map(x -> x[1] + x[2] + x[3], xs)
end

# a callable object used as a kernel
struct StoreValue
    val::Float64
end
function (f::StoreValue)(a)
    a[1] = f.val
    return
end

@testset "Function/Argument Conversion" begin
    @testset "Callable object as kernel" begin
        a_dev = ROCArray([1.0])
        @roc StoreValue(2.0)(a_dev)
        @test Array(a_dev) == [2.0]
        # reuses the compiled kernel, with the new instance's state
        @roc StoreValue(3.0)(a_dev)
        @test Array(a_dev) == [3.0]
    end

    @testset "Closure as Argument" begin
        function kernel(closure)
            closure()
            nothing
        end
        function outer(a_dev, val)
            f() = a_dev[] = val
            @roc kernel(f)
        end

        a_dev = ROCArray([1.0])
        outer(a_dev, 2.0)
        @test Array(a_dev) == [2.0]
    end

    @testset "CPU array argument" begin
        kernel(a) = return
        a = ROCArray([1f0])
        b = [1f0]
        for f in (() -> @roc(kernel(b)), () -> a .+ b)
            err = try f(); nothing catch err; err end
            @test err isa ArgumentError
            @test occursin("ROCArray", sprint(showerror, err))
        end
    end
end

@testset "Captured arrays" begin
    copy_first(dst, src) = (dst[1] = src[1]; return)
    copy_from(src) = dst -> copy_first(dst, src)

    # a kernel keeps the arrays it captures alive
    dst = ROCArray([0f0])
    @noinline function capturing_kernel()
        src = ROCArray([1f0])
        kernel = @roc launch=false copy_from(src)(dst)
        return kernel, WeakRef(src)
    end
    kernel, src = capturing_kernel()
    GC.gc(true)
    @test src.value !== nothing
    kernel(dst)
    @test Array(dst) == [1f0]

    # captures are converted again at every launch, but can't change the kernel's type
    scale = Ref(2f0)
    kernel = @roc launch=false (dst -> (dst[1] = scale[]; return))(dst)
    scale[] = 3f0
    kernel(dst)
    @test Array(dst) == [3f0]
    T = Ref{DataType}(Int32)
    kernel = @roc launch=false (dst -> (dst[1] = sizeof(T[]); return))(dst)
    T[] = Int64
    @test_throws MethodError kernel(dst)

    # launches are ordered after other uses of captured arrays
    function slow_write(a, n)
        x = 0.5f0
        for _ in 1:n
            x = 3.7f0 * x * (1f0 - x)   # chaotic, so that the loop can't be folded
        end
        a[1] = x == 7f0 ? 2f0 : 1f0
        return
    end
    write_zero(a) = (a[1] = 0f0; return)
    stream = HIPStream()
    launch_roc(dst, src) = @roc stream=stream copy_from(src)(dst)
    launch_kernel(dst, src) = (@roc launch=false copy_from(src)(dst))(dst; stream)
    launch_ki(dst, src) =
        (KI.@launch ROCBackend() launch=false copy_from(src)(dst))(dst; ndrange=1, stream)
    for launch in (launch_roc, launch_kernel, launch_ki)
        # compile up front, so that compiling during the test can't outlast the delay
        launch(ROCArray([0f0]), ROCArray([0f0]))
        @roc slow_write(ROCArray([0f0]), 1)

        # `dst` is only used on `stream`, so that it doesn't order the launch by itself
        src = ROCArray([0f0])
        dst = ROCArray{Float32}(undef, 1)
        @roc stream=stream write_zero(dst)
        AMDGPU.synchronize()
        AMDGPU.synchronize(stream)
        @roc slow_write(src, 30_000_000)
        launch(dst, src)
        @test src.buf[].stream === stream
        AMDGPU.synchronize(stream)
        @test Array(dst) == [1f0]
    end
end

@testset "Many arguments" begin
    # more arguments than Julia splats or maps over without falling back to dynamic calls
    params = [Symbol(:x, i) for i in 1:40]
    @eval function many_args_kernel(out, $(params...))
        out[1] = $(foldl((a, b) -> :($a + $b), params))
        return
    end
    @eval many_args_launch(out) = @roc many_args_kernel(out, $(1:40...))
    @eval many_args_call(kernel, out) = kernel(out, $(1:40...); groupsize=1)

    few_args_kernel(out, x) = (out[1] = x; return)
    few_args_launch(out) = @roc few_args_kernel(out, 1)
    few_args_call(kernel, out) = kernel(out, 1; groupsize=1)

    out = ROCArray([0])
    kernel = Base.invokelatest(many_args_launch, out)
    @test Array(out)[1] == sum(1:40)
    @test Base.invokelatest(many_args_call, kernel, out) === nothing
    @test Array(out)[1] == sum(1:40)

    # launching should not be much more expensive than with few arguments
    # (Julia 1.11 and older allocate a little per argument)
    Base.invokelatest() do
        @inferred many_args_launch(out)
        few_kernel = few_args_launch(out)
        few_args_call(few_kernel, out)
        @test @allocated(many_args_launch(out)) <= @allocated(few_args_launch(out)) + 40*32
        @test @allocated(many_args_call(kernel, out)) <=
              @allocated(few_args_call(few_kernel, out)) + 40*32
    end
end

if length(AMDGPU.devices()) > 1
    @testset "Multi-GPU" begin
        dev = AMDGPU.device()

        AMDGPU.device!(AMDGPU.devices()[2])
        @roc identity(nothing)

        AMDGPU.device!(dev)
        @roc identity(nothing)
    end
else
    @warn "Only 1 GPU detected; skipping multi-GPU tests"
    @test_skip "Multi-GPU"
end

@testset "Launch Configuration" begin
    function f(x)
        x[1] = 1
        return
    end
    x = ROCArray([1])
    kern = @roc launch=false f(x)
    occ = AMDGPU.launch_configuration(kern)
    @test occ isa NamedTuple
    @test haskey(occ, :groupsize) && haskey(occ, :gridsize)
    # This kernel has no occupancy constraints
    @test occ.groupsize == AMDGPU.Device._max_group_size

    # the configuration without dynamic shared memory is cached, which must not change it
    for kern in (kern, @roc launch=false maxthreads=256 f(x))
        for max_block_size in (0, 1, 31, 32, 33, 100, 256, 257, 1000, 1024, 2048)
            @test AMDGPU.HIP.launch_configuration(kern.fun; max_block_size) ==
                  NamedTuple{(:gridsize, :groupsize)}(
                      AMDGPU.HIP.query_launch_configuration(kern.fun, 0, max_block_size))
        end
    end

    # TODO
    # @testset "Automatic groupsize selection" begin
    #     function groupsize_kernel(A)
    #         A[1] = workgroupDim().x
    #         nothing
    #     end
    #     A = AMDGPU.ones(Int, 1)
    #     kern = @roc launch=false groupsize_kernel(A)
    #     # Verify first that there are no occupancy constraints
    #     @test AMDGPU.launch_configuration(kern).groupsize == AMDGPU.Device._max_group_size
    #     @roc groupsize=:auto groupsize_kernel(A)
    #     @test Array(A)[1] == AMDGPU.Device._max_group_size
    # end

    # TODO Come up with more robust test.
    # @testset "Local memory" begin
    #     function f(X)
    #         Y = @ROCStaticLocalArray(Float32, 16)
    #         # N.B. Use unsafe accesses to avoid bounds checks from `--check-bounds=yes`
    #         unsafe_store!(Y.ptr, unsafe_load(X.ptr))
    #         return
    #     end

    #     RX = ROCArray(rand(Float32, 1))
    #     # Test that localmem is properly accounted for
    #     occ1 = AMDGPU.launch_configuration(@roc launch=false f(RX))
    #     occ2 = AMDGPU.launch_configuration(@roc launch=false f(RX); shmem=65536 ÷ 2)
    #     @test occ1 != occ2
    # end
end

if VERSION >= v"1.12-" && !iszero(AMDGPU.HIP.properties(AMDGPU.device()).cooperativeLaunch)
    @testset "Cooperative Groups" begin
        function test_kernel!(x)
            block_row, block_col = workgroupIdx().x, workgroupIdx().y

            for diag in 2:(gridGroupDim().x + gridGroupDim().y)
                if block_row + block_col == diag
                    if diag == 2
                        x[block_col, block_row] = 1
                    else
                        x[block_col, block_row] = 0
                        for I in CartesianIndices(x)
                            i, j = Tuple(I)
                            i + j == diag - 1 || continue
                            x[block_col, block_row] += x[I]
                        end
                    end
                end
                AMDGPU.Device.sync_grid()
            end

            return nothing
        end

        n = 4
        x = ROCArray{Int}(undef, n, n)
        @roc groupsize = (1, 1, 1) gridsize = (n, n, 1) cooperative = true test_kernel!(x)
        @test Array(x) == [1 1 2 6; 1 2 6 24; 2 6 24 72; 6 24 72 144]
    end
end

# a struct that isn't converted, here for lack of `Adapt.@adapt_structure`
struct UnadaptedHolder{A}
    a::A
end

@testset "Arguments that are not bitstypes" begin
    function kernel(h)
        @inbounds h.a[1] = 1
        return
    end
    holder = UnadaptedHolder(AMDGPU.zeros(Float32, 4))
    # reported before compiling, which could take forever for such arguments
    t = @elapsed @test_throws "passing non-bitstype argument" @roc kernel(holder)
    @test t < 60
end
