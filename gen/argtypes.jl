# Types of the arguments of wrapped functions
#
# Clang.jl derives the type of each argument from the headers. Where the wrappers need
# another one, the generator options of the library list it, by position of the argument:
#
#     [api.hipCtxGetCurrent.argtypes]
#     1 = "Ref{hipCtx_t}"
#
# A type is given either in full, as above, or as only the pointer type that replaces the
# `Ptr` around the element type that Clang.jl found (`1 = "Ref"`).
#
# Most entries are for pointers: Clang.jl wraps every one as a `Ptr`, while the wrappers
# need to know whether it refers to CPU or GPU memory, which the headers don't say:
#
# - `ROCPtr`: a pointer to GPU memory
# - `PtrOrROCPtr`: a pointer to either GPU or CPU memory
#
#     [api."rocblas_𝕏gemv".argtypes]
#     5 = "PtrOrROCPtr"
#     6 = "ROCPtr"
#
# Functions that only differ in their precision share an entry, in which `𝕏` stands for the
# letter that selects it: `rocblas_𝕏gemv` covers `rocblas_sgemv`, `rocblas_dgemv`, etc.
# The ILP64 variants (`rocblas_sgemv_64`) use the entry of the function they are a variant
# of. An entry for the exact name of a function takes precedence over both.

const PRECISIONS = ('s', 'd', 'c', 'z', 'h')

# the names of the entries that apply to `fn`, by precedence
function api_names(fn::AbstractString)
    names = String[]
    for name in (endswith(fn, "_64") ? (fn, fn[1:end-3]) : (fn,))
        push!(names, name)
        for i in eachindex(name)
            name[i] in PRECISIONS || continue
            push!(names, name[1:prevind(name, i)] * "𝕏" * name[nextind(name, i):end])
        end
    end
    return names
end

"""
    api_argtypes(options, fn) -> Dict{Int,String}

The types to use for the arguments of the function `fn`, by position, as listed in the
`api` section of the generator options.
"""
function api_argtypes(options::AbstractDict, fn::AbstractString)
    api = get(options, "api", Dict{String,Any}())
    for name in api_names(fn)
        haskey(api, name) || continue
        argtypes = get(api[name], "argtypes", Dict{String,Any}())
        return Dict{Int,String}(parse(Int, i) => typ for (i, typ) in argtypes)
    end
    return Dict{Int,String}()
end

# the type to use instead of the type `current` that Clang.jl wrapped an argument as
function argtype(current, typ::AbstractString, fn)
    ex = Meta.parse(typ)
    ex isa Symbol || return ex
    Meta.isexpr(current, :curly) && current.args[1] === :Ptr ||
        error("argtypes of $fn: cannot make a `$typ` out of `$current`, which is not a `Ptr`")
    return Expr(:curly, ex, current.args[2:end]...)
end

"""
    rewrite_argtypes!(call, options)

Apply the argument types listed in the generator options to `call`, the
`library.function(argument::Type, ...)` expression of a wrapper's `@ccall`.
"""
function rewrite_argtypes!(call::Expr, options::AbstractDict)
    fn = String(call.args[1].args[2].value)
    args = call.args[2:end]
    for (i, typ) in api_argtypes(options, fn)
        i in eachindex(args) || error("argtypes of $fn: there is no argument $i")
        args[i].args[2] = argtype(args[i].args[2], typ, fn)
    end
    return call
end
