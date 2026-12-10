# Device and host pointer types for the arguments of the library wrappers, from the
# metadata of the ROCm Fortran bindings generator (ROCm/rocm-fortran-generator).
#
# The Fortran generator classifies the pointer arguments of every function it binds: a
# data buffer, a pointer to one value on the host, on the device, or on either as the
# handle's pointer mode says, an array of device pointers, an output handle, ... Part of
# this comes from its per-library metadata (`src/<lib>/metadata/<lib>.toml`), the rest
# from defaults it derives from the C signatures (`signature_defaults` and the workspace
# names in `src/common/metadata.jl`). This script runs the generator's own parser and
# rules on the headers, maps each classification to a Julia pointer type, and writes the
# arguments whose type would change, in the format of `argtypes.jl`, to
# `gen/<lib>/<lib>-rocptr-argtypes.toml`:
#
#     buffer                       ROCPtr{T}       data in device memory
#     scalar-pointer-mode          RefOrROCRef{T}  one value, host or device per pointer mode
#     scalar-device                ROCPtr{T}       one value in device memory (as CUDA.jl's devInfo)
#     scalar-host, T** output      Ref{T}          one value or handle in host memory
#     array of device pointers     ROCPtr{Ptr{T}}  `T* const x[]` of rocBLAS and rocSOLVER
#
# plus a few rules the Fortran metadata cannot express (`RULES` and `decide` below), such
# as the results of the batched rocBLAS reductions, which are host or device arrays per
# pointer mode (PtrOrROCPtr{T}), the outputs that receive the address of device memory
# (`hipMalloc`, Ref{ROCPtr{Cvoid}}) and the host arrays of device pointers (rocFFT's
# buffers and callback data, Ptr{ROCPtr{Cvoid}}). The untyped pointers that may be either host or device memory
# (`hipMemcpy`, managed memory) are PtrOrROCPtr{Cvoid}. Arguments left as `Ptr` are host arrays,
# strings and callbacks.
#
# Nullable arguments. `C_NULL` passed where a ccall expects a `Ref{T}` is not a null pointer:
# it is boxed, and C receives the address of the box. So an argument that the Fortran
# metadata marks `nullable` never becomes a `Ref{T}` or a `RefOrROCRef{T}`. It keeps its
# `Ptr{T}` (no entry), and an output of a device pointer becomes `Ptr{ROCPtr{Cvoid}}`
# instead of `Ref{ROCPtr{Cvoid}}`. `ROCPtr{T}` and `PtrOrROCPtr{T}` stay, since they convert
# `C_NULL` (host) or `ROC_NULL` (device) to a null pointer: the ROCPtr change has to make sure
# that `ROCPtr` accepts `ROC_NULL` there. This is `nullable_safe` below.
#
# These files are not read by the generators yet: they are meant for the change that
# introduces the `ROCPtr` types, which can then merge them into the `api` section of the
# generator options, function by function and position by position, the entries written
# by hand in `<lib>-generator.toml` taking precedence.
#
# The tables in this repository were written from rocm-fortran-generator 8dcb78e (its
# main branch on 2026-12-06) and the ROCm 10.2 headers, the ones the wrappers come from.
#
# Usage, with a checkout of the Fortran generator and the ROCm headers the wrappers are
# generated from:
#
#     FORTRAN_GENERATOR=/path/to/rocm-fortran-generator ROCM_PATH=/opt/rocm \
#         julia --project=$FORTRAN_GENERATOR/src gen/rocptr_argtypes.jl [--report=file] [library...]
#
# Without arguments, the tables of all libraries are written. `--report` writes the
# decision for every pointer argument.

include(joinpath(@__DIR__, "argtypes.jl"))

const FORTRAN_GENERATOR = get(ENV, "FORTRAN_GENERATOR") do
    error("set FORTRAN_GENERATOR to a checkout of ROCm/rocm-fortran-generator")
end
const ROCM_PATH = get(ENV, "ROCM_PATH", "/opt/rocm")
const REPO = normpath(joinpath(@__DIR__, ".."))

# the wrappers of each library, and the Fortran generator's name for it
const LIBRARIES = Dict(
    "hip" => "src/hip/libhip.jl",
    "rocblas" => "src/blas/librocblas.jl",
    "rocsolver" => "src/solver/librocsolver.jl",
    "rocsparse" => "src/sparse/librocsparse.jl",
    "rocfft" => "src/fft/librocfft.jl",
    "rocrand" => "src/rand/librocrand.jl",
)

# libraries whose `T*` arguments are device data, and whose alpha/beta follow a pointer mode
const DEVICE_DATA = ("rocblas", "rocsolver", "rocsparse")
const POINTER_MODE = ("rocblas", "rocsparse")

# ---------------------------------------------------------------------------------------
# the wrappers, as Clang.jl wrote them
# ---------------------------------------------------------------------------------------

function find_ccall(ex)
    ex isa Expr || return nothing
    Meta.isexpr(ex, :macrocall) && ex.args[1] in (Symbol("@ccall"), Symbol("@gcsafe_ccall")) &&
        return ex
    for a in ex.args
        r = find_ccall(a)
        r === nothing || return r
    end
    return nothing
end

"""
    wrapped_functions(path) -> Vector{Pair{String,Vector{Pair{Symbol,Any}}}}

The C functions that the wrappers in `path` call, with their arguments as
`name => type`, in order.
"""
function wrapped_functions(path)
    fns = Pair{String,Vector{Pair{Symbol,Any}}}[]
    for ex in Meta.parseall(read(path, String)).args
        cc = find_ccall(ex)
        cc === nothing && continue
        call = cc.args[end].args[1]                     # lib.f(args...)
        name = String(call.args[1].args[2].value)
        push!(fns, name => [a.args[1] => a.args[2] for a in call.args[2:end]])
    end
    return fns
end

# the types the wrappers declare without fields (`mutable struct T end`, `const T = Cvoid`):
# a `Ref` to one would pass the address of a Julia object
function opaque_types(path)
    text = read(path, String)
    return Set{Any}([:Cvoid; [Symbol(something(m.captures...)) for m in
                              eachmatch(r"^(?:mutable struct (\w+) end|const (\w+) = Cvoid)$"m, text)]])
end

# the types the wrappers define as pointers (handles)
function pointer_typedefs()
    text = join((read(joinpath(REPO, path), String) for path in values(LIBRARIES)), "\n")
    handles = Set(Symbol(m.captures[1]) for m in eachmatch(r"^const (\w+) = Ptr\{"m, text))
    # and their aliases, `const rocsolver_handle = rocblas_handle`
    for m in eachmatch(r"^const (\w+) = (\w+)$"m, text)
        Symbol(m.captures[2]) in handles && push!(handles, Symbol(m.captures[1]))
    end
    return handles
end

isptr(t) = Meta.isexpr(t, :curly) && t.args[1] === :Ptr

# HIP's `void*` typedef for device memory, which a few functions use for host memory too
const DEVICEPTR_TYPEDEFS = (:hipDeviceptr_t,)

# ---------------------------------------------------------------------------------------
# the Fortran generator's view of the same functions
# ---------------------------------------------------------------------------------------

"""
    fortran_generator(lib) -> Module

The Fortran generator of `lib`: its `src/<lib>/generator.jl`, evaluated in a module of
its own (as the generator's `explain_metadata.jl` does).
"""
function fortran_generator(lib)
    ENV["ROCM_FORTRAN_HIP_INCLUDE"] = ""
    m = Module(Symbol("fortran_", lib))
    Core.eval(m, :(include(p) = Base.include($m, p)))
    Base.include(m, joinpath(FORTRAN_GENERATOR, "src", lib, "generator.jl"))
    return m
end

"""
    fortran_library(m, lib) -> (funcs, metadata)

Parse the headers of `lib` as its Fortran generator `m` does: its `main` is handed
`library_funcs`, so its Clang hooks apply and nothing is generated. The signature
defaults are then added to the metadata, as `gen_files` does.
"""
function fortran_library(m, lib)
    inc = joinpath(ROCM_PATH, "include")
    L = Base.CoreLogging
    cfg, funcs, _ = L.with_logger(L.SimpleLogger(stderr, L.Warn)) do
        m.main((dir; kw...) -> m.library_funcs(dir; include_dir=inc, kw...))
    end
    md = m.load_metadata(joinpath(FORTRAN_GENERATOR, "src", lib, "metadata", "$lib.toml"))
    L.with_logger(L.SimpleLogger(stderr, L.Error)) do
        m.apply_signature_defaults!(md, funcs, m.DefaultRules(cfg))
    end
    return Dict(f.name => f for f in funcs), md
end

# What the Fortran generator says of one argument.
struct FortranArg
    ctype::String
    shape::Symbol           # :typed, :ptrarray, :slot, :struct, :funptr, :untyped, :value
    kinds::Vector{String}   # the metadata values, its table's or the signature defaults'
    origin::String          # "table", "default", "workspace", "c-type"
end

function fortran_arg(m, md, f, a)
    ct = a.ctype
    shape = if a.ftype == "type(c_funptr)"
        :funptr
    elseif a.suffix == "(*)"
        :typed
    elseif a.ftype == "type(c_ptr)" && a.suffix == ", value" &&
           (endswith(ct, "]") || occursin(r"\*\s*const\s*\*", ct))
        :ptrarray
    elseif a.ftype == "type(c_ptr)" && a.suffix == ""
        :slot
    elseif startswith(a.ftype, "type(") && a.suffix == ""
        :struct
    elseif a.ftype == "type(c_ptr)" && a.suffix == ", value"
        :untyped
    else
        :value
    end
    get_(d) = a.name in m.meta_get(d, f.name, Set{String}())
    hit = m.applying_table(md, f.name)
    table = hit === nothing ? Dict{String,Any}() :
            Dict{String,Any}(m.safe_argname(String(k)) => v for (k, v) in hit[2])
    if haskey(table, a.name)
        v = table[a.name]
        return FortranArg(ct, shape, v isa AbstractString ? [v] : String.(v), "table")
    end
    kinds = String[]
    if get_(md.devonly)
        push!(kinds, "scalar-device")
    elseif get_(md.ptrmode)
        push!(kinds, "scalar-pointer-mode")
    elseif get_(md.scalar)
        push!(kinds, "scalar-host")
    end
    get_(md.devptr) && push!(kinds, "devptr")
    isempty(kinds) || return FortranArg(ct, shape, kinds, "default")
    shape == :typed && m.is_workspace_name(a.name) &&
        return FortranArg(ct, shape, ["buffer"], "workspace")
    return FortranArg(ct, shape, String[], "c-type")
end

# ---------------------------------------------------------------------------------------
# what the Fortran metadata does not say
# ---------------------------------------------------------------------------------------

const PTR_OR_ROCPTR = "PtrOrROCPtr"
const KEPT_HOST = "kept: host memory (documented)"
const DEVICE = "julia: device memory (documented)"
const PER_MODE = "julia: host or device per pointer mode (documented)"

# Arguments that the Fortran bindings take as an untyped `type(c_ptr)` (a `void*`, an
# array of pointers, a pointer to a struct) and so need no answer from the metadata, and
# those whose memory the metadata does not describe for Julia (host arrays it calls
# buffers, outputs of device pointers), as (shapes, function regex, argument regex, type,
# category), the first match winning. They take precedence over the metadata, except for
# function pointers. `nothing` keeps the type of Clang.jl.
const ANY = (:typed, :untyped, :slot, :struct, :ptrarray)
const RULES = Dict(
    "rocblas" => [
        # the sizes, operations and leading dimensions of each group are read on the host
        ((:typed,), r"^rocblas_[sd]?gemm_grouped_batched(_ex)?(_64)?$",
         r"^(transa_array|transb_array|[mnk]_array|ld[abcd]_array|group_size)$", nothing,
         "kept: host array, one value per group (documented)"),
        ((:typed,), r"^rocblas_[sd]gemm_grouped_batched(_64)?$", r"^(alpha|beta)_array$",
         PTR_OR_ROCPTR, "julia: one scalar per group, host or device per pointer mode (documented)"),
        # rotmg writes param where the pointer mode says, rotm_strided_batched reads it
        # from the device only
        ((:typed,), r"^rocblas_[sd]rotmg(_strided_batched)?(_64)?$", r"^param$", PTR_OR_ROCPTR, PER_MODE),
        ((:ptrarray,), r"^rocblas_[sd]rotmg_batched(_64)?$", r"^param$", PTR_OR_ROCPTR,
         "julia: array of pointers, per pointer mode (documented)"),
        ((:typed,), r"^rocblas_[sd]rotm_strided_batched(_64)?$", r"^param$", "ROCPtr",
         "julia: device memory in either pointer mode (documented)"),
        ((:untyped,), r"^rocblas_rot\w*_ex(_64)?$", r"^(c|s)$", PTR_OR_ROCPTR, PER_MODE),
        ((:untyped,), r"_ex(_64)?$", r"^(alpha|beta|result|results|alpha_array|beta_array)$",
         PTR_OR_ROCPTR, PER_MODE),
        ((:untyped,), r"_ex(_64)?$", r"^(a|b|c|d|x|y|A|B|C|D|invA)$", "ROCPtr", DEVICE),
        ((:untyped,), r"^rocblas_set_(matrix|vector)(_async)?(_64)?$", r"^(b|y)$", "ROCPtr", DEVICE),
        ((:untyped,), r"^rocblas_get_(matrix|vector)(_async)?(_64)?$", r"^(a|x)$", "ROCPtr", DEVICE),
        ((:untyped,), r"^rocblas_set_(matrix|vector)(_async)?(_64)?$", r"^(a|x)$", nothing, KEPT_HOST),
        ((:untyped,), r"^rocblas_get_(matrix|vector)(_async)?(_64)?$", r"^(b|y)$", nothing, KEPT_HOST),
        ((:untyped,), r"^rocblas_set_workspace$", r"^addr$", "ROCPtr", DEVICE),
        ((:untyped,), r"^rocblas_pointer_to_mode$", r"^ptr$", nothing, "kept: host or device memory"),
    ],
    "rocsolver" => [
        # bound by the rocBLAS module of the Fortran bindings, so not parsed here
        ((:untyped,), r"^rocsolver_set_(matrix|vector)$", r"^(b|y)$", "ROCPtr", DEVICE),
        ((:untyped,), r"^rocsolver_get_(matrix|vector)$", r"^(a|x)$", "ROCPtr", DEVICE),
        ((:untyped,), r"^rocsolver_set_(matrix|vector)$", r"^(a|x)$", nothing, KEPT_HOST),
        ((:untyped,), r"^rocsolver_get_(matrix|vector)$", r"^(b|y)$", nothing, KEPT_HOST),
    ],
    "rocsparse" => [
        ((:untyped,), r"^rocsparse_(rot|spvv)$", r"^(c|s|result)$", PTR_OR_ROCPTR, PER_MODE),
        # the scalar lives on the host or the device, as its `pointer_mode` argument says
        ((:untyped,), r"^rocsparse_dnvec_descr_create_scalar$", r"values$", PTR_OR_ROCPTR,
         "julia: host or device per its pointer_mode argument (documented)"),
        ((:untyped,), r"^rocsparse_spitsv$", r"^host_", nothing, KEPT_HOST),
        ((:typed,), r"^rocsparse_[sdcz]csritsv_solve(_ex)?$", r"^host_(tol|history)$", nothing, KEPT_HOST),
        # the maximum number of iterations in, the number done out
        ((:typed,), r"^rocsparse_[sdcz]csritilu0_compute(_ex)?$", r"^nmaxiter$", "Ref",
         "julia: host scalar, in and out (documented)"),
        ((:typed,), r"^rocsparse_[sdcz]csritilu0_history$", r"^niter$", "Ref",
         "julia: host scalar, out (documented)"),
        ((:typed,), r"^rocsparse_[sdcz]csritilu0_history$", r"^data$", nothing, KEPT_HOST),
        ((:slot,), r"^rocsparse_spmv_set_extra$", r"^z_vecs$", nothing,
         "kept: host array of descriptors (input, documented)"),
        # kept by the info structure, the caller owns the memory, which is on the host or
        # the device as the pointer mode says
        ((:typed,), r"^rocsparse_[a-z]*(csr|bsr)ilu0_numeric_boost$", r"^boost_(tol|val)$", PTR_OR_ROCPTR,
         "julia: kept by info, host or device per pointer mode (documented)"),
        ((:untyped,), r"^rocsparse_spmat_(get|set)_attribute$", r"^data$", nothing, KEPT_HOST),
        ((:untyped,), r"_(set_input|get_output)$", r"^(data|in|input|output)$", PTR_OR_ROCPTR,
         "julia: host or device memory, per the input or output kind (documented)"),
        ((:untyped,), r"^rocsparse_(create_\w+_descr|\w+_set_pointers|\w+_set_values|set_identity_permutation)$",
         r"^(values|indices|p|\w+_(ptr|ind|val|offsets))$", "ROCPtr", DEVICE),
    ],
    "rocfft" => [
        # one user data pointer per device buffer, read by the callbacks on the device
        (ANY, r"^rocfft_execution_info_set_(load|store)_callback(_data)?$", r"^cb_data$",
         "Ptr{ROCPtr{Cvoid}}", "julia: host array of device pointers (documented)"),
        ((:untyped,), r"^rocfft_execution_info_set_work_buffer$", r"^work_buffer$", "ROCPtr", DEVICE),
        ((:untyped,), r"^rocfft_execution_info_set_stream$", r"^stream$", nothing,
         "kept: a hipStream_t declared void*"),
        ((:untyped,), r"^rocfft_(cache_\w+|plan_description_set_\w+)$",
         r"^(buffer|bitcode_data|comm_handle)$", nothing, KEPT_HOST),
    ],
    "rocrand" => [
        # the generated numbers, unsigned char/short and half included
        (ANY, r"^rocrand_generate", r"^output_data$", PTR_OR_ROCPTR,
         "julia: device memory, or host memory with the host generators (documented)"),
    ],
    "hip" => [
        # outputs that receive the address of device memory
        ((:slot,), r"^hip(Malloc|ExtMallocWithFlags|MallocManaged|MallocAsync|MallocFromPoolAsync|MallocPitch|MemPoolImportPointer|IpcOpenMemHandle|ExternalMemoryGetMappedBuffer|HostGetDevicePointer|GetSymbolAddress|LibraryGetGlobal|LibraryGetManaged|MemAddressReserve|GraphicsResourceGetMappedPointer)$",
         r"^(ptr|dev_ptr|devPtr|dptr)$", "Ref{ROCPtr{Cvoid}}", "julia: output, a device pointer (documented)"),
        ((:untyped,), r"^hipGraphMemFreeNodeGetParams$", r"^dev_ptr$", "Ref{ROCPtr{Cvoid}}",
         "julia: output declared void*, a device pointer (documented)"),
        # declared hipDeviceptr_t, but host pointers are accepted too
        ((:untyped,), r"^hip(PointerGetAttribute|PointerSetAttribute|DrvPointerGetAttributes)$", r"^ptr$",
         "PtrOrROCPtr{Cvoid}", "julia: hipDeviceptr_t, host or device memory (documented)"),
        # device memory
        ((:untyped,), r"^hipStream(Wait|Write)Value(32|64)$", r"^ptr$", "ROCPtr", DEVICE),
        ((:untyped,), r"^hipBindTexture(2D)?$", r"^devPtr$", "ROCPtr", DEVICE),
        ((:untyped,), r"^hipMemAddressReserve$", r"^addr$", "ROCPtr", "julia: requested device address (documented)"),
        ((:untyped,), r"^hipMemset(2D|3D|D8|D16|D32)?(Async)?(_spt)?$", r"^(dst|dest|devPtr)$", "ROCPtr", DEVICE),
        ((:untyped,), r"^hip(Free|FreeAsync|IpcGetMemHandle|IpcCloseMemHandle|MemAddressFree|MemMap|MemUnmap|MemSetAccess|MemGetAccess|MemRetainAllocationHandle|MemPoolExportPointer|GraphAddMemFreeNode)$",
         r"^(ptr|dev_ptr|devPtr|addr)$", "ROCPtr", DEVICE),
        ((:untyped,), r"^hipMemcpyPeer(Async)?$", r"^(dst|src)$", "ROCPtr", DEVICE),
        # host memory
        ((:untyped,), r"^hip(HostFree|FreeHost|HostRegister|HostUnregister|HostGetDevicePointer|HostGetFlags)$",
         r"^(ptr|hostPtr|hstPtr)$", nothing, KEPT_HOST),
        ((:untyped,), r"^hipMemcpy(HtoD|HtoA)(Async)?$", r"^(src|srcHost)$", nothing, KEPT_HOST),
        ((:untyped,), r"^hipMemcpy(DtoH|AtoH)(Async)?$", r"^(dst|dstHost)$", nothing, KEPT_HOST),
        ((:untyped,), r"", r"^(userData|value|data|shared_handle|shareableHandle|osHandle|image|fatbin|code|arg|handle)$",
         nothing, "kept: host memory or object (documented)"),
        ((:untyped,), r"^hipUserObjectCreate$", r"^ptr$", nothing, "kept: host memory or object (documented)"),
        # either: the copies take both, managed memory is both. PtrOrROCPtr accepts a host
        # pointer and a device array alike, and keeps them working once a ROCArray in device
        # memory no longer converts to a Ptr.
        ((:untyped,), r"^hip(Graph\w*)?Memcpy", r"^(dst|src)$", PTR_OR_ROCPTR, "host or device memory"),
        ((:untyped,), r"^hip(PointerGetAttributes|MemPtrGetInfo|MemPrefetchAsync(_v2)?|MemAdvise(_v2)?|MemRangeGetAttributes?|StreamAttachMemAsync)$",
         r"^(ptr|dev_ptr)$", PTR_OR_ROCPTR, "host or device memory"),
        # kernels and symbols
        ((:untyped,), r"", r"^(func|f|fPtr|function_address|symbol|symbolPtr|hostFunction)$", nothing,
         "kept: kernel or symbol address"),
        # host arrays of handles or pointers, and of structs
        ((:slot,), r"", r"^(from|to|nodes|pRootNodes|pDependencies|pDependentNodes|dependencies|functions|kernels|dev_ptrs|dptrs|dsts|srcs|resources|extSemArray|kernelParams|args|params|optionValues|jitOptionsValues|libraryOptionValues|data)$",
         nothing, "kept: host array of handles or pointers"),
        ((:struct,), r"", r"^(paramArray|paramsArray|desc_list|attrs|opList|groupParams|launchParamsList|mapInfoList|prefetch_locs|prefetchLocs|dependencyData)$",
         nothing, "kept: host array of structs"),
        ((:struct,), r"^hip(DevSmResourceSplit(ByCount)?|DevResourceGenerateDesc|MemSetAccess)$",
         r"^(result|resources|desc)$", nothing, "kept: host array of structs"),
        # one value written on the host, which the metadata names differently (_spt) or
        # does not reach (not parsed)
        ((:typed,), r"^hip(HostGetFlags|GetDriverEntryPoint_spt)$", r"^(flagsPtr|status)$", "Ref",
         "julia: scalar-host"),
    ],
)

function rule(lib, fn, arg, shape)
    for (shapes, fr, ar, typ, why) in get(RULES, lib, ())
        shape in shapes && occursin(fr, fn) && occursin(ar, arg) && return (typ, why)
    end
    return nothing
end

is_workspace(n) = occursin(
    r"^(d_?)?(work|workspace|buffer|pbuffer|externalbuffer|temp_?buffer|scratch)$"i, n)

# ---------------------------------------------------------------------------------------
# the Julia type of each pointer argument
# ---------------------------------------------------------------------------------------

"""
    decide(lib, fn, arg, jtype, fa, base_kinds, opaque) -> (type or nothing, category)

The pointer type to use for the argument `arg` of `fn`, which Clang.jl wrapped as
`jtype`, either the name of a wrapper (`"ROCPtr"`, which replaces the `Ptr` around the
element type), a full type, or `nothing` to keep `jtype`, and why. `base_kinds` are the
metadata values of the same argument of the function that `fn` is a batched variant of.
"""
function decide(lib, fn, arg, jtype, fa::FortranArg, base_kinds, opaque)
    has(v) = v in fa.kinds
    src = fa.origin == "table" ? "metadata" : fa.origin == "c-type" ? "C type" : fa.origin
    (has("function-pointer") || fa.shape == :funptr) && return (nothing, "kept: function pointer")
    # the rules, before the metadata (rocFFT's cb_data is by-value for the Fortran side)
    r = rule(lib, fn, arg, fa.shape)
    r === nothing || return r
    # what the metadata says that keeps the pointer as it is
    has("by-value") && return (nothing, "kept: by-value ($src)")
    has("struct-array") && return (nothing, "kept: host array of structs ($src)")
    if has("by-reference")
        # rocfft_execute's in_buffer and out_buffer: host arrays of device pointers
        el = jtype.args[2]
        isptr(el) || error("$fn($arg): by-reference on a $jtype")
        return ("Ptr{ROCPtr{$(el.args[2])}}", "host array of device pointers (by-reference, $src)")
    end
    if lib == "rocblas" && !any(startswith("scalar-"), fa.kinds)
        # The results of the batched reductions, rotm's param, and the per-batch twins of
        # the pointer-mode scalars (rotg_strided_batched's a, b, c, s) are arrays in host
        # or device memory as the pointer mode says: the Fortran metadata only says
        # `devptr` (a buffer the _devptr forms take as type(c_ptr)) or a rank.
        if fa.shape == :typed
            has("devptr") && return (PTR_OR_ROCPTR, "julia: devptr, per pointer mode")
            arg in ("result", "results") && !occursin(r"^\s*const\b", fa.ctype) &&
                return (PTR_OR_ROCPTR, "julia: results of a batched reduction, per pointer mode")
            "scalar-pointer-mode" in base_kinds &&
                return (PTR_OR_ROCPTR, "julia: per-batch twin of a pointer-mode scalar")
        end
        # rotg_batched's a, b, c, s: a host array of host pointers in host pointer mode, a
        # device array of device pointers in device pointer mode (rocblas_rotg_kernels.cpp)
        fa.shape == :ptrarray && "scalar-pointer-mode" in base_kinds &&
            return (PTR_OR_ROCPTR, "julia: array of pointers to pointer-mode scalars, per pointer mode")
    end
    has("scalar-device") && return ("ROCPtr", "scalar-device ($src)")
    has("scalar-pointer-mode") && return ("RefOrROCRef", "scalar-pointer-mode ($src)")
    has("scalar-host") && return ("Ref", "scalar-host ($src)")
    has("devptr") && return ("ROCPtr", "devptr: device array ($src)")
    if fa.shape == :ptrarray
        lib in ("rocblas", "rocsolver") &&
            return ("ROCPtr", "device array of device pointers ($src)")
        return (nothing, "UNCLASSIFIED array of pointers")
    end
    if fa.shape == :slot
        # `const T* x`, T a pointer or handle: an input, so an array of them
        occursin(r"^\s*const\b[^*]*\*\s*$", fa.ctype) &&
            return (nothing, "kept: host array of handles or pointers (input)")
        return ("Ref", "output handle or pointer, host ($src)")
    end
    if fa.shape == :struct
        jtype.args[2] in opaque && return (nothing, "kept: pointer to an opaque struct")
        return ("Ref", "struct, host ($src)")
    end
    if fa.shape == :typed
        lib in DEVICE_DATA &&
            return ("ROCPtr", "buffer, device ($(fa.origin == "workspace" ? "workspace name" : src))")
        return (nothing, "kept: host array ($src)")
    end
    if fa.shape == :untyped
        occursin(r"\bchar\b", fa.ctype) && return (nothing, "kept: string")
        lib in POINTER_MODE && arg in ("alpha", "beta") &&
            return (PTR_OR_ROCPTR, "julia: void* alpha or beta, per pointer mode")
        lib in DEVICE_DATA && is_workspace(arg) &&
            return ("ROCPtr", "julia: void* workspace, device")
        return (nothing, "UNCLASSIFIED void* (kept)")
    end
    return (nothing, "UNCLASSIFIED: $(fa.shape)")
end

"""
    nullable_safe(new, why, jtype, fa) -> (type or nothing, category)

The decision `new` for an argument, unless the metadata says that it is nullable and `new`
is a `Ref{T}` or a `RefOrROCRef{T}`, which turn `C_NULL` into the address of a box. Then
the argument stays a `Ptr`, around what the `Ref` would have held.
"""
function nullable_safe(new, why, jtype, fa::FortranArg)
    "nullable" in fa.kinds && new !== nothing || return (new, why)
    ex = Meta.parse(new)
    w = ex isa Symbol ? ex : Meta.isexpr(ex, :curly) ? ex.args[1] : nothing
    w in (:Ref, :RefOrROCRef) || return (new, why)
    ex isa Symbol && return (nothing, "kept: nullable, C_NULL must stay a null pointer (metadata)")
    ptr = string(Expr(:curly, :Ptr, ex.args[2:end]...))
    ptr == string(jtype) && return (nothing, "kept: nullable, C_NULL must stay a null pointer (metadata)")
    return (ptr, "nullable output, Ptr instead of Ref so that C_NULL stays a null pointer (metadata)")
end

# An argument of a function that the Fortran generator does not parse, from the type
# Clang.jl gave it: rocSOLVER's handle and copy functions, which the Fortran bindings
# take from rocBLAS, and the HIP functions they write by hand.
const NUMERIC = (:Cchar, :Cuchar, :Cshort, :Cushort, :Cint, :Cuint, :Clong, :Culong,
                 :Clonglong, :Culonglong, :Csize_t, :Cfloat, :Cdouble, :Int32, :UInt32,
                 :Int64, :UInt64)
function clang_arg(jt, handles)
    el = jt.args[2]
    shape = isptr(el) || el in handles ? :slot : el === :Cvoid ? :untyped :
            el in NUMERIC ? :typed : :struct
    return FortranArg(string(jt), shape, String[], "Clang.jl type")
end

# the table that the base of a batched function has, for the per-batch twins
batched_base(fn) = replace(replace(fn, r"_64$" => ""), r"_(strided_)?batched$" => "")

struct Decision
    fn::String
    pos::Int
    arg::Symbol
    ctype::String
    kinds::Vector{String}
    old::Any
    new::Union{Nothing,String}
    category::String
end

# in the world of the generator's module `m`
decisions(lib) = Base.invokelatest(decisions, lib, fortran_generator(lib))

function decisions(lib, m::Module)
    wrappers = wrapped_functions(joinpath(REPO, LIBRARIES[lib]))
    opaque = opaque_types(joinpath(REPO, LIBRARIES[lib]))
    handles = pointer_typedefs()
    ffuncs, md = fortran_library(m, lib)
    out = Decision[]
    unmatched = String[]
    for (fn, args) in wrappers
        f = get(ffuncs, fn, nothing)
        if f !== nothing && length(f.args) != length(args)
            push!(unmatched, "$fn (arity)")
            f = nothing
        end
        f === nothing && any(a -> isptr(a[2]), args) && push!(unmatched, fn)
        base = batched_base(fn)
        bf = base == fn ? nothing : get(ffuncs, base, nothing)
        for (i, (arg, jt)) in enumerate(args)
            isptr(jt) || (jt in DEVICEPTR_TYPEDEFS && f !== nothing) || continue
            fa = f === nothing ? clang_arg(jt, handles) : fortran_arg(m, md, f, f.args[i])
            base_kinds = String[]
            if bf !== nothing
                j = findfirst(a -> a.name == f.args[i].name, bf.args)
                j === nothing || (base_kinds = fortran_arg(m, md, bf, bf.args[j]).kinds)
            end
            new, why = nullable_safe(decide(lib, fn, String(arg), jt, fa, base_kinds, opaque)..., jt, fa)
            # a hipDeviceptr_t is only counted where a rule gives it a full type (the
            # others are for the ROCPtr change, which can make hipDeviceptr_t a ROCPtr)
            isptr(jt) || (new !== nothing && occursin('{', new)) || continue
            push!(out, Decision(fn, i, arg, fa.ctype, fa.kinds, jt, new, why))
        end
    end
    return wrappers, out, unique(unmatched)
end

# ---------------------------------------------------------------------------------------
# the tables, with `𝕏` templates where all precisions agree
# ---------------------------------------------------------------------------------------

# the 𝕏 forms of the name of a function that is not a _64 variant
xtemplates(fn) = filter(n -> occursin('𝕏', n), api_names(fn))

resolve(api, fn) = api_argtypes(Dict("api" => api), fn)

# the libraries whose function names have a precision letter
const PRECISION_LIBRARIES = ("rocblas", "rocsolver", "rocsparse")

function tables(lib, wrappers, ds)
    want = Dict{String,Dict{Int,String}}(fn => Dict{Int,String}() for (fn, _) in wrappers)
    for d in ds
        d.new === nothing || (want[d.fn][d.pos] = d.new)
    end
    fns = sort!(collect(keys(want)))
    entry(t) = Dict("argtypes" => Dict(string(i) => s for (i, s) in t))
    api = Dict{String,Any}()
    # templates: every wrapped function they would apply to wants the same types, and at
    # least two of them want some
    members = Dict{String,Vector{String}}()
    if lib in PRECISION_LIBRARIES
        for fn in fns, t in xtemplates(replace(fn, r"_64$" => ""))
            push!(get!(members, t, String[]), fn)
        end
    end
    covered = Set{String}()
    for (t, ms) in sort!(collect(members); by=p -> (-length(p[2]), p[1]))
        tys = unique(want[x] for x in ms)
        length(tys) == 1 && !isempty(only(tys)) || continue
        # two functions at least, which no other template covers yet
        length(unique(replace.(filter(!in(covered), ms), r"_64$" => ""))) >= 2 || continue
        api[t] = entry(only(tys))
        union!(covered, ms)
    end
    # exact entries for the others, then for anything a template or a base entry would
    # wrongly reach, until every function resolves to what it wants
    for fn in fns
        fn in covered || isempty(want[fn]) || (api[fn] = entry(want[fn]))
    end
    # a _64 variant takes the entry of its base
    for fn in fns
        base = replace(fn, r"_64$" => "")
        base != fn && haskey(api, fn) && get(want, base, nothing) == want[fn] && delete!(api, fn)
    end
    for _ in 1:10
        wrong = [fn for fn in fns if resolve(api, fn) != want[fn]]
        isempty(wrong) && return api
        for fn in wrong
            api[fn] = entry(want[fn])
        end
    end
    error("the tables do not converge")
end

function write_tables(io, lib, api, commit)
    println(io, """
    # Pointer types of the arguments of the $lib wrappers, in the format of
    # `gen/argtypes.jl`, written by `gen/rocptr_argtypes.jl` from the metadata of
    # ROCm/rocm-fortran-generator at $commit and the ROCm headers.
    # Not applied yet: for the change that introduces the ROCPtr types. Do not edit by
    # hand, change the Fortran metadata or the rules of `gen/rocptr_argtypes.jl` instead.
    """)
    for name in sort!(collect(keys(api)))
        println(io, "[api.", occursin('𝕏', name) ? repr(name) : name, ".argtypes]")
        t = api[name]["argtypes"]
        for i in sort!(parse.(Int, collect(keys(t))))
            println(io, i, " = ", repr(t[string(i)]))
        end
        println(io)
    end
end

function main(argv)
    report = nothing
    libs = String[]
    for a in argv
        startswith(a, "--report=") ? (report = a[10:end]) : push!(libs, a)
    end
    isempty(libs) && (libs = sort!(collect(keys(LIBRARIES))))
    commit = readchomp(`git -C $FORTRAN_GENERATOR rev-parse HEAD`)
    rio = report === nothing ? devnull : open(report, "w")
    for lib in libs
        wrappers, ds, unmatched = decisions(lib)
        api = tables(lib, wrappers, ds)
        path = joinpath(@__DIR__, lib, "$lib-rocptr-argtypes.toml")
        open(io -> write_tables(io, lib, api, commit), path, "w")
        # summary
        counts = Dict{String,Int}()
        for d in ds
            counts[d.category] = get(counts, d.category, 0) + 1
        end
        changed = count(d -> d.new !== nothing, ds)
        println("== $lib: $(length(wrappers)) functions, $(length(ds)) pointer arguments, ",
                "$changed typed, $(length(api)) entries in $(relpath(path, REPO))")
        isempty(unmatched) ||
            println("   not parsed by the Fortran generator: ", join(unmatched, ", "))
        for (k, v) in sort!(collect(counts); by=p -> (-p[2], p[1]))
            println("   ", lpad(v, 5), "  ", k)
        end
        println(rio, "== $lib")
        for d in ds
            println(rio, rpad("$(d.fn)($(d.pos) $(d.arg))", 60), " ", rpad(d.ctype, 34), " ",
                    rpad(isempty(d.kinds) ? "-" : join(d.kinds, ","), 24), " ",
                    rpad(something(d.new, "="), 22), " ", d.category)
        end
    end
    report === nothing || close(rio)
end

main(ARGS)
