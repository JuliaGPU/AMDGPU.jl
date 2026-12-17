using Test
using AMDGPU
using AMDGPU: ROCArray, ROCVector, ROCMatrix
using AMDGPU.rocBLAS
using AMDGPU.HIP
import .rocBLAS: rocblas_int, bandex, band
using LinearAlgebra
using BFloat16s: BFloat16

@assert AMDGPU.functional(:rocblas)

m = 20
n = 35
k = 13

@testset "ROCRef" begin
    r = ROCRef(3f0)
    @test r isa Ref{Float32}
    @test r[] == 3f0
    r[] = 4
    @test r[] == 4f0
    @test ROCRef{Float64}(1)[] === 1.0

    x = ROCArray(Float32[1, 2, 3])
    r = ROCRef(x, 2)
    @test r[] == 2f0
    r[] = 5f0
    @test Array(x) == Float32[1, 5, 3]
    @test_throws BoundsError ROCRef(x, 4)

    # values are written as memsets of their words, of whichever size divides the value
    @testset "write $(typeof(v))" for v in (
        Int8(-3), Float16(1.5), 2.5f0, 3.5, ComplexF32(1, 2), ComplexF64(3, 4),
        (a = Int8(1), b = Int32(-2)),  # has padding
        (0x01, 0x02, 0x03),            # 3 bytes
    )
        @test ROCRef(v)[] === v
    end
    # ordered after preceding operations on the stream
    y = ROCArray(zeros(3, 3))
    fill!(y, 1)
    ROCRef(y, 5)[] = 7
    @test Array(y) == [1 1 1; 1 7 1; 1 1 1]
    @test_throws ArgumentError ROCRef{Vector{Int}}()
end

@testset "Device-side scalars" begin
    function pointer_mode()
        mode = Ref{rocBLAS.rocblas_pointer_mode}()
        rocBLAS.rocblas_get_pointer_mode(rocBLAS.handle(), mode)
        return mode[]
    end

    @testset for T in (Float32, Float64, ComplexF32, ComplexF64)
        x, y = rand(T, m), rand(T, m)
        dx, dy = ROCArray(x), ROCArray(y)
        α, β = rand(T), rand(T)

        @testset "scal! with $(typeof(s))" for s in (
            ROCRef(α), ROCArray([α]), view(ROCArray([zero(T), α]), 2:2), Ref(α),
        )
            d = copy(dx)
            rocBLAS.scal!(m, s, d, 1)
            @test Array(d) ≈ α * x
        end
        @test_throws DimensionMismatch rocBLAS.scal!(m, ROCArray([α, β]), copy(dx), 1)

        @testset "axpy!" begin
            d = copy(dy)
            rocBLAS.axpy!(m, ROCRef(α), dx, 1, d, 1)
            @test Array(d) ≈ α * x + y
        end

        @testset "axpy! with ranges $rx, $ry" for (rx, ry) in (
            (1:5, 6:10), (2:3:10, 1:3), (10:-2:1, 1:2:10), (1:4, 8:-1:5),
        )
            x10, y10 = rand(T, 10), rand(T, 10)
            d = ROCArray(y10)
            @test rocBLAS.axpy!(α, ROCArray(x10), rx, d, ry) === d
            y10[ry] .+= α .* x10[rx]
            @test Array(d) ≈ y10
        end
        @test_throws DimensionMismatch rocBLAS.axpy!(α, dx, 1:2, copy(dy), 1:3)
        @test_throws BoundsError rocBLAS.axpy!(α, dx, 0:1, copy(dy), 1:2)

        @testset "results on the device" begin
            jdot = T <: Real ? rocBLAS.dot : rocBLAS.dotc
            result = ROCRef{T}()
            @test jdot(m, dx, 1, dy, 1, result) === result
            @test result[] ≈ dot(x, y)
            result = ROCVector{T}(undef, 1)
            jdot(m, dx, 1, dy, 1, result)
            @test Array(result)[1] ≈ dot(x, y)
            result = Ref{T}()
            jdot(m, dx, 1, dy, 1, result)
            @test result[] ≈ dot(x, y)

            result = ROCRef{real(T)}()
            rocBLAS.nrm2(m, dx, 1, result)
            @test result[] ≈ norm(x)
            rocBLAS.asum(m, dx, 1, result)
            @test result[] ≈ BLAS.asum(x)
        end

        @testset "rot!" begin
            c, s = rand(real(T)), rand(T)
            d1, d2 = copy(dx), copy(dy)
            rocBLAS.rot!(m, d1, 1, d2, 1, ROCRef(c), ROCRef(s))
            h1, h2 = copy(x), copy(y)
            rotate!(h1, h2, c, s)
            @test Array(d1) ≈ h1
            @test Array(d2) ≈ h2
        end

        A = rand(T, m, m)
        dA = ROCArray(A)
        @testset "gemv!" begin
            d = copy(dy)
            # mixing device- and host-side scalars
            rocBLAS.gemv!('N', ROCRef(α), dA, dx, β, d)
            @test Array(d) ≈ α * A * x + β * y
        end

        B, C = rand(T, m, m), rand(T, m, m)
        dB, dC = ROCArray(B), ROCArray(C)
        @testset "gemm!" begin
            d = copy(dC)
            rocBLAS.gemm!('N', 'N', ROCRef(α), dA, dB, ROCRef(β), d)
            @test Array(d) ≈ α * A * B + β * C
            # scalars that are elements of another array
            s = ROCArray([α, β])
            d = copy(dC)
            rocBLAS.gemm!('N', 'N', ROCRef(s, 1), dA, dB, ROCRef(s, 2), d)
            @test Array(d) ≈ α * A * B + β * C
        end

        @testset "geam!" begin
            d = similar(dC)
            rocBLAS.geam!('N', 'N', ROCRef(α), dA, β, dB, d)
            @test Array(d) ≈ α * A + β * B
        end

        if T <: Complex
            @testset "real scalars" begin
                a = rand(real(T))
                d = copy(dx)
                rocBLAS.scal!(m, ROCRef(a), d, 1)
                @test Array(d) ≈ a * x

                H = Matrix(Hermitian(A))
                dH = ROCArray(H)
                rocBLAS.her!('U', ROCRef(a), dx, dH)
                @test triu(Array(dH)) ≈ triu(H + a * x * x')
            end
        end

        # the handle is put back in the host pointer mode
        @test pointer_mode() == rocBLAS.rocblas_pointer_mode_host
    end

    @testset "gemm_ex!" begin
        A, B, C = rand(Float16, m, m), rand(Float16, m, m), rand(Float16, m, m)
        dA, dB, dC = ROCArray(A), ROCArray(B), ROCArray(C)
        # 16-bit inputs compute in Float32, so do the scalars
        rocBLAS.gemm_ex!('N', 'N', ROCRef(2f0), dA, dB, ROCRef(3f0), dC)
        @test Array(dC) ≈ 2 * A * B + 3 * C rtol=1e-2
        @test_throws ArgumentError rocBLAS.gemm_ex!('N', 'N', ROCRef(Float16(2)), dA, dB, 1, dC)
    end
end

@testset "Device-side scalars in Level 2 and 3" begin
    # `f(out, scalars...)` performs an operation that updates `out`, and returns it. compare
    # performing it with host-side scalars (whose results are tested above) to performing it
    # with device-side scalars, a mix of both, and one-element arrays.
    dup(x) = x isa Vector ? map(copy, x) : copy(x)
    host(x) = x isa Vector ? map(Array, x) : Array(x)
    function test_device_scalars(f, out, scalars...)
        expected = host(f(dup(out), scalars...))
        # make sure the operation does something, so that comparing the results is meaningful
        @test expected != host(out)
        @test host(f(dup(out), map(ROCRef, scalars)...)) ≈ expected
        @test host(f(dup(out), map(s -> ROCArray([s]), scalars)...)) ≈ expected
        if length(scalars) > 1
            @test host(f(dup(out), ROCRef(first(scalars)), Base.tail(scalars)...)) ≈ expected
            @test host(f(dup(out), Base.front(scalars)..., ROCRef(last(scalars)))) ≈ expected
        end
    end

    p, q, kl, ku = 12, 9, 2, 3
    @testset for T in (Float32, Float64, ComplexF32, ComplexF64)
        R = real(T)
        α, β = rand(T) + 1, rand(T) + 1
        rα, rβ = rand(R) + 1, rand(R) + 1
        A, B, C = ROCArray(rand(T, p, p)), ROCArray(rand(T, p, q)), ROCArray(rand(T, p, q))
        S = ROCArray(rand(T, p, p))  # square output
        x, y = ROCArray(rand(T, p)), ROCArray(rand(T, p))
        # well-conditioned triangular matrix, for the solves
        Tri = ROCArray(triu(rand(T, p, p)) + p * I)

        @testset "Level 2" begin
            @testset "gbmv!" begin
                # banded storage of a p×q matrix
                Ab = ROCArray(rand(T, kl + ku + 1, q))
                xq = ROCArray(rand(T, q))
                test_device_scalars(y, α, β) do y, α, β
                    rocBLAS.gbmv!('N', p, kl, ku, α, Ab, xq, β, y)
                end
            end
            @testset "symv!" begin
                test_device_scalars(y, α, β) do y, α, β
                    rocBLAS.symv!('U', α, A, x, β, y)
                end
            end
            @testset "ger!" begin
                test_device_scalars(S, α) do S, α
                    rocBLAS.ger!(α, x, y, S)
                end
            end
            @testset "syr!" begin
                test_device_scalars(S, α) do S, α
                    rocBLAS.syr!('U', α, x, S)
                end
            end
            if T <: Real
                @testset "sbmv!" begin
                    Ab = ROCArray(rand(T, kl + 1, p))
                    test_device_scalars(y, α, β) do y, α, β
                        rocBLAS.sbmv!('U', kl, α, Ab, x, β, y)
                    end
                end
            else
                @testset "hemv!" begin
                    test_device_scalars(y, α, β) do y, α, β
                        rocBLAS.hemv!('U', α, A, x, β, y)
                    end
                end
                @testset "hbmv!" begin
                    Ab = ROCArray(rand(T, kl + 1, p))
                    test_device_scalars(y, α, β) do y, α, β
                        rocBLAS.hbmv!('U', kl, α, Ab, x, β, y)
                    end
                end
                @testset "her2!" begin
                    test_device_scalars(S, α) do S, α
                        rocBLAS.her2!('U', α, x, y, S)
                    end
                end
            end
        end

        @testset "Level 3" begin
            @testset "symm!" begin
                test_device_scalars(C, α, β) do C, α, β
                    rocBLAS.symm!('L', 'U', α, A, B, β, C)
                end
            end
            @testset "syrk!" begin
                test_device_scalars(S, α, β) do S, α, β
                    rocBLAS.syrk!('U', 'N', α, B, β, S)
                end
            end
            @testset "syr2k!" begin
                test_device_scalars(S, α, β) do S, α, β
                    rocBLAS.syr2k!('U', 'N', α, B, C, β, S)
                end
            end
            @testset "trmm!" begin
                test_device_scalars(C, α) do C, α
                    rocBLAS.trmm!('L', 'U', 'N', 'N', α, Tri, B, C)
                end
            end
            @testset "trsm!" begin
                test_device_scalars(B, α) do B, α
                    rocBLAS.trsm!('L', 'U', 'N', 'N', α, Tri, B)
                end
            end
            @testset "trsm_batched!" begin
                As = [Tri, ROCArray(triu(rand(T, p, p)) + p * I)]
                Bs = [ROCArray(rand(T, p, q)) for _ in 1:2]
                test_device_scalars(Bs, α) do Bs, α
                    rocBLAS.trsm_batched!('L', 'U', 'N', 'N', α, As, Bs)
                end
            end
            if T <: Complex
                @testset "hemm!" begin
                    test_device_scalars(C, α, β) do C, α, β
                        rocBLAS.hemm!('L', 'U', α, A, B, β, C)
                    end
                end
                @testset "herk!" begin
                    test_device_scalars(S, rα, rβ) do S, α, β
                        rocBLAS.herk!('U', 'N', α, B, β, S)
                    end
                end
                @testset "her2k!" begin
                    test_device_scalars(S, α, rβ) do S, α, β
                        rocBLAS.her2k!('U', 'N', α, B, C, β, S)
                    end
                end
            end
        end
    end

    @testset "batched GEMM ($T)" for T in (Float16, Float32, Float64, ComplexF32, ComplexF64)
        α, β = rand(T) + 1, rand(T) + 1
        A, B, C = ROCArray(rand(T, p, q, 3)), ROCArray(rand(T, q, p, 3)), ROCArray(rand(T, p, p, 3))
        @testset "gemm_batched! (3D)" begin
            test_device_scalars(C, α, β) do C, α, β
                rocBLAS.gemm_batched!('N', 'N', α, A, B, β, C)
            end
        end
        @testset "gemm_batched! (vectors)" begin
            As = [A[:, :, i] for i in 1:3]
            Bs = [B[:, :, i] for i in 1:3]
            Cs = [C[:, :, i] for i in 1:3]
            test_device_scalars(Cs, α, β) do Cs, α, β
                rocBLAS.gemm_batched!('N', 'N', α, As, Bs, β, Cs)
            end
        end
        @testset "gemm_batched! (views)" begin
            # views into one array, so all but the first start at an offset in its buffer
            As = [view(A, :, :, i) for i in 1:3]
            Bs = [view(B, :, :, i) for i in 1:3]
            hA, hB, hC = Array(A), Array(B), Array(C)
            C2 = copy(C)
            rocBLAS.gemm_batched!('N', 'N', α, As, Bs, β, [view(C2, :, :, i) for i in 1:3])
            hC2 = Array(C2)
            for i in 1:3
                @test hC2[:, :, i] ≈ α * hA[:, :, i] * hB[:, :, i] + β * hC[:, :, i]
            end
        end
        if T != Float16  # rocBLAS has no hgemm_strided_batched
            @testset "gemm_strided_batched!" begin
                test_device_scalars(C, α, β) do C, α, β
                    rocBLAS.gemm_strided_batched!('N', 'N', α, A, B, β, C)
                end
            end
        end
    end
end
