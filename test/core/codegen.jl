using Test
using AMDGPU
import GPUCompiler
import LLVM
using AMDGPU: Device, ROCArray, @roc, UnsafeAtomics
using AMDGPU.Device: sync_workgroup, workitemIdx, workgroupIdx, workgroupDim
using KernelAbstractions: @atomic

# compile for a GPU other than the local one
function compile_offline(f, tt, format; dev_isa="gfx90a", backend=:external,
                         unsafe_fp_atomics=true, atomic_memory_assumptions=true,
                         validate=true)
    wf64 = !startswith(dev_isa, "gfx1")
    features = wf64 ? "-wavefrontsize32,+wavefrontsize64" : "+wavefrontsize32,-wavefrontsize64"
    target = GPUCompiler.GCNCompilerTarget(; dev_isa, features, backend)
    params = AMDGPU.Compiler.HIPCompilerParams(wf64, unsafe_fp_atomics,
                                               atomic_memory_assumptions)
    config = GPUCompiler.CompilerConfig(target, params; kernel=true, always_inline=true,
                                        validate)
    job = GPUCompiler.CompilerJob(GPUCompiler.methodinstance(typeof(f), tt), config)
    GPUCompiler.JuliaContext() do _
        if format === :llvm
            mod, _ = GPUCompiler.compile(:llvm, job)
            ir = string(mod)
            LLVM.dispose(mod)
            ir
        else
            asm, meta = GPUCompiler.compile(:asm, job)
            LLVM.dispose(meta.ir)
            asm
        end
    end
end

@testset "Synchronization" begin
    function synckern()
        sync_workgroup()
        nothing
    end

    iob = IOBuffer()
    AMDGPU.code_gcn(iob, synckern, Tuple{}; kernel=true)
    @test occursin("s_barrier", String(take!(iob)))

    AMDGPU.code_llvm(iob, synckern, Tuple{}; kernel=true)
    @test count("fence syncscope(\"workgroup\") seq_cst", String(take!(iob))) == 2
end

@testset "Barriers with memory fence flags" begin
    import KernelInterface as KI

    function barrier_ker(a, flags)
        @inbounds a[1] = 1f0
        KI.barrier(flags)
        return
    end
    local_ker(a) = barrier_ker(a, KI.LOCAL_MEM_FENCE)
    global_ker(a) = barrier_ker(a, KI.GLOBAL_MEM_FENCE)
    both_ker(a) = barrier_ker(a, KI.LOCAL_MEM_FENCE | KI.GLOBAL_MEM_FENCE)
    tt = Tuple{AMDGPU.Device.ROCDeviceVector{Float32, AMDGPU.Device.AS.Global}}

    # a single flag narrows the fences to that memory, with an annotation
    for (ker, as) in ((local_ker, "local"), (global_ker, "global"))
        ir = compile_offline(ker, tt, :llvm)
        @test occursin(r"fence syncscope\(\"workgroup\"\) release, .*!mmra", ir)
        @test occursin(r"fence syncscope\(\"workgroup\"\) acquire, .*!mmra", ir)
        @test occursin("!{!\"amdgpu-as\", !\"$as\"}", ir)
        @test occursin("!{!\"amdgpu-synchronize-as\", !\"$as\"}", ir)
    end
    ir = compile_offline(both_ker, tt, :llvm)
    @test count("fence syncscope(\"workgroup\") seq_cst", ir) == 2
    @test !occursin("!mmra", ir)

    # on RDNA, a barrier that only orders local memory doesn't wait for the global store
    for dev_isa in ("gfx1030", "gfx1100")
        @test !occursin("s_waitcnt_vscnt", compile_offline(local_ker, tt, :asm; dev_isa))
        @test occursin("s_waitcnt_vscnt", compile_offline(global_ker, tt, :asm; dev_isa))
        @test occursin("s_waitcnt_vscnt", compile_offline(both_ker, tt, :asm; dev_isa))
    end
end

@testset "Synchronization scopes" begin
    # UnsafeAtomics' `device` scope has to reach LLVM as AMDGPU's `agent`
    function atomic_add_ker!(x)
        @inbounds @atomic x[1] += 1f0
        return
    end
    function agent_fence_ker()
        AMDGPU.UnsafeAtomics.fence(AMDGPU.UnsafeAtomics.seq_cst, AMDGPU.syncscope_agent)
        return
    end

    iob = IOBuffer()
    tt = Tuple{AMDGPU.Device.ROCDeviceVector{Float32, AMDGPU.Device.AS.Global}}
    AMDGPU.code_llvm(iob, atomic_add_ker!, tt; kernel=true)
    @test occursin(r"atomicrmw fadd .* syncscope\(\"agent\"\) seq_cst", String(take!(iob)))

    AMDGPU.code_llvm(iob, agent_fence_ker, Tuple{}; kernel=true)
    @test occursin("fence syncscope(\"agent\") seq_cst", String(take!(iob)))
end

@testset "Trapping" begin
    function trapkern()
        Device.trap()
        nothing
    end
    function debugtrapkern()
        Device.debugtrap()
        nothing
    end

    iob = IOBuffer()
    AMDGPU.code_gcn(iob, trapkern, Tuple{}; kernel=true)
    @test occursin("s_trap 2", String(take!(iob)))

    iob = IOBuffer()
    AMDGPU.code_gcn(iob, debugtrapkern, Tuple{}; kernel=true)
    @test occursin("s_trap 3", String(take!(iob)))
end

@testset "Hardware FP atomics" begin
    function atomic_fp_ker!(x)
        @inbounds @atomic x[1] += 1f0
        return
    end

    # `global_atomic_add_f32` only exists on CDNA (gfx908, gfx90a, gfx94x, gfx95x)
    # and RDNA3+ (gfx11+), see `FeatureAtomicFaddNoRtnInsts` in LLVM's AMDGPU.td.
    # Vega (gfx900-gfx906) and RDNA1/2 (gfx10xx) lack it, so LLVM must expand
    # the atomic to a CAS loop there.
    arch = first(split(AMDGPU.HIP.gcn_arch(AMDGPU.device()), ':'))
    gen = parse(Int, match(r"^gfx([0-9a-f]+)", arch).captures[1]; base=16)
    has_hw_fadd = 0x908 <= gen < 0x1000 || gen >= 0x1100

    for (T, fp) in ((Float32, "f32"),)
        iob = IOBuffer()
        tt = Tuple{AMDGPU.Device.ROCDeviceVector{T, AMDGPU.Device.AS.Global}}
        AMDGPU.code_gcn(iob, atomic_fp_ker!, tt; kernel=true)
        gcn = String(take!(iob))
        if has_hw_fadd
            @test occursin("global_atomic_add_$fp", gcn)
        else
            @test occursin("global_atomic_cmpswap", gcn)
            @test !occursin("global_atomic_add_$fp", gcn)
        end
    end
end

@testset "Unsafe FP atomics attribute" begin
    kern() = nothing
    function kernel_ir(; kwargs...)
        config = AMDGPU.Compiler.compiler_config(AMDGPU.device(); kernel=true, kwargs...)
        job = GPUCompiler.CompilerJob(GPUCompiler.methodinstance(typeof(kern), Tuple{}), config)
        sprint(io -> GPUCompiler.code_llvm(io, job; dump_module=true))
    end
    # like the denormal metadata, but for all FP atomics in the kernel
    @test occursin("\"amdgpu-unsafe-fp-atomics\"=\"true\"", kernel_ir())
    @test !occursin("amdgpu-unsafe-fp-atomics", kernel_ir(; unsafe_fp_atomics=false))
end

@testset "Launch bounds" begin
    bound_kern() = nothing
    k = @roc launch=false maxthreads=256 bound_kern()

    maxthreads = Ref{Cint}(0)
    AMDGPU.HIP.hipFuncGetAttribute(
        maxthreads, AMDGPU.HIP.HIP_FUNC_ATTRIBUTE_MAX_THREADS_PER_BLOCK, k.fun.handle)
    @test maxthreads[] == 256
    @test AMDGPU.HIP.max_threads_per_block(k.fun) == 256

    k(; groupsize=256)
    AMDGPU.synchronize()
    # exceeding the bound is undefined behavior; HIP rejects it at launch
    @test_throws AMDGPU.HIP.HIPError k(; groupsize=512)
end

@testset "Dimension reads stay scalar" begin
    # workgroupDim/workgroupIdx must lower to SMEM loads of the (hidden)
    # kernarg segment. Reading two or more dim components used to merge the
    # u16 dispatch-packet loads into an under-aligned vector load that could
    # only select per-wave VMEM.
    function dim_kern!(A)
        i = (workgroupIdx().x - 1) * workgroupDim().x + workitemIdx().x
        j = (workgroupIdx().y - 1) * workgroupDim().y + workitemIdx().y
        k = (workgroupIdx().z - 1) * workgroupDim().z + workitemIdx().z
        n = i + j + k
        # not `A[n] = n`: under --check-bounds=yes its exception path emits
        # private-memory buffer_loads on gfx90a
        n <= length(A) && unsafe_store!(pointer(A), Float32(n), n)
        return
    end

    iob = IOBuffer()
    tt = Tuple{AMDGPU.Device.ROCDeviceVector{Float32, AMDGPU.Device.AS.Global}}
    AMDGPU.code_gcn(iob, dim_kern!, tt; kernel=true)
    gcn = String(take!(iob))
    @test occursin("s_load", gcn)
    @test !occursin("global_load", gcn)
    @test !occursin("flat_load", gcn)
    @test !occursin("buffer_load", gcn)
end

@testset "Bounds checks for the precompiled target" begin
    # same configuration as the precompile workload, whose results the package image caches
    function oob_kern!(a)
        a[workitemIdx().x] += 1f0
        return
    end

    target = GPUCompiler.GCNCompilerTarget(;
        dev_isa="gfx1030", features="+wavefrontsize32,-wavefrontsize64")
    params = AMDGPU.Compiler.HIPCompilerParams(false, true, true)
    config = GPUCompiler.CompilerConfig(target, params;
        kernel=true, name=nothing, always_inline=true)
    tt = Tuple{AMDGPU.Device.ROCDeviceVector{Float32, AMDGPU.Device.AS.Global}}
    job = GPUCompiler.CompilerJob(GPUCompiler.methodinstance(typeof(oob_kern!), tt), config)
    asm = GPUCompiler.JuliaContext() do _
        asm, meta = GPUCompiler.compile(:asm, job)
        # the IR belongs to us: dispose of it, or it leaks along with the context
        LLVM.dispose(meta.ir)
        asm
    end
    # the exception path signals through an atomic compare-and-swap
    @test occursin("cmpswap", asm)
end

@testset "Local memory under --check-bounds=no" begin
    # local memory used to fault when `aligned_sizeof` wasn't constant-folded
    code = """
    using AMDGPU
    function lds_kernel!(a)
        i = workitemIdx().x
        s = @ROCStaticLocalArray(Float32, 64)
        s[i] = a[i]
        sync_workgroup()
        a[i] = s[i] + 1f0
        return
    end
    a = AMDGPU.ones(Float32, 64)
    @roc groupsize=64 lds_kernel!(a)
    print(sum(Array(a)))
    """
    cmd = `$(Base.julia_cmd()) --check-bounds=no --project=$(Base.active_project()) -e $code`
    out = read(cmd, String)
    @test out == "128.0"
end

@testset "Atomic metadata" begin
    function rmw_kernel(p, x, op, scope)
        UnsafeAtomics.modify!(p, op, x, UnsafeAtomics.monotonic, scope)
        return
    end
    # the pointer is loaded from memory, so the optimizer can't infer its address space
    function flat_rmw_kernel(pp, x, op, scope)
        UnsafeAtomics.modify!(unsafe_load(pp), op, x, UnsafeAtomics.monotonic, scope)
        return
    end
    function cas_kernel(p, x, scope)
        UnsafeAtomics.cas!(p, x, x, UnsafeAtomics.monotonic, UnsafeAtomics.monotonic, scope)
        return
    end

    rmw_tt(T, op, scope; as=AMDGPU.Device.AS.Global) =
        Tuple{Core.LLVMPtr{T,as}, T, typeof(op), typeof(scope)}

    atomic_lines(ir, inst) = filter(l -> occursin("= $inst ", l), split(ir, '\n'))
    has_md(line, name) = occursin("!amdgpu.$name ", line)
    memory_md(line) = has_md(line, "no.fine.grained.memory") && has_md(line, "no.remote.memory")
    no_memory_md(line) = !has_md(line, "no.fine.grained.memory") && !has_md(line, "no.remote.memory")

    @testset "memory assumptions" begin
        for (T, op) in ((Int32, max), (Int32, |), (Int64, +), (Float32, +), (Float64, -),
                        (Float32, UnsafeAtomics.fmax))
            for scope in (UnsafeAtomics.device, UnsafeAtomics.workgroup)
                ir = compile_offline(rmw_kernel, rmw_tt(T, op, scope), :llvm)
                rmw = only(atomic_lines(ir, "atomicrmw"))
                @test memory_md(rmw)

                ir = compile_offline(rmw_kernel, rmw_tt(T, op, scope), :llvm;
                                     atomic_memory_assumptions=false)
                @test no_memory_md(only(atomic_lines(ir, "atomicrmw")))
            end

            # the system scope is the escape hatch for fine-grained and remote memory
            ir = compile_offline(rmw_kernel, rmw_tt(T, op, UnsafeAtomics.system), :llvm)
            @test no_memory_md(only(atomic_lines(ir, "atomicrmw")))
        end

        # AMDGPU-specific scope names are passed on verbatim
        for (name, assumed) in (("agent-one-as", true), ("cluster", true),
                                ("cluster-one-as", true), ("one-as", false),
                                ("unknown-scope", false))
            scope = UnsafeAtomics.SyncScope(Symbol(name))
            # (GPUCompiler rejects unknown scopes when validating the IR)
            ir = compile_offline(rmw_kernel, rmw_tt(Int32, max, scope), :llvm;
                                 validate=name != "unknown-scope")
            rmw = only(atomic_lines(ir, "atomicrmw"))
            @test occursin("syncscope(\"$name\")", rmw)
            @test assumed ? memory_md(rmw) : no_memory_md(rmw)
        end

        ir = compile_offline(cas_kernel, Tuple{Core.LLVMPtr{Int32,1}, Int32, typeof(UnsafeAtomics.device)},
                             :llvm)
        @test no_memory_md(only(atomic_lines(ir, "cmpxchg")))
    end

    external = AMDGPU.Compiler.AMDGPU_LLVM_Backend_jll.is_available()
    # LLVM 22+ only (the external back-end) uses CAS loops without the metadata
    external && @testset "native integer atomics" begin
        for (op, inst) in ((max, "global_atomic_smax"), (|, "global_atomic_or"),
                           (-, "global_atomic_sub"))
            asm = compile_offline(rmw_kernel, rmw_tt(Int32, op, UnsafeAtomics.device), :asm)
            @test occursin(inst, asm)
            @test !occursin("cmpswap", asm)

            asm = compile_offline(rmw_kernel, rmw_tt(Int32, op, UnsafeAtomics.device), :asm;
                                  atomic_memory_assumptions=false)
            @test occursin("global_atomic_cmpswap", asm)
        end
    end

    @testset "native FP atomics with the in-process back-end" begin
        if :AMDGPU in LLVM.backends()
            asm = compile_offline(rmw_kernel, rmw_tt(Float32, +, UnsafeAtomics.device), :asm;
                                  backend=:inprocess)
            @test occursin("global_atomic_add_f32", asm)
            @test !occursin("cmpswap", asm)
        end
    end

    @testset "denormal mode" begin
        # (renamed to !atomic.ignore.denormal.mode in LLVM 24)
        ignores_denormals(T, op; kwargs...) = occursin(
            r"!(amdgpu|atomic)\.ignore\.denormal\.mode ", only(atomic_lines(
            compile_offline(rmw_kernel, rmw_tt(T, op, UnsafeAtomics.device), :llvm; kwargs...),
            "atomicrmw")))
        @test ignores_denormals(Float32, +)
        @test ignores_denormals(Float32, +; atomic_memory_assumptions=false)
        @test !ignores_denormals(Float32, +; unsafe_fp_atomics=false)
        @test !ignores_denormals(Float64, +)
        @test !ignores_denormals(Float32, -)
        @test !ignores_denormals(Int32, +)
    end

    # UnsafeAtomics only emits `atomicrmw usub_sat` with LLVM 20+
    Base.libllvm_version >= v"20" && @testset "flat usub_sat" begin
        # LLVM 22 couldn't select a native flat usub_sat on gfx10.3/gfx11 with the memory
        # assumptions (llvm/llvm-project#229442), which GPUCompiler works around, so they
        # are attached like for other operations
        flat_tt = Tuple{Core.LLVMPtr{Core.LLVMPtr{UInt32,0},1}, UInt32,
                        typeof(UnsafeAtomics.sub_sat), typeof(UnsafeAtomics.device)}
        ir = compile_offline(flat_rmw_kernel, flat_tt, :llvm; dev_isa="gfx1030")
        @test memory_md(only(atomic_lines(ir, "atomicrmw")))
        if external
            asm = compile_offline(flat_rmw_kernel, flat_tt, :asm; dev_isa="gfx1030")
            @test occursin("flat_atomic_cmpswap", asm)
        end

        global_tt = rmw_tt(UInt32, UnsafeAtomics.sub_sat, UnsafeAtomics.device)
        ir = compile_offline(rmw_kernel, global_tt, :llvm; dev_isa="gfx1030")
        @test memory_md(only(atomic_lines(ir, "atomicrmw")))
        if external
            asm = compile_offline(rmw_kernel, global_tt, :asm; dev_isa="gfx1030")
            @test occursin("global_atomic_csub", asm)
        end
    end
end

@testset "MFMA" begin
    # qualified, not through a local alias: a captured module makes the kernel non-isbits
    function mfma_kern(d, a, b, c, layout)
        x = Device.MFMA_CDNA.load_a(a, Int32(16), layout)
        y = Device.MFMA_CDNA.load_b(b, Int32(16), layout)
        z = Device.MFMA_CDNA.load_c(c, Int32(16), layout)
        Device.MFMA_CDNA.store_d(d, Device.MFMA_CDNA.mma(x, y, z), Int32(16), layout)
        return
    end
    mfma_tt(T, R, L) = Tuple{Core.LLVMPtr{R, 1}, Core.LLVMPtr{T, 1},
                             Core.LLVMPtr{T, 1}, Core.LLVMPtr{R, 1}, Type{L}}

    # gfx94x renamed the instructions
    variants = ((Float16, "16x16x16f16", "16x16x16_f16"),
                (AMDGPU.BFloat16, "16x16x16bf16.1k", "16x16x16_bf16"),
                (Float32, "16x16x4f32", "16x16x4_f32"))
    configs = Tuple{Symbol, String}[]
    if AMDGPU.Compiler.AMDGPU_LLVM_Backend_jll.is_available()
        append!(configs, (:external, isa) for isa in ("gfx908", "gfx90a", "gfx942", "gfx950"))
    end
    if :AMDGPU in LLVM.backends()
        push!(configs, (:inprocess, "gfx90a"))
    end
    for (backend, dev_isa) in configs, (T, op, renamed) in variants
        dev_isa == "gfx908" && T == AMDGPU.BFloat16 && continue
        suffix = dev_isa in ("gfx942", "gfx950") ? renamed : replace(op, '.' => '_')
        insn = "v_mfma_f32_$suffix"
        tt = mfma_tt(T, Float32, Device.MFMA_CDNA.ColMajor)
        asm = compile_offline(mfma_kern, tt, :asm; dev_isa, backend)
        @test count(insn, asm) == 1
        if dev_isa == "gfx90a"
            # cbsz, abid and blgp are zero, so no broadcasting
            ir = compile_offline(mfma_kern, tt, :llvm; dev_isa, backend)
            calls = filter(l -> occursin("call ", l) &&
                                occursin("@llvm.amdgcn.mfma.f32.$op(", l), split(ir, '\n'))
            @test length(calls) == 1 && occursin("i32 0, i32 0, i32 0)", only(calls))

            tt = mfma_tt(T, Float16, Device.MFMA_CDNA.RowMajor)
            asm = compile_offline(mfma_kern, tt, :asm; dev_isa, backend)
            @test count(insn, asm) == 1
        end
    end
end

@testset "waves_per_eu" begin
    wpe_kern() = nothing
    function wpe_ir(; kwargs...)
        config = AMDGPU.Compiler.compiler_config(AMDGPU.device(); kernel=true, kwargs...)
        job = GPUCompiler.CompilerJob(GPUCompiler.methodinstance(typeof(wpe_kern), Tuple{}), config)
        sprint(io -> GPUCompiler.code_llvm(io, job; dump_module=true))
    end
    @test occursin("\"amdgpu-waves-per-eu\"=\"4\"", wpe_ir(; waves_per_eu=4))
    @test !occursin("amdgpu-waves-per-eu", wpe_ir())

    @test_throws ArgumentError wpe_ir(; waves_per_eu=-1)

    k = @roc launch=false maxthreads=256 waves_per_eu=2 wpe_kern()
    k(; groupsize=256)
    AMDGPU.synchronize()
end

@testset "Float min/max" begin
    function minmax_kernel(p, x, y)
        unsafe_store!(p, min(x, y), 1)
        unsafe_store!(p, max(x, y), 2)
        return
    end

    # never ocml's NaN-ignoring llvm.minnum/maxnum, and llvm.minimum/maximum only
    # where Julia's LLVM expands them for every target (LLVM 19+)
    configs = Tuple{Symbol, String}[]
    if AMDGPU.Compiler.AMDGPU_LLVM_Backend_jll.is_available()
        append!(configs, (:external, isa) for isa in ("gfx90a", "gfx942", "gfx1200"))
    end
    if :AMDGPU in LLVM.backends()
        push!(configs, (:inprocess, "gfx90a"))
        LLVM.version() >= v"17" && push!(configs, (:inprocess, "gfx942"))
        LLVM.version() >= v"18" && push!(configs, (:inprocess, "gfx1200"))
    end
    for T in (Float16, Float32, Float64), (backend, dev_isa) in configs
        tt = Tuple{Core.LLVMPtr{T, AMDGPU.Device.AS.Global}, T, T}
        ir = compile_offline(minmax_kernel, tt, :llvm; dev_isa, backend)
        @test !occursin("llvm.minnum", ir) && !occursin("llvm.maxnum", ir)
        has_intrinsics = occursin("llvm.minimum", ir) && occursin("llvm.maximum", ir)
        @test has_intrinsics == (LLVM.version() >= v"19")

        asm = compile_offline(minmax_kernel, tt, :asm; dev_isa, backend)
        if T == Float32 && dev_isa == "gfx1200" && has_intrinsics
            # natively supported (on the SALU here, since the arguments are uniform)
            @test occursin(r"[sv]_minimum_f32", asm) && occursin(r"[sv]_maximum_f32", asm)
        end
    end
end

@testset "Device library target features" begin
    # an LLVM that doesn't know a target feature prints a warning each time it sees it, so
    # no feature the device libraries use may reach Julia's LLVM without it knowing it
    function library_features(drop::Bool)
        features = Set{String}()
        GPUCompiler.JuliaContext() do _
            for file in readdir(AMDGPU.libdevice_libs; join=true)
                endswith(file, ".bc") || continue
                mod = parse(LLVM.Module, read(file))
                for f in LLVM.functions(mod)
                    drop && AMDGPU.Compiler.drop_unknown_target_features!(f)
                    attrs = LLVM.function_attributes(f)
                    haskey(attrs, "target-features") || continue
                    union!(features, split(LLVM.value(attrs["target-features"]), ','))
                end
                LLVM.dispose(mod)
            end
        end
        return features
    end

    # LLVM writes the warnings to file descriptor 2
    function llvm_warnings(features)
        path, io = mktemp()
        try
            redirect_stderr(io) do
                triple = "amdgcn-amd-amdhsa"
                tm = LLVM.TargetMachine(LLVM.Target(; triple), triple; cpu="gfx942",
                    features=join(sort!(collect(features)), ','))
                LLVM.dispose(tm)
                Libc.flush_cstdio()
            end
        finally
            close(io)
        end
        return count("is not a recognized feature", read(path, String))
    end

    if isempty(AMDGPU.libdevice_libs) || :AMDGPU ∉ LLVM.backends()
        @test_skip false
    else
        unknown = AMDGPU.Compiler.UNKNOWN_TARGET_FEATURES
        all_features = library_features(false)
        @test !isempty(all_features)
        @test llvm_warnings(all_features) == length(intersect(unknown, chopprefix.(all_features, "+")))
        @test llvm_warnings(library_features(true)) == 0
    end

    @test isempty(AMDGPU.Compiler.unknown_target_features(v"23.1.6"))
    @test "dpp-wavefront-shifts" in AMDGPU.Compiler.unknown_target_features(v"20.1.8")
    @test "gws" ∉ AMDGPU.Compiler.unknown_target_features(v"20.1.8")
end
