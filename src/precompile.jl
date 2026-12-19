using PrecompileTools: @compile_workload

# Compiling a GCN kernel requires being able to initialize the AMDGPU LLVM
# backend, and AMDGPU_LLVM_Backend_jll for code generation, so we only run the
# precompile workload when both are available, to be able to load this package
# also on systems where they aren't.
#
# This mirrors CUDA.jl's precompile workload: it warms up the GPUCompiler ->
# AMDGPU codegen pipeline during precompilation so that the first kernel launch
# at runtime doesn't have to JIT-compile the entire compiler. It does NOT need a
# GPU (or even the ROCm runtime to be discovered) -- it only uses LLVM.
if :AMDGPU in LLVM.backends() && AMDGPU_LLVM_Backend_jll.is_available()
    @compile_workload begin
        let
            function _precompile_kernel(a)
                i = workitemIdx().x
                @inbounds a[i] += 1.0f0
                return
            end

            # Build a device-free compiler config for a baseline GCN target.
            # `gfx1030` (RDNA2, wavefront 32) is a representative baseline that exercises
            # the full pipeline. GPU artifacts remain correctly partitioned by target ISA;
            # the reusable benefit here is precompiled host-side compiler machinery.
            #
            # NOTE: the ISA must be RDNA/CDNA, not pre-RDNA. The `wavefrontsize*`
            # LLVM features only exist on gfx10+, so pairing them with e.g. gfx900
            # (GCN3) yields an inconsistent target that miscompiles the
            # wavefront-sensitive exception/bounds-error path (manifests under
            # `--check-bounds=yes`/`--code-coverage`, where `@inbounds` is ignored).
            target = GPUCompiler.GCNCompilerTarget(;
                dev_isa="gfx1030", features="+wavefrontsize32,-wavefrontsize64")
            params = Compiler.HIPCompilerParams(false, true, true)
            config = GPUCompiler.CompilerConfig(target, params;
                kernel=true, name=nothing, always_inline=true)

            tt = Tuple{ROCDeviceArray{Float32, 1, AS.Global}}
            source = GPUCompiler.methodinstance(typeof(_precompile_kernel), tt)
            job = GPUCompiler.CompilerJob(source, config)

            # Before build 23.1.6+2, linking hung the exit of the precompilation worker on
            # Windows (#1083). Compat bounds cannot exclude a build, so check it here.
            linkable = !Sys.iswindows() ||
                pkgversion(AMDGPU_LLVM_Backend_jll) >= v"23.1.6+2"

            # On Julia < 1.12, GPU compilation during precompilation leaks foreign
            # MIs into native compilation, causing LLVM errors. Guard like CUDA.jl.
            @static if VERSION >= v"1.12-"
                if linkable
                    # Exercise the same compile-or-lookup path used by kernel launches, and
                    # attach its artifact to the package-image CI.
                    Compiler.compile_or_lookup(job)
                end

                # reflection compiles with stages of its own, which launches don't run
                GPUCompiler.code_llvm(devnull, job)
                GPUCompiler.code_native(devnull, job)

                # The compiles above populate the `DEVICE_LIBS` cache. At
                # precompile time `__init__` has NOT run, so `libdevice_libs`
                # is empty and the cache is filled with empty entries, which
                # would poison it for the runtime session (and baking real
                # entries in would hardcode absolute paths and duplicate the
                # bitcode blobs). Reset it and let it repopulate at runtime.
                empty!(Compiler.DEVICE_LIBS)
            end
        end
    end
end

# Kernel launch infrastructure that the workload above cannot reach, because it
# requires a live device (mirrors CUDA.jl's explicit precompile directives:
# `cufunction`, `link_kernel`, `compile_or_lookup`, and `cached_results`).
let HIPCompilerJob = Compiler.HIPCompilerJob
    precompile(Tuple{typeof(Compiler.hipfunction), typeof(identity), Type{Tuple{Nothing}}})
    # as called by `KernelInterface.kernel_function`
    precompile(Tuple{typeof(Compiler.hipfunction_link), Core.MethodInstance, HIPDevice,
                     NamedTuple{(:name,), Tuple{Nothing}}})
    precompile(Tuple{typeof(Compiler.hiplink), HIPCompilerJob,
        Vector{UInt8}, String, Vector{Symbol}, GPUCompiler.Relocations,
        Vector{GPUCompiler.ExceptionSite}})

    # GPUCompiler 2.0 caching pipeline (specialized for AMDGPU's results struct)
    precompile(Tuple{typeof(Compiler.compile_or_lookup), HIPCompilerJob})
    precompile(Tuple{typeof(GPUCompiler.cached_results),
        Type{Compiler.HIPResults}, HIPCompilerJob})
end

# Freeing an array, which otherwise compiles in the first garbage collection that frees one.
precompile(Tuple{typeof(pool_free), Managed{Mem.HIPBuffer}})

# Hot entry points of the bundled ROCm libraries, mirroring CUDA.jl's per-library
# precompile directives. These compile the (GPU-free) Julia wrappers so the first
# `A * B`, factorization, FFT plan, etc. doesn't pay full first-use compilation.
let RM   = (T) -> ROCArray{T, 2, Mem.HIPBuffer},
    RV   = (T) -> ROCArray{T, 1, Mem.HIPBuffer},
    RCSR = (T) -> rocSPARSE.ROCSparseMatrixCSR{T, Int32},
    RCSC = (T) -> rocSPARSE.ROCSparseMatrixCSC{T, Int32},
    RCOO = (T) -> rocSPARSE.ROCSparseMatrixCOO{T, Int32}

    # rocBLAS: handle creation, GEMM and high-level matmul.
    precompile(Tuple{typeof(rocBLAS.create_handle)})
    precompile(Tuple{typeof(rocBLAS.lib_state)})
    for T in (Float32, Float64, ComplexF32, ComplexF64)
        precompile(Tuple{typeof(rocBLAS.gemm!), Char, Char, T, RM(T), RM(T), T, RM(T)})
    end
    for T in (Float32, Float64)
        precompile(Tuple{typeof(*), RM(T), RM(T)})
        precompile(Tuple{typeof(LinearAlgebra.mul!), RM(T), RM(T), RM(T)})
    end

    # rocSOLVER: common factorizations.
    for T in (Float32, Float64)
        precompile(Tuple{typeof(rocSOLVER.getrf!), RM(T)})
        precompile(Tuple{typeof(rocSOLVER.geqrf!), RM(T)})
        precompile(Tuple{typeof(rocSOLVER.potrf!), Char, RM(T)})
    end

    # rocFFT: plan creation for common types.
    for T in (ComplexF32, ComplexF64)
        precompile(Tuple{typeof(rocFFT.plan_fft!), RM(T), Int})
    end
    for T in (Float32, Float64)
        precompile(Tuple{typeof(rocFFT.plan_rfft), RM(T), Int})
    end

    # rocRAND / random.
    precompile(Tuple{typeof(rand), Type{Float32}, Dims{2}})
    precompile(Tuple{typeof(Random.rand!), RM(Float32)})

    # rocSPARSE: handle creation, SpMV, SpMM, sparse-sparse gemm and sparse addition.
    precompile(Tuple{typeof(rocSPARSE.create_handle)})
    precompile(Tuple{typeof(rocSPARSE.lib_state)})
    for T in (Float32, Float64, ComplexF32, ComplexF64)
        # SpMV: sparse matrix × dense vector (covers A * x and mul!(y, A, x))
        precompile(Tuple{typeof(rocSPARSE.mv!), Char, T, RCSR(T), RV(T), T, RV(T), Char})
        # SpMM: sparse matrix × dense matrix (covers A * B and mul!(C, A, B))
        precompile(Tuple{typeof(rocSPARSE.mm!), Char, Char, T, RCSR(T), RM(T), T, RM(T), Char})
    end
    for T in (Float32, Float64)
        # SpGEMM: sparse × sparse matrix multiplication
        precompile(Tuple{typeof(rocSPARSE.gemm!), Char, Char, T, RCSR(T), RCSR(T), T, RCSR(T), Char})
        # geam: sparse matrix addition/subtraction (backing + and - on CSR matrices)
        precompile(Tuple{typeof(rocSPARSE.geam), T, RCSR(T), T, RCSR(T), Char})
        # High-level LinearAlgebra.mul! and * for sparse × dense vector
        precompile(Tuple{typeof(LinearAlgebra.mul!), RV(T), RCSR(T), RV(T)})
        precompile(Tuple{typeof(*), RCSR(T), RV(T)})
        # High-level LinearAlgebra.mul! and * for sparse × dense matrix
        precompile(Tuple{typeof(LinearAlgebra.mul!), RM(T), RCSR(T), RM(T)})
        precompile(Tuple{typeof(*), RCSR(T), RM(T)})
        # geam for CSC (used by CSC +/- overloads)
        precompile(Tuple{typeof(rocSPARSE.geam), T, RCSC(T), T, RCSC(T), Char})
    end

    # PR #937 – transpose/adjoint materialisation, triu/tril, kron.
    # _sptranspose / _spadjoint are the hot path behind `transpose(A) * x` and
    # `adjoint(A) * x` for sparse matrices: the SpMV/SpMM wrappers call them to
    # materialise the transposed/adjoint matrix before the rocSPARSE kernel.
    for T in (Float32, Float64, ComplexF32, ComplexF64)
        precompile(Tuple{typeof(GPUArrays._sptranspose), RCSR(T)})
        precompile(Tuple{typeof(GPUArrays._spadjoint), RCSR(T)})
        precompile(Tuple{typeof(GPUArrays._sptranspose), RCSC(T)})
        precompile(Tuple{typeof(GPUArrays._spadjoint), RCSC(T)})
    end
    for T in (Float32, Float64)
        # triu/tril for COO (linalg.jl)
        precompile(Tuple{typeof(LinearAlgebra.triu), RCOO(T), Int})
        precompile(Tuple{typeof(LinearAlgebra.tril), RCOO(T), Int})
        # kron for COO×COO and COO×Diagonal (linalg.jl)
        precompile(Tuple{typeof(LinearAlgebra.kron), RCOO(T), RCOO(T)})
    end
end

# Displaying an array, which the device-free workload above can't do, compiles for about
# 150 ms otherwise. The REPL displays on a `TTYTerminal`, which is part of Base on 1.12+.
let ios = @static isdefined(Base, :Terminals) ? (IOBuffer, Base.Terminals.TTYTerminal) :
                                               (IOBuffer,)
    for io in ios, N in (1, 2)
        precompile(Tuple{typeof(show), IOContext{io}, MIME"text/plain",
                         ROCArray{Float32, N, Mem.HIPBuffer}})
    end
end
