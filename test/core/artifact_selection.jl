using Test
import AMDGPU
import Pkg

# Pkg runs the artifact selection hook in a subprocess. Under `Pkg.test` its load path has
# no `@stdlib`, so the hook can only load what ROCm_Runtime's `Project.toml` declares.
@testset "ROCm_Runtime artifact selection hook" begin
    selector = joinpath(pkgdir(AMDGPU.ROCm_Runtime), ".pkg", "select_artifacts.jl")
    mktempdir() do project
        cmd = `$(Base.julia_cmd()) --startup-file=no --project=$project $selector`
        @test success(pipeline(addenv(cmd, "JULIA_LOAD_PATH" => "@"); stderr))
    end
end

@testset "HSA_OVERRIDE_GFX_VERSION" begin
    runtime = AMDGPU.ROCm_Runtime
    mktempdir() do nodes
        for (node, target) in ("0" => 0, "1" => 110501, "2" => 90010)
            mkpath(joinpath(nodes, node))
            write(joinpath(nodes, node, "properties"),
                "simd_count 16\ngfx_target_version $target\nvendor_id 4098\n")
        end
        arch(env...) = runtime.rocm_arch_linux(nodes, Dict{String, String}(env...))

        @test arch() == ["gfx1151", "gfx90a"]
        @test arch("HSA_OVERRIDE_GFX_VERSION" => "") == ["gfx1151", "gfx90a"]
        @test arch("HSA_OVERRIDE_GFX_VERSION_1" => "11.0.0") == ["gfx1100", "gfx90a"]
        @test arch("HSA_OVERRIDE_GFX_VERSION_2" => "9.0.8") == ["gfx1151", "gfx908"]
        @test arch("HSA_OVERRIDE_GFX_VERSION_2" => "9.0.12") == ["gfx1151", "gfx90c"]

        # rejected by the runtime: other major version, or malformed
        @test (@test_logs (:warn, r"major version") match_mode=:any arch(
            "HSA_OVERRIDE_GFX_VERSION" => "11.0.0")) == ["gfx1100", "gfx90a"]
        # the per-node variable takes precedence
        @test (@test_logs (:warn, r"major version") match_mode=:any arch(
            "HSA_OVERRIDE_GFX_VERSION" => "11.0.0",
            "HSA_OVERRIDE_GFX_VERSION_1" => "11.0.3")) == ["gfx1103", "gfx90a"]
        for invalid in ("11.0", "11.0.0.0", "11.0.0 ", "gfx1100", "11.0.256", "64.0.0")
            @test (@test_logs (:warn, r"invalid") match_mode=:any arch(
                "HSA_OVERRIDE_GFX_VERSION_1" => invalid)) == ["gfx1151", "gfx90a"]
        end
    end

    @test runtime.rocm_arch_matches("gfx110X", "gfx1100")
    @test !runtime.rocm_arch_matches("gfx110X", "gfx1151")
end

# Windows and WSL2 only see the display adapters (through DXCore), not the gfx target.
@testset "architecture from display adapters" begin
    runtime = AMDGPU.ROCm_Runtime
    adapter(vendor, device, name, integrated = false) =
        runtime.DisplayAdapter(vendor, device, name, integrated)
    arch(adapters...) = runtime.rocm_arch_from_adapters(collect(runtime.DisplayAdapter, adapters))

    intel = adapter(0x8086, 0x56a0, "Intel(R) Arc(TM) A770 Graphics")
    rx9070 = adapter(0x1002, 0x7550, "AMD Radeon RX 9070 XT")
    @test arch() == String[]
    @test arch(intel) == String[]
    @test arch(intel, rx9070) == ["gfx1201"]

    # the device ID decides; the name only when the ID is unknown or ambiguous
    @test arch(adapter(0x1002, 0x7550, "")) == ["gfx1201"]
    @test arch(adapter(0x1002, 0x744c, "AMD Radeon RX 7900 XTX")) == ["gfx1100"]
    @test arch(adapter(0x1002, 0x1586, "AMD Radeon(TM) 8060S Graphics", true)) == ["gfx1151"]
    @test arch(adapter(0x1002, 0x1902, "AMD Radeon(TM) 820M Graphics", true)) == ["gfx1153"]
    @test arch(adapter(0x1002, 0x1902, "AMD Radeon(TM) 840M Graphics", true)) == String[]
    @test arch(adapter(0x1002, 0x1114, "AMD Radeon(TM) 840M Graphics", true)) == ["gfx1152"]
    @test arch(adapter(0x1002, 0xffff, "AMD Radeon RX 9060 XT")) == ["gfx120X"]
    @test arch(adapter(0x1002, 0xffff, "AMD Radeon(TM) Graphics")) == String[]
    # the vendor ID too, not the name
    @test arch(adapter(0x8086, 0x7550, "AMD Radeon RX 9070 XT")) == String[]

    # a recognized discrete GPU wins over the iGPU, else the iGPU is used
    strix = adapter(0x1002, 0x150e, "AMD Radeon 890M Graphics", true)
    @test arch(strix, rx9070) == ["gfx1201"]
    @test arch(strix, adapter(0x1002, 0xffff, "AMD Radeon RX 9070")) == ["gfx120X"]
    @test arch(strix, adapter(0x1002, 0xffff, "AMD Radeon Pro Unknown")) == ["gfx1150"]
    @test arch(strix, intel) == ["gfx1150"]
    @test arch(strix, rx9070, adapter(0x1002, 0x744c, "")) == ["gfx1201", "gfx1100"]

    # enumerating must not fail where DXCore is missing (old Windows, Wine, Linux)
    adapters = runtime.dxcore_adapters()
    @test adapters isa Vector{runtime.DisplayAdapter}
    # where DXCore is present, a misread property shows up as garbage IDs
    @test all(a -> a.vendor_id != 0 && 0 < a.device_id <= 0xffff, adapters)
end

# The three descriptions of the shipped ROCm releases have to agree, and AMDGPU is bound to
# one ROCm minor, so that a new one only reaches users together with an AMDGPU release.
@testset "ROCm_Runtime release consistency" begin
    runtime = AMDGPU.ROCm_Runtime
    toolkits = runtime.rocm_toolkits
    version = pkgversion(runtime)
    @test Base.thisminor(version) == Base.thisminor(maximum(toolkits))

    artifacts = Pkg.TOML.parsefile(joinpath(pkgdir(runtime), "Artifacts.toml"))["ROCm_Runtime"]
    @test Set(entry["rocm"] for entry in artifacts) == Set("$(v.major).$(v.minor)" for v in toolkits)

    compat = Pkg.TOML.parsefile(joinpath(pkgdir(AMDGPU), "Project.toml"))["compat"]["ROCm_Runtime"]
    bound = Pkg.Types.semver_spec(compat)
    @test version in bound
    @test Base.nextminor(version) ∉ bound
end

# The version of the back-end JLL is the LLVM version it is built from, so any looser bound
# would let a new LLVM, and the device libraries built with it, reach released versions.
@testset "AMDGPU_LLVM_Backend_jll is pinned" begin
    version = Base.thispatch(pkgversion(AMDGPU.AMDGPU_LLVM_Backend_jll))
    compat = Pkg.TOML.parsefile(joinpath(pkgdir(AMDGPU), "Project.toml"))["compat"]["AMDGPU_LLVM_Backend_jll"]
    bound = Pkg.Types.semver_spec(compat)
    @test version in bound
    @test Base.nextpatch(version) ∉ bound
    # the LLVM version comes from the library, not from the version of the JLL
    @test AMDGPU.Compiler.external_llvm_version() >= v"23"
end
