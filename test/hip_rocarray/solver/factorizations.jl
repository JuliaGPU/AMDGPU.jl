using Test
using AMDGPU
using AMDGPU: ROCArray, @allowscalar
using AMDGPU.rocSOLVER
using LinearAlgebra

@assert AMDGPU.functional(:rocsolver)

m, n = 15, 10
p = 5

@testset "potrf! -- potrs!" begin
    @testset "elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
        A    = rand(elty,n,n)
        A    = A*A' + I
        B    = rand(elty,n,p)
        d_A  = ROCArray(A)
        d_B  = ROCArray(B)

        LAPACK.potrf!('L',d_A)
        LAPACK.potrs!('U',d_A,d_B)
        LAPACK.potrf!('L',A)
        LAPACK.potrs!('U',A,B)
        @test B ≈ collect(d_B)
    end

    @testset "elty = $elty strided" for elty in [Float32, Float64, ComplexF32, ComplexF64]
        A    = rand(elty,n*2,n*2)
        A    = A*A' + I
        B    = rand(elty,n,p)
        d_A  = view(ROCArray(A),1:n,1:n)
        d_B  = ROCArray(B)

        LAPACK.potrf!('L',d_A)
        LAPACK.potrs!('U',copy(d_A),d_B)
        LAPACK.potrf!('L',view(A,1:n,1:n))
        LAPACK.potrs!('U',copy(view(A,1:n,1:n)),B)
        @test B ≈ collect(d_B)
    end
end

@testset "cholesky \\ b" begin
    @testset "elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
        A = rand(elty, n, n); A = A * A' + n * I
        b = rand(elty, n)
        B = rand(elty, n, p)
        dA, db, dB = ROCArray(A), ROCArray(b), ROCArray(B)

        @test Array(cholesky(dA) \ db) ≈ cholesky(A) \ b
        @test Array(cholesky(dA) \ dB) ≈ cholesky(A) \ B
    end

    @testset "mixed eltypes" begin
        A = rand(Float32, n, n); A = A * A' + n * I
        b = rand(Float64, n)
        B = rand(Float64, n, p)
        dA, db, dB = ROCArray(A), ROCArray(b), ROCArray(B)

        @test Array(cholesky(dA) \ db) ≈ cholesky(A) \ b rtol=sqrt(eps(Float32))
        @test Array(cholesky(dA) \ dB) ≈ cholesky(A) \ B rtol=sqrt(eps(Float32))
    end
end

@testset "lu \\ b" begin
    @testset "elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
        A = rand(elty, n, n)
        b = rand(elty, n)
        B = rand(elty, n, p)
        dA, db, dB = ROCArray(A), ROCArray(b), ROCArray(B)

        @test Array(lu(dA) \ db) ≈ lu(A) \ b
        @test Array(lu(dA) \ dB) ≈ lu(A) \ B
    end

    @testset "mixed eltypes" begin
        A = rand(Float32, n, n)
        b = rand(Float64, n)
        B = rand(Float64, n, p)
        dA, db, dB = ROCArray(A), ROCArray(b), ROCArray(B)

        @test Array(lu(dA) \ db) ≈ lu(A) \ b rtol=sqrt(eps(Float32))
        @test Array(lu(dA) \ dB) ≈ lu(A) \ B rtol=sqrt(eps(Float32))
    end

    @testset "check kwarg" begin
        dS = ROCArray(zeros(Float32, n, n))
        @test_throws LinearAlgebra.SingularException lu(dS)
        @test_nowarn lu(dS; check=false)
        @test_nowarn lu!(copy(dS); allowsingular=true)
        if VERSION >= v"1.12.0-DEV.0"
            @test_nowarn lu(dS; allowsingular=true)
        end
    end
end

@testset "sytrf!" begin
    @testset "elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
        A = rand(elty,n,n)
        A = A + A'
        d_A = ROCArray(A)
        d_A,d_ipiv,info = rocSOLVER.sytrf!('U',d_A)
        LinearAlgebra.checknonsingular(info)
        h_A = collect(d_A)
        h_ipiv = collect(d_ipiv)
        A, ipiv = LAPACK.sytrf!('U',A)
        @test ipiv == h_ipiv
        @test A ≈ h_A
    end
end

@testset "geblttrf! -- geblttrs!" begin
    @testset "elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
        @testset "n = $n" for n in (1, ) # 8, 16)
            @testset "nblocks = $nblocks" for nblocks in (4, 8, 16, 32)
                nrhs = 1
                p = n * nblocks
                A = rand(elty, n, n, nblocks-1)
                B = rand(elty, n, n, nblocks)
                C = rand(elty, n, n, nblocks-1)
                R = rand(elty, n, nblocks, nrhs)

                M = zeros(elty, p, p)
                RHS = zeros(elty, p, nrhs)
                for k in 1:nblocks
                    offset = (k-1)*n
                    for i = 1:n
                        for j = 1:n
                            M[offset+i,offset+j] = B[i,j,k]
                            if k < nblocks
                                M[offset+n+i,offset+j] = A[i,j,k]
                                M[offset+i,offset+n+j] = C[i,j,k]
                            end
                        end
                        for j = 1:nrhs
                            RHS[offset+i,j] = R[i,k,j]
                        end
                    end
                end

                d_A = ROCArray(A)
                d_B = ROCArray(B)
                d_C = ROCArray(C)
                d_R = ROCArray(R)
                rocSOLVER.geblttrf!(d_A, d_B, d_C)

                L = zeros(elty, p, p)
                U = zeros(elty, p, p)
                B2 = collect(d_B)
                C2 = collect(d_C)
                for k in 1:nblocks
                    offset = (k-1)*n
                    for i = 1:n
                        for j = 1:n
                            if i == j
                                U[offset+i,offset+j] = one(elty)
                            end
                            L[offset+i,offset+j] = B2[i,j,k]
                            if k < nblocks
                                L[offset+n+i,offset+j] = A[i,j,k]
                                U[offset+i,offset+n+j] = C2[i,j,k]
                            end

                        end
                    end
                end
                N = L * U
                @test N ≈ M

                X = N \ RHS
                Y = similar(R)
                for k in 1:nblocks
                    for i = 1:n
                        for j = 1:nrhs
                            l = (k-1)*n + i
                            Y[i, k, j] = X[l,j]
                        end
                    end
                end
                rocSOLVER.geblttrs!(d_A, d_B, d_C, d_R)
                @test Y ≈ collect(d_R)
            end
        end
    end
end

@testset "getrf_batched! -- getri_batched!" begin
    @testset "elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
        bA = [rand(elty, m, m) for i in 1:n]
        d_bA = ROCMatrix{elty}[]
        for i in 1:n
            push!(d_bA, ROCMatrix(bA[i]))
        end

        d_ipiv, flags, d_bA = rocSOLVER.getrf_batched!(d_bA)
        h_bA = [collect(d_bA[i]) for i in 1:n]

        ipiv = Vector{Int64}[]
        for i = 1:n
            _, ipiv_i, info = LinearAlgebra.LAPACK.getrf!(bA[i])
            push!(ipiv, ipiv_i)
            @test bA[i] ≈ h_bA[i]
        end

        d_ipiv, flags, d_bA = rocSOLVER.getri_batched!(d_bA, d_ipiv)
        h_bA = [collect(d_bA[i]) for i in 1:n]
        for i = 1:n
            LinearAlgebra.LAPACK.getri!(bA[i], ipiv[i])
            @test bA[i] ≈ h_bA[i]
        end
    end
end
