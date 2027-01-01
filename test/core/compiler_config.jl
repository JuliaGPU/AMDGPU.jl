@testset "device-free compiler configuration" begin
    config = AMDGPU.Compiler._compiler_config("gfx1030")
    @test occursin("+wavefrontsize32", config.target.features)
    config = AMDGPU.Compiler._compiler_config("gfx942")
    @test occursin("+wavefrontsize64", config.target.features)
    @test_throws ArgumentError AMDGPU.Compiler._compiler_config("unknown")
end
