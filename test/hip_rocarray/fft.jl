using Test
using AMDGPU
using AMDGPU: ROCArray

@assert AMDGPU.functional(:rocfft)

@testset "FFT" begin

using AMDGPU.rocFFT
using FFTW
using LinearAlgebra: mul!

N1 = 8
N2 = 32
N3 = 64
N4 = 8

rtol(::Type{Float16}) = 1e-2
rtol(::Type{<:Union{Float32,Float64}}) = 1e-5
rtol(::Type{Complex{T}}) where T = rtol(T)
atol(::Type{Float16}) = 1e-3
atol(::Type{<:Union{Float32,Float64}}) = 1e-8
atol(::Type{Complex{T}}) where T = atol(T)

# FFTW has no Float16 transforms: the reference for Float16 data is computed in Float32.
widen16(X::AbstractArray{Float16}) = Float32.(X)
widen16(X::AbstractArray{ComplexF16}) = ComplexF32.(X)
widen16(X) = X

## complex

function out_of_place(X::AbstractArray{T,N}) where {T <: Complex,N}
    fftw_X = fft(widen16(X))

    dX = ROCArray(X)
    p = @inferred plan_fft(dX)
    dY = p * dX
    @test isapprox(collect(dY), fftw_X; rtol=rtol(T), atol=atol(T))
    @test X ≈ collect(dX)

    Y = collect(dY)
    pinv = plan_ifft(dY)
    dZ = pinv * dY
    @test isapprox(collect(dZ), X; rtol=rtol(T), atol=atol(T))
    @test Y ≈ collect(dY)

    pinv2 = inv(p)
    dZ = pinv2 * dY
    @test isapprox(collect(dZ), X; rtol=rtol(T), atol=atol(T))
end

function in_place(X::AbstractArray{T,N}) where {T <: Complex,N}
    fftw_X = fft(widen16(X))

    dX = ROCArray(X)
    p = @inferred plan_fft!(dX)
    p * dX
    @test isapprox(collect(dX), fftw_X; rtol=rtol(T), atol=atol(T))

    pinv = plan_ifft!(dX)
    pinv * dX
    @test isapprox(collect(dX), X; rtol=rtol(T), atol=atol(T))
end

function batched(X::AbstractArray{T,N}, region) where {T <: Complex,N}
    fftw_X = fft(widen16(X), region)

    dX = ROCArray(X)
    p = @inferred plan_fft!(dX, region)
    p * dX
    @test isapprox(collect(dX), fftw_X; rtol=rtol(T), atol=atol(T))

    pinv = plan_ifft!(dX, region)
    pinv * dX
    @test isapprox(collect(dX), X; rtol=rtol(T), atol=atol(T))
end

function fftwrapper(X::AbstractArray{T}) where {T <: Complex}
    fftw_X = fft(widen16(X))

    dX = ROCArray(X)
    dY = fft(dX)
    @test typeof(dY) <: ROCArray
    @test isapprox(collect(dY), fftw_X; rtol=rtol(T), atol=atol(T))

    dZ = ifft(dY)
    @test typeof(dZ) <: ROCArray
    @test isapprox(collect(dZ), X, rtol=rtol(T), atol=atol(T))

    fft!(dX)
    @test isapprox(collect(dX), fftw_X; rtol=rtol(T), atol=atol(T))

    ifft!(dX)
    @test isapprox(collect(dX), X; rtol=rtol(T), atol=atol(T))
end

@testset for T in [ComplexF16, ComplexF32, ComplexF64]
    @testset "1D" begin
        dims = (N1,)
        X = rand(T, dims)
        out_of_place(X)
    end

    @testset "1D inplace" begin
        dims = (N1,)
        X = rand(T, dims)
        in_place(X)
    end

    @testset "2D" begin
        dims = (N1,N2)
        X = rand(T, dims)
        out_of_place(X)
    end

    @testset "2D inplace" begin
        dims = (N1,N2)
        X = rand(T, dims)
        in_place(X)
    end

    @testset "Batch 1D" begin
        dims = (N1, N2)
        X = rand(T, dims)
        batched(X, 1)

        dims = (N1, N2)
        X = rand(T, dims)
        batched(X, 2)

        dims = (N1, N2)
        X = rand(T, dims)
        batched(X, (1, 2))
    end

    @testset "3D" begin
        dims = (N1,N2,N3)
        X = rand(T, dims)
        out_of_place(X)
    end

    @testset "3D inplace" begin
        dims = (N1,N2,N3)
        X = rand(T, dims)
        in_place(X)
    end

    @testset "Batch 2D (in 3D)" begin
        dims = (N1, N2, N3)
        # for region in [(1, 2), (2, 3), (1, 3)]
        for region in [(1, 2), (2, 3)]
            X = rand(T, dims)
            batched(X, region)
        end

        X = rand(T, dims)
        @test_throws ArgumentError batched(X, (3, 1))
    end

    @testset "Batch 2D (in 4D)" begin
        dims = (N1, N2, N3, N4)
        # TODO for (1, 4) workarea allocates too much memory?
        # for region in [(1, 2), (3, 4), (1, 4)]
        for region in [(1, 2), (3, 4),]
            X = rand(T, dims)
            batched(X, region)
        end
        for region in [(1, 3), (2, 3), (2, 4)]
            X = rand(T, dims)
            @test_throws ArgumentError batched(X, region)
        end
    end

    @testset "FFT Wrappers" begin
        X = rand(T, N1)
        fftwrapper(X)

        X = rand(T, N1, N2)
        fftwrapper(X)

        X = rand(T, N1, N2, N3)
        fftwrapper(X)
    end
end

## real

function out_of_place(X::AbstractArray{T,N}) where {T <: Real,N}
    fftw_X = rfft(widen16(X))
    dX = ROCArray(X)

    p = @inferred plan_rfft(dX)
    dY = p * dX
    Y = collect(dY)
    @test isapprox(Y, fftw_X; rtol=rtol(T), atol=atol(T))
    @test X ≈ collect(dX)

    pinv = plan_irfft(dY, size(X, 1))
    dZ = pinv * dY
    @test isapprox(collect(dZ), X; rtol=rtol(T), atol=atol(T))
    @test Y ≈ collect(dY)

    pinv2 = inv(p)
    dZ = pinv2 * dY
    @test isapprox(collect(dZ), X; rtol=rtol(T), atol=atol(T))

    pinv3 = inv(pinv)
    dW = pinv3 * dX
    @test isapprox(collect(dW), Y; rtol=rtol(T), atol=atol(T))
end

function batched(X::AbstractArray{T,N},region) where {T <: Real,N}
    fftw_X = rfft(widen16(X), region)
    dX = ROCArray(X)

    p = @inferred plan_rfft(dX, region)
    dY = p * dX
    @test isapprox(collect(dY), fftw_X; rtol=rtol(T), atol=atol(T))
    @test X ≈ collect(dX)

    Y = collect(dY)
    pinv = plan_irfft(dY, size(X, region[1]), region)
    dZ = pinv * dY
    @test isapprox(collect(dZ), X; rtol=rtol(T), atol=atol(T))
    @test Y ≈ collect(dY)
end

function fftwrapper(X::AbstractArray{T}) where {T <: Real}
    fftw_X = rfft(widen16(X))
    dX = ROCArray(X)

    dY = rfft(dX)
    @test typeof(dY) <: ROCArray
    @test isapprox(collect(dY), fftw_X; rtol=rtol(T), atol=atol(T))

    @test_throws MethodError irfft(dY)
    dZ = irfft(dY, size(X, 1))
    @test typeof(dZ) <: ROCArray
    @test isapprox(collect(dZ), X; rtol=rtol(T), atol=atol(T))
end

@testset for T in [Float16, Float32, Float64]
    @testset "1D" begin
        X = rand(T, N1)
        out_of_place(X)
    end

    @testset "2D" begin
        X = rand(T, N1, N2)
        out_of_place(X)
    end

    @testset "Batch 1D" begin
        dims = (N1, N2)
        X = rand(T, dims)
        batched(X, 1)

        dims = (N1, N2)
        X = rand(T, dims)
        batched(X, 2)

        dims = (N1, N2)
        X = rand(T, dims)
        batched(X, (1, 2))
    end

    @testset "3D" begin
        X = rand(T, N1, N2, N3)
        out_of_place(X)
    end

    @testset "Batch 2D (in 3D)" begin
        dims = (N1, N2, N3)
        # TODO non-contiguous inverse not working
        # for region in [(1, 2), (2, 3), (1, 3)]
        for region in [(1, 2), (2, 3)]
            X = rand(T, dims)
            batched(X, region)
        end

        X = rand(T, dims)
        @test_throws ArgumentError batched(X, (3, 1))
    end

    @testset "Batch 2D (in 4D)" begin
        dims = (N1, N2, N3, N4)
        # for region in [(1, 2), (1, 4), (3, 4)]
        for region in [(1, 2), (3, 4)]
            X = rand(T, dims)
            batched(X, region)
        end
        for region in [(1, 3), (2, 4)]
            X = rand(T, dims)
            @test_throws ArgumentError batched(X, region)
        end
    end

    @testset "FFT Wrappers" begin
        X = rand(T, N1)
        fftwrapper(X)

        X = rand(T, N1, N2)
        fftwrapper(X)

        X = rand(T, N1, N2, N3)
        fftwrapper(X)
    end
end

@testset "FFT with view" begin
    for T in (ComplexF32, ComplexF64)
        X = rand(T, 128, 128, 2)
        X_d = ROCArray(X)

        # Perform fft with contiguous view with non-zero offsets
        # This ensures that the offsets are properly being passed to rocFFT
        fft!(view(X, :, :, 2))
        fft!(view(X_d, :, :, 2))

        @test isapprox(X, Array(X_d))
    end
end

@testset "Promoted types" begin
    @testset for T in (Float16, Float32, Float64)
        X = rand(T, 10, 10)
        d_X = ROCArray(X)

        # Float16 data is transformed in half precision, not promoted (#1259).
        Y = fft(X)
        d_Y = fft(d_X)
        @test eltype(d_Y) == complex(T)
        @test isapprox(collect(d_Y), Y; rtol=rtol(T), atol=atol(T))

        Y = ifft(X)
        d_Y = ifft(d_X)
        @test eltype(d_Y) == complex(T)
        @test isapprox(collect(d_Y), Y; rtol=rtol(T), atol=atol(T))

        Y = rfft(X)
        d_Y = rfft(d_X)
        @test eltype(d_Y) == complex(T)
        @test isapprox(collect(d_Y), Y; rtol=rtol(T), atol=atol(T))
    end

    @testset "Complex{Int}" begin
        X = rand(Complex{Int}, 10, 10)
        d_X = ROCArray(X)

        Y = fft(X)
        d_Y = fft(d_X)
        @test isapprox(collect(d_Y), Y; rtol=rtol(Float64), atol=atol(Float64))

        Y = ifft(X)
        d_Y = ifft(d_X)
        @test isapprox(collect(d_Y), Y; rtol=rtol(Float64), atol=atol(Float64))
    end

    @testset "Int" begin
        X = rand(Int, 10, 10)
        d_X = ROCArray(X)

        Y = rfft(X)
        d_Y = rfft(d_X)
        @test isapprox(collect(d_Y), Y; rtol=rtol(Float64), atol=atol(Float64))
    end
end

@testset "Float16 lengths" begin
    # Lengths need not be powers of 2, but lengths with a prime factor larger than 17
    # (rocFFT's Bluestein path, which overflows Float16) are rejected.
    X = rand(ComplexF16, 9, 17)
    @test isapprox(collect(fft(ROCArray(X))), fft(widen16(X)); rtol=rtol(Float16), atol=atol(Float16))
    X = rand(ComplexF16, 8, 19) # only transformed dimensions count
    @test isapprox(collect(fft(ROCArray(X), 1)), fft(widen16(X), 1); rtol=rtol(Float16), atol=atol(Float16))

    @test_throws ArgumentError plan_fft(ROCArray(rand(ComplexF16, 19)))
    @test_throws ArgumentError plan_fft!(ROCArray(rand(ComplexF16, 8, 23)), 2)
    @test_throws ArgumentError plan_rfft(ROCArray(rand(Float16, 2 * 1009)))
    @test_throws ArgumentError plan_brfft(ROCArray(rand(ComplexF16, 20)), 38)
end

@testset "Asynchronous" begin
    X = rand(Float32, 10, 10)
    d_X = ROCArray(X)

    p = plan_rfft(X)
    d_p = plan_rfft(d_X)

    # Whether rocFFT asks for a work buffer decides which paths `rocfft_execute`
    # takes, so record it: it is the first thing to know if this test fails.
    @info "Asynchronous FFT" workarea_bytes=length(d_p.workarea)

    Y = p * X

    for i in 1:10
        task = Threads.@spawn begin # executes FFT on separate AMDGPU stream
            yield()
            d_p * d_X
        end
        # Report which iteration failed rather than aborting the whole testset.
        d_Y = try
            fetch(task)
        catch err
            @error "Asynchronous FFT failed" iteration=i exception=(err, catch_backtrace())
            nothing
        end
        @test d_Y !== nothing && isapprox(collect(d_Y), Y; rtol=rtol(Float32), atol=atol(Float32))
    end
end

@testset "Graph capture" begin
    X = rand(Float32, N2, N1)
    Y = rfft(X, 1)
    dX, dY = ROCArray(X), ROCArray(Y)
    p = plan_rfft(dX, 1)
    # the inverse real transform overwrites its input, so it runs on a copy of it
    pinv = plan_brfft(dY, N2, 1)
    dZ = pinv * (p * dX)    # compiled and planned outside of the capture
    AMDGPU.synchronize()
    graph = AMDGPU.capture() do
        mul!(dY, p, dX)
        mul!(dZ, pinv, dY)
    end
    exec = AMDGPU.instantiate(graph)
    # a launch transforms what the arrays hold then
    for _ in 1:2
        X = rand(Float32, N2, N1)
        copyto!(dX, X)
        AMDGPU.launch(exec)
        @test isapprox(collect(dY), rfft(X, 1); rtol=rtol(Float32), atol=atol(Float32))
        @test isapprox(collect(dZ), N2 .* X; rtol=rtol(Float32), atol=atol(Float32))
    end
end

# A plan keeps its inverse, which is made when it is first used
@testset "Inverse first used in a @cached block: $name" for (name, plan, X) in (
    # rocFFT needs a work area for a prime length
    ("fft", plan_fft, rand(ComplexF32, 10007)),
    ("bfft", plan_bfft, rand(ComplexF32, 10007)),
    ("rfft", plan_rfft, rand(Float32, 10007)),
    ("brfft", x -> plan_brfft(x, 10007), rfft(rand(Float32, 10007))),
)
    dX = ROCArray(X)
    p = plan(dX)
    dY = p * dX

    cache = GPUArrays.AllocCache()
    GPUArrays.@cached cache @test Array(p \ dY) ≈ X

    # another array of the size of the work area doesn't share its memory
    workarea = inv(p).p.workarea
    @test !isempty(workarea)
    GPUArrays.@cached cache begin
        other = fill!(similar(workarea), 1)
        @test Array(p \ dY) ≈ X
        @test all(==(1), Array(other))
    end

    # and the plan still works after freeing the cache
    GPUArrays.unsafe_free!(cache)
    @test Array(p \ dY) ≈ X
end

@testset "Plan handle cache (#1053)" begin
    IH = AMDGPU.rocFFT.IDLE_HANDLES
    total_idle() = Base.@lock IH.lock AMDGPU.total_idle(IH)

    # One rfft + one brfft plan per length, built once and dropped.
    function churn(lengths)
        for len in lengths
            x = ROCArray(rand(Float32, len))
            pf = plan_rfft(x, (1,))
            y = pf * x
            pb = plan_brfft(y, len, (1,))
            pb * y
        end
        GC.gc(); GC.gc()            # run finalizers -> release_plan!
        AMDGPU.synchronize()
    end

    @testset "bookkeeping stays bounded and device memory does not leak" begin
        churn(64:2:122)                 # warm up: kernel JIT + fill the cache
        @test total_idle() <= IH.max_idle

        # First pass over fresh lengths also triggers rocFFT RTC compilation,
        # so it isn't a clean leak signal on its own.
        cold_lengths = 200:2:400
        churn(cold_lengths)
        @test total_idle() <= IH.max_idle

        # Second pass over the same lengths triggers no new RTC compilation:
        # every plan created here must end up idle or destroyed, never lost.
        created_before = AMDGPU.rocFFT.N_PLANS_CREATED[]
        destroyed_before = AMDGPU.rocFFT.N_PLANS_DESTROYED[]
        idle_before = total_idle()
        free_before, _ = AMDGPU.info()
        churn(cold_lengths)
        free_after, _ = AMDGPU.info()
        idle_after = total_idle()
        @test idle_after <= IH.max_idle
        @info "Plan handle cache churn" leaked_bytes=(free_before - free_after)

        Δcreated = AMDGPU.rocFFT.N_PLANS_CREATED[] - created_before
        Δdestroyed = AMDGPU.rocFFT.N_PLANS_DESTROYED[] - destroyed_before
        Δidle = idle_after - idle_before
        @test Δcreated == Δdestroyed + Δidle
    end
end

end # testset FFT
