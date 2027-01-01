using AMDGPU: GPUCompiler

function prebuilt(f, args...; kwargs...)
    kw = values(kwargs)
    tt = Tuple{map(x -> typeof(AMDGPU.rocconvert(x)), args)...}
    variants = GPUCompiler.prebuild(AMDGPU.Compiler.KernelLinker{typeof(kw)},
        typeof(f), tt, Tuple{AMDGPU.HIP.HIPDevice,typeof(kw)})
    fun = GPUCompiler.load_prebuilt(variants, (AMDGPU.device(), kw))
    return AMDGPU.Runtime.HIPKernel{typeof(f),tt}(f, fun), variants
end

function prebuilt_write!(a)
    @inbounds a[AMDGPU.workitemIdx().x] = 42
    return
end
prebuilt_empty() = nothing
function prebuilt_hostcall(hc)
    AMDGPU.Device.hostcall!(hc)
    return
end
function prebuilt_print()
    AMDGPU.@rocprint "hello"
    return
end
function prebuilt_bounds(a)
    a[length(a) + 1] = 1
    return
end

@testset "prebuilt kernels" begin
    @test GPUCompiler.prebuilt_type(AMDGPU.Compiler.KernelLinker{typeof((;))}) ===
        Vector{AMDGPU.Compiler.PrebuiltKernel}
    arch = String(first(split(AMDGPU.HIP.gcn_arch(AMDGPU.device()), ':')))
    mktempdir() do dir
        write(joinpath(dir, "Project.toml"),
            "[deps]\nAMDGPU = \"21141c5a-9bdb-4563-92ae-f87d6854732e\"\n")
        write(joinpath(dir, "LocalPreferences.toml"),
            "[AMDGPU]\nprebuilt_arch = \"$arch\"\n")
        pushfirst!(LOAD_PATH, dir)
        try
            a = ROCArray(zeros(Int, 32))
            kernel, variants = prebuilt(prebuilt_write!, a)
            @test length(variants) == 1
            kernel(a; groupsize=32)
            AMDGPU.synchronize()
            @test Array(a) == fill(42, 32)
            kernel, _ = prebuilt(prebuilt_empty)
            kernel(; groupsize=1)
            AMDGPU.synchronize()
            for bound in (64, (8, 8))
                kernel, variants = prebuilt(prebuilt_write!, a; maxthreads=bound)
                @test length(variants) == 1
                kernel(a; groupsize=32)
                AMDGPU.synchronize()
                @test Array(a) == fill(42, 32)
            end
            for bound in (1, (1, 1))
                kernel, variants = prebuilt(prebuilt_write!, a; minthreads=bound)
                @test length(variants) == 1
                kernel(a; groupsize=32)
                AMDGPU.synchronize()
                @test Array(a) == fill(42, 32)
            end
            kw = (; wavefrontsize64=AMDGPU.HIP.wavefrontsize(AMDGPU.device()) == 64,
                unsafe_fp_atomics=false, atomic_memory_assumptions=false)
            _, variants = prebuilt(prebuilt_write!, a; kw...)
            @test length(variants) == (AMDGPU.Compiler.default_wavefrontsize64(arch) ? 4 : 8)
            for v in variants
                options = (; wavefrontsize64=v.wavefrontsize64,
                    unsafe_fp_atomics=v.unsafe_fp_atomics,
                    atomic_memory_assumptions=v.atomic_memory_assumptions)
                fun = GPUCompiler.load_prebuilt(variants, (AMDGPU.device(), options))
                @test fun === GPUCompiler.load_prebuilt(variants, (AMDGPU.device(), options))
                tt = Tuple{typeof(AMDGPU.rocconvert(a))}
                kernel = AMDGPU.Runtime.HIPKernel{typeof(prebuilt_write!),tt}(prebuilt_write!, fun)
                kernel(a; groupsize=32)
                AMDGPU.synchronize()
                @test Array(a) == fill(42, 32)
                for other in variants
                    if v.obj == other.obj
                        @test v.obj === other.obj
                    end
                end
            end
            @test_throws ArgumentError prebuilt(prebuilt_empty; name="x")
            @test_throws ArgumentError prebuilt(prebuilt_empty; typo=true)
            @test_throws ArgumentError prebuilt(prebuilt_empty; waves_per_eu=2)
            @test_throws ArgumentError prebuilt(prebuilt_empty; kernel=false)
            @test_throws ArgumentError prebuilt(prebuilt_print)
            @test_throws ArgumentError GPUCompiler.prebuild(
                AMDGPU.Compiler.KernelLinker{typeof((;))}, typeof(prebuilt_hostcall),
                Tuple{AMDGPU.Device.HostCall{Nothing,Tuple{}}},
                Tuple{AMDGPU.HIP.HIPDevice,typeof((;))})
            if Base.JLOptions().check_bounds != 2
                kernel, _ = prebuilt(prebuilt_bounds, a)
                kernel(a; groupsize=1)
                @test_throws AMDGPU.KernelException AMDGPU.synchronize()
            end
            other_arch = arch == "gfx942" ? "gfx1200" : "gfx942"
            write(joinpath(dir, "LocalPreferences.toml"),
                "[AMDGPU]\nprebuilt_arch = \"$other_arch\"\n")
            @test_throws ArgumentError prebuilt(prebuilt_empty)
        finally
            popfirst!(LOAD_PATH)
        end
    end
    @test_throws ArgumentError AMDGPU.Compiler.prebuilt_target(; archs=nothing)
    @test_throws ArgumentError AMDGPU.Compiler.prebuilt_target(; archs=[1])
    @test AMDGPU.Compiler.prebuilt_target(; archs=arch) == [arch]
end
