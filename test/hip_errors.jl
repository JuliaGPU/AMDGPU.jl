using Test
using AMDGPU: HIP

@testset "HIP error messages" begin
    code = HIP.hipErrorInvalidValue
    err = HIP.HIPError(code, SubString("message", 2, 4))
    @test err.msg == "ess"
    @test sprint(show, err) == "HIPError(code $code, ess)"
    message(err::HIP.HIPError) = err.msg
    @test (@inferred message(err)) == "ess"
end
