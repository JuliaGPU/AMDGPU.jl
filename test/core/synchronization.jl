using Test
using AMDGPU
using AMDGPU: HIPStream

# s_sleep instead of a clock: gfx11+ lacks s_memrealtime
function nap!(a, n)
    for _ in 1:n
        AMDGPU.Device.device_sleep(Int32(127))
    end
    a[1] = 1
    return
end
set2!(a) = (a[1] = 2; nothing)

@testset "Implicit synchronization of arrays" begin
    s1, s2 = HIPStream(), HIPStream()
    n = 300_000  # for about a second
    # compile the kernels first, so that nothing below waits for the compiler
    w = AMDGPU.zeros(Int, 1)
    @roc nap!(w, 1)
    @roc set2!(w)
    AMDGPU.synchronize()

    a = AMDGPU.zeros(Int, 4)
    @test AMDGPU.synchronization_enabled(a)

    # using the array on another stream waits for the stream that used it before
    @roc stream=s1 nap!(a, n)
    @roc stream=s2 set2!(a)
    @test AMDGPU.HIP.isdone(s1)
    AMDGPU.synchronize(a)
    @test Array(a)[1] == 2

    # disabled: no wait, but the memory is still recorded as used by the last stream
    @test AMDGPU.enable_synchronization!(a, false) === a
    @test !AMDGPU.synchronization_enabled(a)
    @test !AMDGPU.synchronization_enabled(reshape(a, 2, 2))  # same memory
    @roc stream=s1 nap!(a, n)
    @roc stream=s2 set2!(a)
    @test !AMDGPU.HIP.isdone(s1)
    @test a.buf[].stream === s2
    pointer(a)  # taking the pointer (for the task's stream) doesn't wait either
    @test !AMDGPU.HIP.isdone(s1)
    AMDGPU.synchronize(s1)
    AMDGPU.synchronize(s2)

    # re-enabled
    @test AMDGPU.enable_synchronization!(a) === a
    @test AMDGPU.synchronization_enabled(a)
    @roc stream=s1 nap!(a, n)
    @roc stream=s2 set2!(a)
    @test AMDGPU.HIP.isdone(s1)
    AMDGPU.synchronize(a)
    @test Array(a)[1] == 2

    # `synchronize(A)` waits for the stream that used the array last
    @roc stream=s1 nap!(a, n)
    AMDGPU.synchronize(a)
    @test AMDGPU.HIP.isdone(s1)
end

@testset "Copies from host memory" begin
    stm = AMDGPU.stream()
    n = 300_000  # for about a second
    w = AMDGPU.zeros(Int, 1)
    @roc nap!(w, 1)
    AMDGPU.synchronize()

    # pageable memory has been read when `copyto!` returns, so the source can be changed
    # right away. on Linux with ROCm 10.2 or newer, small copies are staged, so `copyto!`
    # returns while the kernel is still running. HIP waits for large copies, from a size that
    # depends on the version.
    staged = Sys.islinux() && AMDGPU.HIP.runtime_version() >= v"7.17"
    for bytes in (8, 2^16, 2^25)
        a = collect(1:(bytes ÷ sizeof(Int)))
        b = ROCArray{Int}(undef, length(a))
        @roc nap!(w, n)
        copyto!(b, a)
        staged && bytes <= 2^16 && @test !AMDGPU.HIP.isdone(stm)
        fill!(a, 0)
        @test Array(b) == 1:length(a)
    end

    # pinned memory is only read when the copy executes, so `copyto!` waits for it
    a = collect(1:128)
    b = ROCArray{Int}(undef, length(a))
    AMDGPU.Mem.pin(pointer(a), sizeof(a))
    try
        @roc nap!(w, n)
        copyto!(b, a)
        @test AMDGPU.HIP.isdone(stm)
        fill!(a, 0)
        @test Array(b) == 1:length(a)
    finally
        AMDGPU.Mem.unpin(pointer(a))
    end
end
