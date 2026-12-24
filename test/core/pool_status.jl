using Test
using AMDGPU

@testset "Pool activity status" begin
    dev = AMDGPU.device()
    previous = AMDGPU.pool_mark(dev)
    try
        AMDGPU.pool_mark!(dev, true)
        @test (@inferred Nothing AMDGPU.pool_mark(dev)) === true
        AMDGPU.pool_mark!(dev, false)
        @test (@inferred Nothing AMDGPU.pool_mark(dev)) === false
    finally
        if previous === nothing
            Base.@lock AMDGPU.POOL_STATUS.lock begin
                delete!(AMDGPU.POOL_STATUS.payload, AMDGPU.HIP.device_id(dev))
            end
        else
            AMDGPU.pool_mark!(dev, previous)
        end
    end
end
