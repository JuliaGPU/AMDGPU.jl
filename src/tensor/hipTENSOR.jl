module hipTENSOR

using AMDGPU
using GPUToolbox: @gcsafe_ccall, @checked, @enum_without_prefix, @debug_ccall
using AMDGPU: Mem

using BFloat16s: BFloat16
import AMDGPU: libhiptensor, HandleCache, HIP, library_state
import AMDGPU.Mem: alloc_or_retry!
import .HIP: HIPContext, HIPStream, hipStream_t

using CEnum: @cenum

using Printf: @printf

export has_hiptensor

has_hiptensor() = AMDGPU.functional(:hiptensor)

# core library
include("libhiptensor.jl")

# low-level wrappers
include("error.jl")
include("types.jl")
include("operations.jl")

# high-level integrations
include("interfaces.jl")


## handles

function create_handle()
    AMDGPU.functional(:hiptensor) || error("hipTENSOR is not available")

    handle_ref = Ref{hiptensorHandle_t}()
    hiptensorCreate(handle_ref)
    handle_ref[]
end

# (not the checked version, which reclaims memory and tries again when running out of it)
function destroy_handle!(handle)
    AMDGPU.prepare_state()
    res = unchecked_hiptensorDestroy(handle)
    res == HIPTENSOR_STATUS_SUCCESS || throw_api_error(res)
    return
end

const IDLE_HANDLES = HandleCache{HIPContext,hiptensorHandle_t}()

lib_state() = library_state(
    :hipTENSOR, hiptensorHandle_t, IDLE_HANDLES,
    create_handle, destroy_handle!, (handle, stream) -> 0 )

handle() = lib_state().handle
stream() = lib_state().stream

# `hiptensorGetVersion` encodes `major * 1_000_000 + minor * 1_000 + patch` (2.4.0 reports
# 2004000), not cuTENSOR's `major * 10_000 + minor * 100 + patch`.
function version()
    ver = hiptensorGetVersion()
    return VersionNumber(ver ÷ 1_000_000, (ver ÷ 1_000) % 1_000, ver % 1_000)
end

end
