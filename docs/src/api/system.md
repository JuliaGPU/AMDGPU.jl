# System and Configuration

## Checking the installation

`AMDGPU.versioninfo()` prints a full report of detected ROCm libraries, their versions, and the available devices. `AMDGPU.functional()` returns whether AMDGPU.jl can run at all, and `AMDGPU.functional(component)` queries an individual ROCm component (see [FAQ](@ref) for the component list). `has_rocm_gpu()` additionally requires that a GPU device is present.

```@docs
AMDGPU.versioninfo
AMDGPU.functional
AMDGPU.has_rocm_gpu
```

## Choosing the ROCm provider

By default the ROCm runtime and libraries are downloaded as artifacts. See [Installation](@ref) for using a local ROCm installation instead.

```@docs
AMDGPU.set_rocm_version!
AMDGPU.reset_rocm_version!
```

## Configuration preferences

Several behaviours are configured through [Preferences.jl](https://github.com/JuliaPackaging/Preferences.jl) and persist across sessions (they are written to your project's `LocalPreferences.toml`):

| Preference | Set via | Effect |
|:--|:--|:--|
| `prebuilt_arch` | preference | Required GPU architectures for kernels in trimmed programs. |
| `nonblocking_synchronization` | preference | Use non-blocking stream synchronization (default `true`); disable for slightly lower latency. See [Streams](@ref). |
| `eager_gc` | `AMDGPU.eager_gc!(::Bool)` | Trigger GC before allocations under memory pressure. See [Memory Allocation and Intrinsics](@ref). |
| `hard_memory_limit` | `AMDGPU.hard_memory_limit!("8 GiB")` | Hard cap on GPU memory, checked before every allocation. |
| `soft_memory_limit` | `AMDGPU.soft_memory_limit!("6 GiB")` | Advisory limit for the memory pool. |
| `system_scope_fences` | `AMDGPU.system_scope_fences!(true)` | Write back the GPU cache after every kernel (default `"auto"`), needed on the integrated GPU of Ryzen 7000/9000 CPUs. See [FAQ](@ref). Takes effect after a restart. |
| `local` | `AMDGPU.set_rocm_version!(local_rocm=true)` | Use a local ROCm installation instead of the artifacts. See [Installation](@ref). Takes effect after a restart. |
| `version` | `AMDGPU.set_rocm_version!(v"10.1")` | ROCm release the artifacts are taken from (default: the newest). Takes effect after a restart. |
| `arch` | `AMDGPU.set_rocm_version!(arch="gfx942")` | GPU architectures to select the artifacts for, when they cannot be detected; required by trimmed programs. Takes effect after a restart. |

The `local`, `version` and `arch` preferences belong to the `ROCm_Runtime` package, so in `LocalPreferences.toml` they go under `[ROCm_Runtime]` rather than `[AMDGPU]`. See [Installation](@ref) for setting them by hand.

## Prebuilt kernel target (`juliac --trim`)

Programs built with `juliac --trim=safe` have their kernels compiled during the build.
AMD machine code only runs on the GPU architecture it was compiled for, so there is
no default target. List the GPU types the program will run on in `LocalPreferences.toml`:

```toml
[AMDGPU]
prebuilt_arch = ["gfx1200", "gfx1201"]

[ROCm_Runtime]
arch = "gfx1200"
```

Only the listed GPU types can run the program. List plain architectures: feature strings
(`gfx90a:xnack-`) and generic targets (`gfx11-generic`) are not supported yet.

The `arch` preference of ROCm_Runtime selects the ROCm artifact during the build. Trimmed
programs that use the artifact must set it, also when the build machine has a GPU (otherwise
the artifact lookup fails verification), and its bundle has to support every GPU the program
runs on. `juliac --bundle` copies the whole artifact, about 10 GiB for `gfx1200`.

Kernels that call host functions, including device printing and malloc, are not supported.
Custom kernel names and unknown compiler options fail the build; `kernel=false` and nonzero
`waves_per_eu` throw when launching. `minthreads` and `maxthreads` are accepted but do not
affect optimization of prebuilt kernels. Boolean compiler options produce variants, with
identical machine code stored once.

## Debugging kernel launches

Set the environment variable `HIP_LAUNCH_BLOCKING=1` (or toggle `AMDGPU.LAUNCH_BLOCKING[] = true` at runtime) to make kernel launches synchronous. This makes errors surface at the offending launch rather than at a later synchronization point, which is invaluable when tracking down a crashing or misbehaving kernel.
