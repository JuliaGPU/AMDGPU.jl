```@meta
DocTestSetup = quote
    using AMDGPU
    using GPUArrays
end
```

# Memory Allocation and Intrinsics

## Memory Varieties

GPUs contain various kinds of memory, just like CPUs:

- Global:
    Globally accessible by all CUs on a GPU, and possibly accessible
    from outside of the GPU (by the CPU host, by other GPUs, by PCIe devices,
    etc.). Slowest form of memory.
- Constant:
    Same as global memory, but signals to the hardware that it can use
    special instructions to access and cache this memory.
    Can be changed between kernel invocations.
- Region:
    Also known as Global Data Store (GDS), all wavefronts on a CU
    can access the same memory region from the same address.
    Faster than Global/Constant.
    Automatically allocated by the compiler/runtime, not user accessible.
- Local:
    Also known as Local Data Store (LDS), all wavefronts in the same workgroup
    can access the same memory region from the same address.
    Faster than GDS.
- Private:
    Uses the hardware scratch space, and is private to each SIMD lane
    in a wavefront.
    Fastest form of traditional memory.

## Local Memory

Local memory may be allocated within a kernel by calling either:

- `@ROCStaticLocalArray(T, dims)` - if `dims` is passed as a constant value,
    known at compile-time.
    E.g. `@ROCStaticLocalArray(Float32, 8)`.

- `@ROCDynamicLocalArray(T, dims)` - otherwise.
    E.g. `@ROCStaticLocalArray(Float32, length(X))`.

Local memory is zero-initialized by default.
If this is unnecessary and undesired for performance reasons,
disable this, passing `false` as a last argument:
`@ROCStaticLocalArray(Float32, 8, false)` or
`@ROCStaticLocalArray(Float32, length(X), false)`

Local memory does not need to be freed, as it is automatically freed by the
hardware.

If `@ROCDynamicLocalArray` is used, then local memory is dynamically allocated
at kernel execution time.
The `shmem` option to `@roc` must be set appropriately to ensure that
enough local memory is allocated by the hardware.

It is allocated in addition to the local memory that is statically allocated by
the kernel.

```julia
function kernel(C, A)
    # Allocate local memory dynamically
    Ctmp = @ROCDynamicLocalArray(Float64, length(C))
    # Or, allocate local memory statically if the size is known ahead-of-time
    Ctmp = @ROCStaticLocalArray(Float64, 8) # if we want 8 elements

    idx = AMDGPU.workitemIdx().x
    Ctmp[idx] = A[idx] + C[1]
    AMDGPU.Device.sync_workgroup()

    C[idx] = Ctmp[idx]
    return
end

...
# Note: The `shmem` option isn't necessary if `@ROCStaticLocalArray` is used
shmem = sizeof(Float64) * length(RC)
@roc groupsize=8 shmem=shmem kernel(RC, RA)
```

## Device-Side Allocations

Global memory may be allocated/freed dynamically from kernels by calling
`AMDGPU.Device.malloc(::Csize_t)::Ptr{Cvoid}`
and `AMDGPU.Device.free(::Ptr{Cvoid})`.

This memory allocation/deallocation uses hostcalls to operate,
and so is relatively slow, but is also very useful.
See [Hostcall](@ref) section for more info about them.

Memory allocated with `AMDGPU.Device.malloc` is a host-pinned memory.
Calls to `malloc` and `free` are performed once per workgroup, so ensure that
enough memory has been allocated to feed the lanes that will be accessing it.

As an example, here's how an array could be allocated on-device to store
temporary results:

```julia
function kernel(C, A)
    # Allocate memory dynamically and get a pointer to it.
    Ctmp_ptr = AMDGPU.Device.malloc(Csize_t(sizeof(Float64) * length(C)))
    # Turn a pointer into a device-side array.
    Ctmp = ROCDeviceArray(length(C), reinterpret(Core.LLVMPtr{Float64,1}, Ctmp_ptr))

    # Use it
    idx = AMDGPU.workitemIdx().x
    Ctmp[idx] = A[idx] + C[1]
    AMDGPU.Device.sync_workgroup()

    C[idx] = Ctmp[idx]
    # Make sure to free it.
    AMDGPU.Device.free(Ctmp_ptr)
    return
end

RA = AMDGPU.rand(4)
RC = AMDGPU.rand(4)
RC_elem = Array(RC)[1]
@roc groupsize=4 kernel(RC, RA)
@assert Array(RC) ≈ Array(RA) .+ RC_elem
```

## Memory Modification Intrinsics

Like C, AMDGPU.jl provides the `memset!` and `memcpy!` intrinsics, which are
useful for setting a memory region to a value, or copying one region to
another, respectively.
Check [test/device/memory.jl](https://github.com/JuliaGPU/AMDGPU.jl/blob/main/test/device/memory.jl)
for examples of their usage.

## Wrapping in `ROCArray`

You can wrap host array to be accessible (pinned) on the device with:

```jldoctest unsafe_wrap
julia> x = zeros(Float32, 4, 4);

julia> xd = unsafe_wrap(ROCArray, pointer(x), size(x));

julia> pointer(xd) == xd.buf[].mem.dev_ptr # Pointer to `xd` is a device-mapped pointer, not host pointer.
true

julia> xd .+= 1f0 # Can be used in kernels, host array `x` is also updated.
4×4 ROCArray{Float32, 2, AMDGPU.Runtime.Mem.HostBuffer}:
 1.0  1.0  1.0  1.0
 1.0  1.0  1.0  1.0
 1.0  1.0  1.0  1.0
 1.0  1.0  1.0  1.0

julia> xd * xd # Can be used with HIP libraries.
4×4 ROCArray{Float32, 2, AMDGPU.Runtime.Mem.HostBuffer}:
 4.0  4.0  4.0  4.0
 4.0  4.0  4.0  4.0
 4.0  4.0  4.0  4.0
 4.0  4.0  4.0  4.0
```

Additionally, you can wrap the device array with:

```jldoctest unsafe_wrap
julia> x = AMDGPU.zeros(Float32, 4, 4);

julia> xd = unsafe_wrap(ROCArray, pointer(x), size(x));

julia> xd .+= 1f0; # Can be used in kernels, `x` is also updated.

julia> all(x .== 1f0)
true

julia> xd * xd # Can be used with HIP libraries.
4×4 ROCArray{Float32, 2, AMDGPU.Runtime.Mem.HIPBuffer}:
 4.0  4.0  4.0  4.0
 4.0  4.0  4.0  4.0
 4.0  4.0  4.0  4.0
 4.0  4.0  4.0  4.0
```

!!! note
    Passing `own=true` keyword will make the wrapped array take the ownership of the memory.
    For device memory it will free it on destruction.
    For host memory it will unregister (unpin) it on destruction.
    Multiple wraps of the same host pointer are reference-counted,
    so the actual unregister only happens when the last wrapper is freed.

## GPU Memory Management

Instances of `ROCArray` are managed by the Julia garbage collector.
When a `ROCArray` becomes unreachable it is eventually collected
and the underlying GPU memory is released.
There is no need for manual memory management in normal use.

### Memory pool

Behind the scenes, a HIP memory pool caches freed allocations to speed up
future requests.
As a result, GPU memory may appear occupied even after arrays have been freed.
When memory pressure is high, the pool automatically releases cached memory.

To query current GPU memory usage:

```julia
AMDGPU.info()   # (free_bytes, total_bytes)
AMDGPU.free()   # free bytes
AMDGPU.total()  # total bytes
AMDGPU.used()   # used bytes (total - free)
```

To manually release cached memory back to the system, along with other idle resources like the
handles of libraries, call `AMDGPU.reclaim()`:

```@docs
AMDGPU.reclaim
```

### Caching resources in packages

Packages that cache GPU resources, like buffers or plans, can have them released when an
allocation runs out of memory, or when calling `AMDGPU.reclaim()`. Define a type for the cache,
a method of `AMDGPU.purge!` that releases what isn't in use, and register the cache when the
package is loaded:

```julia
using AMDGPU

struct WorkspaceCache <: AMDGPU.Reclaimable
    lock::ReentrantLock
    idle::Vector{ROCVector{UInt8}}
end
const workspaces = WorkspaceCache(ReentrantLock(), [])

function AMDGPU.purge!(cache::WorkspaceCache)
    # other tasks may be using the cache. (work on the GPU that still uses the arrays is not
    # affected, as their memory is only freed after that)
    idle = @lock cache.lock splice!(cache.idle, eachindex(cache.idle))
    foreach(AMDGPU.unsafe_free!, idle)
end

__init__() = AMDGPU.register_reclaimable!(workspaces)
```

CUDA.jl has the same interface.

```@docs
AMDGPU.Reclaimable
AMDGPU.purge!
AMDGPU.register_reclaimable!
```

### Exportable memory pool (IPC, GPU-aware MPI)

By default (on Linux), the memory pools are created with an export handle type
(`hipMemHandleTypePosixFileDescriptor`), which makes device memory IPC-capable:
it can be shared with other processes via `hipIpcGetMemHandle`, as GPU-aware MPI
implementations do when `ROCArray`s are passed to MPI.
On ROCm 7.1 and later, memory from a pool without export handle type is backed by a
virtual-memory heap that cannot be exported.

```julia
AMDGPU.memory_pool_exportable()          # whether ROCArrays of the current device are IPC-capable
AMDGPU.memory_pool_handle_type!("none")  # pools without export handle type (takes effect after restart)
AMDGPU.memory_pool_handle_type!("posix_fd")  # default on Linux
```

If the exportable pool cannot be created on a platform, AMDGPU.jl warns once and falls
back to a pool without export handle type.

### Avoiding GC pressure

To explicitly free a `ROCArray` without waiting for the garbage collector:

```julia
AMDGPU.unsafe_free!(x)
```

After this call `x` is invalid and must not be used again.

### Eager GC

When enabled, proactively triggers garbage collection before
allocations when GPU memory pressure exceeds ~75%.
This prevents out-of-memory errors in allocation-heavy workloads at
small runtime cost.

```julia
AMDGPU.eager_gc!(true)   # or false
```

### Memory limits

Constrain how much GPU memory usage is allowed.
Values are strings in the form `"8 GiB"`, `"50 %"`, or `"none"` (default).
These are persisted via `Preferences.jl`.

```julia
AMDGPU.hard_memory_limit!("8 GiB")  # hard cap checked before every allocation
AMDGPU.soft_memory_limit!("6 GiB")  # advisory limit for the memory pool
AMDGPU.hard_memory_limit!("none")   # disable (default)
```
