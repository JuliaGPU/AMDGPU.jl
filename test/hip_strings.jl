using Test
using AMDGPU: HIP

@testset "HIP property strings" begin
    @test HIP.property_string(()) == ""
    @test HIP.property_string(Cchar.((0x00, 0x61))) == ""
    @test HIP.property_string(Cchar.((0x61, 0x00, 0x62))) == "a"
    @test HIP.property_string(Cchar.((0x61, 0x62, 0x00))) == "ab"
    @test HIP.property_string(Cchar.((0x61, 0x62))) == "ab"
    @test HIP.property_string((-61 % Cchar, -87 % Cchar, 0 % Cchar)) == "é"
end
