using Clang, Clang.Generators
using JuliaFormatter

include(joinpath(@__DIR__, "..", "argtypes.jl"))

include_dir = normpath(joinpath(ENV["ROCM_PATH"], "include"))
hiptensor_dir = joinpath(include_dir, "hiptensor")
options = load_options("hiptensor/hiptensor-generator.toml")

args = get_default_args()
push!(args, "-I$include_dir", "-D__HIP_PLATFORM_AMD__")

headers = [
    joinpath(hiptensor_dir, header)
    for header in readdir(hiptensor_dir)
    if endswith(header, ".h")
]

ctx = create_context(headers, args, options)

# build without printing so we can do custom rewriting
build!(ctx, BUILDSTAGE_NO_PRINTING)

# only keep what the headers of hipTENSOR define: the HIP definitions that they use are
# those of the `HIP` module
replace!(get_nodes(ctx.dag)) do node
    path = Clang.get_filename(node.cursor)
    startswith(path, hiptensor_dir) && return node
    return ExprNode(node.id, Generators.Skip(), node.cursor, Expr[], node.adj)
end

# functions that set up the state of the task first
const prepare_state = Set([:hiptensorCreate])

# functions that are called in a GC-safe region
const gcsafe = Set([:hiptensorCreate, :hiptensorDestroy])

# whether the status that `f` returns is checked: not that of the logger functions
checked(f::Symbol, rettype) =
    rettype === :hiptensorStatus_t && !startswith(String(f), "hiptensorLogger")

# custom rewriter
function rewrite!(e::Expr)
    (e.head === :function && Meta.isexpr(e.args[1], :call)) || return e
    f = e.args[1].args[1]
    f isa Symbol || return e
    stmts = e.args[2].args
    rettype = nothing
    for ex in stmts
        Meta.isexpr(ex, :macrocall) && ex.args[1] === Symbol("@ccall") || continue
        rewrite_argtypes!(ex.args[end].args[1], options)
        rettype = ex.args[end].args[2]
        f in gcsafe && (ex.args[1] = Symbol("@gcsafe_ccall"))
    end
    f in prepare_state && pushfirst!(stmts, :(AMDGPU.prepare_state()))
    return checked(f, rettype) ? Expr(:macrocall, Symbol("@checked"), nothing, e) : e
end

function rewrite!(dag::ExprDAG)
    for node in get_nodes(dag)
        exprs = get_exprs(node)
        map!(rewrite!, exprs, exprs)
    end
end

rewrite!(ctx.dag)

# print
build!(ctx, BUILDSTAGE_PRINTING_ONLY)

path = options["general"]["output_file_path"]
format_file(path, YASStyle())
