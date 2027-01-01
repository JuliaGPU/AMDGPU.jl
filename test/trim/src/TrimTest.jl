module TrimTest

using AMDGPU
using KernelAbstractions

check(ok, message) = ok || error(message)

function increment!(a)
    i = (workgroupIdx().x - 1) * workgroupDim().x + workitemIdx().x
    i <= length(a) && (@inbounds a[i] += 1f0)
    return
end

function kernels()
    a = ROCArray(zeros(Float32, 64))
    for atomics in (false, true)
        @roc groupsize=64 unsafe_fp_atomics=atomics increment!(a)
    end
    AMDGPU.synchronize()
    check(all(==(2f0), Array(a)), "@roc")
    return
end

@kernel function ka_increment!(a)
    i = @index(Global)
    @inbounds a[i] += 1f0
end

function ka_kernels()
    a = ROCArray(zeros(Float32, 64))
    backend = get_backend(a)
    ka_increment!(backend, 64)(a; ndrange=64)
    ka_increment!(backend)(a; ndrange=64, workgroupsize=64)
    AMDGPU.synchronize()
    check(all(==(2f0), Array(a)), "KernelAbstractions")
    return
end

increment(x) = x + 1f0

function broadcasts()
    a = ROCArray(ones(Float32, 64))
    b = increment.(a)
    map!(increment, a, b)
    check(all(==(3f0), Array(a)), "broadcast and map!")
    return
end

function copies()
    a = ROCArray(Float32[1, 2, 3])
    b = similar(a)
    copyto!(b, a)
    check(Array(b) == Float32[1, 2, 3], "device copy")
    return
end

struct Entry
    value::Float32
    index::Int32
end
next_entry(x::Entry) = Entry(x.value + 1f0, x.index + Int32(1))

function lookup!(out, table)
    i = workitemIdx().x
    @inbounds out[i] = table[i].value
    return
end

function structs()
    host = [Entry(Float32(i), Int32(i)) for i in 1:32]
    a = ROCArray{Entry}(undef, 32)
    copyto!(a, host)
    b = similar(a)
    copyto!(b, a)
    check(Array(b) == host, "struct copies")
    out = ROCArray{Float32}(undef, 32)
    @roc groupsize=32 lookup!(out, b)
    check(Array(out) == Float32.(1:32), "struct kernel indexing")
    c = next_entry.(b)
    check(Array(c) == next_entry.(host), "struct broadcast")
    return
end

function bad_index!(a)
    a[length(a) + 1] = 1f0
    return
end

function exceptions()
    a = ROCArray(zeros(Float32, 1))
    @roc groupsize=1 bad_index!(a)
    try
        AMDGPU.synchronize()
    catch err
        err isa AMDGPU.KernelException || rethrow()
        return
    end
    error("kernel exception was not reported")
end

Base.@noinline function checks()
    println(Core.stdout, "checks on Julia thread $(Threads.threadid())")
    kernels()
    ka_kernels()
    broadcasts()
    copies()
    structs()
    return
end

function threaded_checks()
    tasks = map(1:4) do _
        task = Task(checks)
        task.sticky = false
        schedule(task)
    end
    foreach(wait, tasks)
    return
end

function @main(args::Vector{String})
    if !AMDGPU.functional()
        println(Core.stdout, "no AMD GPU")
        return 0
    end
    checks()
    threaded_checks()
    exceptions()
    GC.gc()
    sleep(0.1)
    println(Core.stdout, "passed")
    return 0
end

end
