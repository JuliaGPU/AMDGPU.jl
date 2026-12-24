using Test
using AMDGPU
using AMDGPU: ROCVector, ROCMatrix, ROCArray
using AMDGPU.rocSPARSE
using SparseArrays
using LinearAlgebra
using Adapt

@assert AMDGPU.functional(:rocsparse)

@testset "LinearAlgebra" begin
    @testset "$f(A)±$h(B) $elty" for elty in (
        Float32, Float64, ComplexF32, ComplexF64,
    ), f in (
        identity, transpose, adjoint,
    ), h in (
        identity, transpose, adjoint,
    )
        n = 10
        alpha = rand()
        beta = rand()
        A = sprand(elty, n, n, rand())
        B = sprand(elty, n, n, rand())

        dA = ROCSparseMatrixCSR(A)
        dB = ROCSparseMatrixCSR(B)

        C = f(A) + h(B)
        dC = f(dA) + h(dB)
        @test C ≈ collect(dC)

        C = f(A) - h(B)
        dC = f(dA) - h(dB)
        @test C ≈ collect(dC)
    end

    @testset "A±$f(B) $elty" for elty in (
        Float32, Float64, ComplexF32, ComplexF64,
    ), f in (
        ROCSparseMatrixCSR, ROCSparseMatrixCSC, x -> ROCSparseMatrixBSR(x, 1),
    )
        n = 10
        A = sprand(elty, n, n, rand())
        B = sprand(elty, n, n, rand())

        dA = ROCSparseMatrixCSR(A)
        dB = ROCSparseMatrixCSR(B)

        C = A + B
        dC = dA + f(dB)
        @test C ≈ collect(dC)

        C = B + A
        dC = f(dB) + dA
        @test C ≈ collect(dC)

        C = A - B
        dC = dA - f(dB)
        @test C ≈ collect(dC)

        C = B - A
        dC = f(dB) - dA
        @test C ≈ collect(dC)
    end

    @testset "$f(A)*b $elty" for elty in (
        Float32, Float64, ComplexF32, ComplexF64,
    ), f in (
        identity, transpose, adjoint,
    )
        n = 10
        alpha = rand()
        beta = rand()
        A = sprand(elty, n, n, rand())
        b = rand(elty, n)
        c = rand(elty, n)
        alpha = beta = 1.0
        c = zeros(elty, n)

        dA = ROCSparseMatrixCSR(A)
        db = ROCArray(b)
        dc = ROCArray(c)

        # test with empty inputs
        @test Array(dA * AMDGPU.zeros(elty, n, 0)) == zeros(elty, n, 0)

        LinearAlgebra.mul!(c, f(A), b, alpha, beta)
        LinearAlgebra.mul!(dc, f(dA), db, alpha, beta)
        @test c ≈ collect(dc)

        if f in (identity, transpose)
            A = A + transpose(A)
            dA = ROCSparseMatrixCSR(A)

            @assert issymmetric(A)
            LinearAlgebra.mul!(c, f(Symmetric(A)), b, alpha, beta)
            LinearAlgebra.mul!(dc, f(Symmetric(dA)), db, alpha, beta)
            @test c ≈ collect(dc)
        else
            A = A + adjoint(A)
            dA = ROCSparseMatrixCSR(A)

            @assert ishermitian(A)
            LinearAlgebra.mul!(c, f(Hermitian(A)), b, alpha, beta)
            LinearAlgebra.mul!(dc, f(Hermitian(dA)), db, alpha, beta)
            @test c ≈ collect(dc)
        end
    end

    @testset "$f(A)*$h(B) $elty" for elty in (
        Float32, Float64, ComplexF32, ComplexF64,
    ), f in (
        identity, transpose, adjoint,
    ), h in (
        identity, transpose, adjoint,
    )
        n = 10
        alpha = rand()
        beta = rand()
        A = sprand(elty, n, n, rand())
        B = rand(elty, n, n)
        C = rand(elty, n, n)

        dA = ROCSparseMatrixCSR(A)
        dB = ROCArray(B)
        dC = ROCArray(C)

        LinearAlgebra.mul!(C, f(A), h(B), alpha, beta)
        LinearAlgebra.mul!(dC, f(dA), h(dB), alpha, beta)
        @test C ≈ collect(dC)

        A = A + transpose(A)
        dA = ROCSparseMatrixCSR(A)

        @assert issymmetric(A)
        LinearAlgebra.mul!(C, f(A), h(B), alpha, beta)
        LinearAlgebra.mul!(dC, f(dA), h(dB), alpha, beta)
        @test C ≈ collect(dC)
    end

    @testset "issue #1095 ($elty)" for elty in (Float32, Float64, ComplexF32, ComplexF64)
        # Test non-square matrices
        n, m, p = 10, 20, 4
        alpha = rand()
        beta = rand()
        A = sprand(elty, n, m, rand())
        B = rand(elty, m, p)
        C = rand(elty, n, p)

        dA = ROCSparseMatrixCSR(A)
        dB = ROCArray(B)
        dC = ROCArray(C)

        LinearAlgebra.mul!(C, A, B, alpha, beta)
        LinearAlgebra.mul!(dC, dA, dB, alpha, beta)
        @test C ≈ collect(dC)

        LinearAlgebra.mul!(B, transpose(A), C, alpha, beta)
        LinearAlgebra.mul!(dB, transpose(dA), dC, alpha, beta)
        @test B ≈ collect(dB)

        LinearAlgebra.mul!(B, adjoint(A), C, alpha, beta)
        LinearAlgebra.mul!(dB, adjoint(dA), dC, alpha, beta)
        @test B ≈ collect(dB)
    end

    @testset "non-square dense × $SparseMatrixType ($elty)" for SparseMatrixType in (
        ROCSparseMatrixCSC, ROCSparseMatrixCSR, ROCSparseMatrixCOO,
    ), elty in (Float32, ComplexF64)
        # the row-major view of the dense operand had its dimensions swapped, the CSR
        # dimension check used the flipped operation, and the transposed COO descriptor
        # fed rocSPARSE a matrix that isn't sorted by its row index
        m, k, n = 4, 20, 12
        alpha = rand(elty)
        beta = rand(elty)
        A = rand(elty, m, k)
        B = sprand(elty, k, n, 0.5)
        C = rand(elty, m, n)
        dA, dB = ROCArray(A), SparseMatrixType(B)
        dC = ROCArray(C)
        mul!(dC, dA, dB, alpha, beta)
        @test collect(dC) ≈ alpha * A * B + beta * C
        At = rand(elty, k, m)
        dC = ROCArray(C)
        mul!(dC, transpose(ROCArray(At)), dB, alpha, beta)
        @test collect(dC) ≈ alpha * transpose(At) * B + beta * C
    end

    @testset "mixed complex/real sparse-dense matmul" begin
        m, k, n = 8, 10, 6
        for SparseMatrixType in (ROCSparseMatrixCSC, ROCSparseMatrixCSR, ROCSparseMatrixCOO),
            (TA, TB) in ((ComplexF32, Float32), (ComplexF64, Float64),
                         (Float32, ComplexF32), (Float64, ComplexF64))

            T = promote_type(TA, TB)
            A = sprand(TA, m, k, 0.2)
            B = rand(TB, k, n)
            D = sprand(TA, n, n, 0.2)
            E = rand(TB, n, n)

            dA = SparseMatrixType(A)
            dB = ROCArray(B)
            dD = SparseMatrixType(D)
            dE = ROCArray(E)

            dC = dA * dB
            @test dC isa ROCMatrix{T}
            @test Array(dC) ≈ A * B

            dC = dE * dD
            @test dC isa ROCMatrix{T}
            @test Array(dC) ≈ E * D
        end
    end

    @testset "ROCSparseMatrixCSR($f) $elty" for f in (
        transpose, adjoint,
    ), elty in (
        Float32, ComplexF32,
    )
        S = f(sprand(elty, 10, 10, 0.1))
        @test SparseMatrixCSC(ROCSparseMatrixCSR(S)) ≈ S

        S = sprand(elty, 10, 10, 0.1)
        T = f(ROCSparseMatrixCSR(S))
        @test SparseMatrixCSC(ROCSparseMatrixCSC(T)) ≈ f(S)

        S = sprand(elty, 10, 10, 0.1)
        T = f(ROCSparseMatrixCSC(S))
        @test SparseMatrixCSC(ROCSparseMatrixCSR(T)) ≈ f(S)
    end

    @testset "GPU adjoint/transpose round-trips ($fmt, $wrap)" for
        fmt  in (ROCSparseMatrixCSR, ROCSparseMatrixCSC, ROCSparseMatrixCOO),
        wrap in (transpose, adjoint),
        elty in (Float32, ComplexF32)

        n = 8
        S  = sprand(elty, n, n, 0.5)
        dA = fmt(S)

        # materialize the wrap into all three output formats
        dAt = wrap(dA)
        @test SparseMatrixCSC(ROCSparseMatrixCSC(dAt)) ≈ wrap(S)
        @test SparseMatrixCSC(ROCSparseMatrixCSR(dAt)) ≈ wrap(S)
        @test SparseMatrixCSC(ROCSparseMatrixCOO(dAt)) ≈ wrap(S)
    end

    # SparseArrays rejects `A ± I` for a non-square `A` since Julia 1.14, and the GPU methods
    # follow it; `A * I` works for any shape.
    plusminus_throws(dims) = VERSION >= v"1.14.0-" && dims[1] != dims[2]

    @testset "UniformScaling with $typ($dims)" for typ in (
        ROCSparseMatrixCSR, ROCSparseMatrixCSC,
    ), dims in ((10, 10), (5, 10), (10, 5))
        S = sprand(Float32, dims..., 0.1)
        dA = typ(S)

        if plusminus_throws(dims)
            @test_throws DimensionMismatch S + I
            @test_throws DimensionMismatch dA + I
            @test_throws DimensionMismatch I + dA
            @test_throws DimensionMismatch dA - I
            @test_throws DimensionMismatch I - dA
        else
            @test Array(dA + I) ≈ (S + I)
            @test Array(I + dA) ≈ (I + S)
            @test Array(dA - I) ≈ (S - I)
            @test Array(I - dA) ≈ (I - S)
        end
        @test Array(dA * I) ≈ Array(S)
        @test Array(I * dA) ≈ Array(S)
    end

    @testset "UniformScaling with ROCSparseMatrixCOO($dims)" for dims in ((10, 10), (5, 10), (10, 5))
        S  = sprand(Float32, dims..., 0.1)
        dA = ROCSparseMatrixCOO(S)
        if plusminus_throws(dims)
            @test_throws DimensionMismatch S + I
            @test_throws DimensionMismatch dA + I
            @test_throws DimensionMismatch I + dA
            @test_throws DimensionMismatch dA - I
            @test_throws DimensionMismatch I - dA
        else
            @test SparseMatrixCSC(ROCSparseMatrixCSC(dA + I)) ≈ S + I
            @test SparseMatrixCSC(ROCSparseMatrixCSC(I + dA)) ≈ I + S
            @test SparseMatrixCSC(ROCSparseMatrixCSC(dA - I)) ≈ S - I
            @test SparseMatrixCSC(ROCSparseMatrixCSC(I - dA)) ≈ I - S
        end
        @test SparseMatrixCSC(ROCSparseMatrixCSC(dA * I)) ≈ S
        @test SparseMatrixCSC(ROCSparseMatrixCSC(I * dA)) ≈ S
    end

    @testset "UniformScaling with wrapped sparse ($wrap, $typ)" for
        wrap in (transpose, adjoint),
        typ  in (ROCSparseMatrixCSR, ROCSparseMatrixCSC, ROCSparseMatrixCOO)

        S  = sprand(Float32, 10, 10, 0.3)
        dA = typ(S)
        dAt = wrap(dA)
        Sw  = wrap(S)
        @test SparseMatrixCSC(ROCSparseMatrixCSC(dAt + I)) ≈ Sw + I
        @test SparseMatrixCSC(ROCSparseMatrixCSC(I + dAt)) ≈ I + Sw
        @test SparseMatrixCSC(ROCSparseMatrixCSC(dAt - I)) ≈ Sw - I
        @test SparseMatrixCSC(ROCSparseMatrixCSC(I - dAt)) ≈ I - Sw
        @test SparseMatrixCSC(ROCSparseMatrixCSC(dAt * I)) ≈ Array(Sw)
        @test SparseMatrixCSC(ROCSparseMatrixCSC(I * dAt)) ≈ Array(Sw)
    end

    @testset "scalar multiplication with wrapped sparse ($wrap, $typ, $elty)" for
        wrap in (identity, transpose, adjoint),
        typ in (ROCSparseMatrixCSR, ROCSparseMatrixCSC, ROCSparseMatrixCOO),
        elty in (Float32, Float64, ComplexF32, ComplexF64)

        S = sprand(elty, 10, 10, 0.5)
        α = rand()
        dA = typ(S)
        dAt = wrap(dA)
        Sw = wrap(S)

        @test SparseMatrixCSC(ROCSparseMatrixCSC(α * dAt)) ≈ α * Sw
        @test SparseMatrixCSC(ROCSparseMatrixCSC(dAt * α)) ≈ Sw * α

        if wrap !== identity
            # the product is computed with the precision of the operands, before `α` widens it
            @test SparseMatrixCSC(ROCSparseMatrixCSC(α * dAt * dA)) ≈ α * Sw * S rtol=sqrt(eps(real(elty)))
        end
    end

    @testset "sparse-sparse multiplication ($typ, $elty)" for (typ, elty) in (
        (ROCSparseMatrixCSR, Float32),
        (ROCSparseMatrixCSR, ComplexF32),
        (ROCSparseMatrixCSC, Float64),
        (ROCSparseMatrixCSC, ComplexF64),
        (ROCSparseMatrixCOO, Float32),
        (ROCSparseMatrixCOO, ComplexF64),
    )
        S = sprand(elty, 10, 10, 0.4)
        dA = typ(S)
        α = rand()

        @test SparseMatrixCSC(ROCSparseMatrixCSC(dA * dA)) ≈ S * S
        @test SparseMatrixCSC(ROCSparseMatrixCSC(transpose(dA) * dA)) ≈ transpose(S) * S
        @test SparseMatrixCSC(ROCSparseMatrixCSC(adjoint(dA) * dA)) ≈ adjoint(S) * S
        @test SparseMatrixCSC(ROCSparseMatrixCSC(α * adjoint(dA) * dA)) ≈ α * adjoint(S) * S rtol=sqrt(eps(real(elty)))
    end

    @testset "Diagonal with $typ(10, 10)" for typ in (
        ROCSparseMatrixCSR, ROCSparseMatrixCSC,
    )
        S = sprand(Float32, 10, 10, 0.8)
        D = Diagonal(rand(Float32, 10))
        dA = typ(S)
        dD = adapt(ROCArray, D)

        @test Array(dA + dD) ≈ S + D
        @test Array(dD + dA) ≈ D + S
        @test Array(dA - dD) ≈ S - D
        @test Array(dD - dA) ≈ D - S
        @test Array(dA * dD) ≈ S * D
        @test Array(dD * dA) ≈ D * S

        @test (dA + dD) isa typ
        @test (dD + dA) isa typ
        @test (dA - dD) isa typ
        @test (dD - dA) isa typ
        @test (dA * dD) isa typ
        @test (dD * dA) isa typ
    end

    @testset "Diagonal with ROCSparseMatrixCOO(10, 10)" begin
        S = sprand(Float32, 10, 10, 0.8)
        D = Diagonal(rand(Float32, 10))
        dA = ROCSparseMatrixCOO(S)
        dD = adapt(ROCArray, D)
        @test SparseMatrixCSC(ROCSparseMatrixCSC(dA + dD)) ≈ S + D
        @test SparseMatrixCSC(ROCSparseMatrixCSC(dD + dA)) ≈ D + S
        @test SparseMatrixCSC(ROCSparseMatrixCSC(dA - dD)) ≈ S - D
        @test SparseMatrixCSC(ROCSparseMatrixCSC(dD - dA)) ≈ D - S
        @test SparseMatrixCSC(ROCSparseMatrixCSC(dA * dD)) ≈ S * D
        @test SparseMatrixCSC(ROCSparseMatrixCSC(dD * dA)) ≈ D * S
    end

    @testset "Diagonal with wrapped sparse ($wrap, $typ)" for
        wrap in (transpose, adjoint),
        typ  in (ROCSparseMatrixCSR, ROCSparseMatrixCSC, ROCSparseMatrixCOO)

        S  = sprand(Float32, 10, 10, 0.8)
        D  = Diagonal(rand(Float32, 10))
        dA = typ(S)
        dD = adapt(ROCArray, D)
        dAt = wrap(dA)
        Sw  = wrap(S)
        @test SparseMatrixCSC(ROCSparseMatrixCSC(dAt + dD)) ≈ Sw + D
        @test SparseMatrixCSC(ROCSparseMatrixCSC(dD + dAt)) ≈ D + Sw
        @test SparseMatrixCSC(ROCSparseMatrixCSC(dAt - dD)) ≈ Sw - D
        @test SparseMatrixCSC(ROCSparseMatrixCSC(dD - dAt)) ≈ D - Sw
        @test SparseMatrixCSC(ROCSparseMatrixCSC(dAt * dD)) ≈ Sw * D
        @test SparseMatrixCSC(ROCSparseMatrixCSC(dD * dAt)) ≈ D * Sw
    end

    @testset "COO ± COO $elty" for elty in (Float32, Float64, ComplexF32, ComplexF64)
        n = 10
        A = sprand(elty, n, n, 0.5)
        B = sprand(elty, n, n, 0.5)
        dA = ROCSparseMatrixCOO(A)
        dB = ROCSparseMatrixCOO(B)
        @test SparseMatrixCSC(ROCSparseMatrixCSC(dA + dB)) ≈ A + B
        @test SparseMatrixCSC(ROCSparseMatrixCSC(dA - dB)) ≈ A - B
    end

    @testset "products with HermOrSym operands (#1168) $elty" for elty in (
        Float32, Float64, ComplexF32, ComplexF64,
    )
        n, nB = 10, 4
        alpha = rand(elty)
        beta = rand(elty)
        # not symmetric, so that ignoring the wrapper changes the result
        A = sprand(elty, n, n, 0.3)
        D = rand(elty, n, n)
        x = rand(elty, n)
        X = rand(elty, n, nB)
        Xr = rand(elty, nB, n)
        dD, dx, dX, dXr = ROCArray(D), ROCArray(x), ROCArray(X), ROCArray(Xr)

        @testset "$SparseMatrixType" for SparseMatrixType in (
            ROCSparseMatrixCSC, ROCSparseMatrixCSR, ROCSparseMatrixCOO,
        )
            dA = SparseMatrixType(A)
            for wrap in (Symmetric, Hermitian), uplo in (:U, :L)
                # dense references, as SparseArrays can't multiply some wrapped sparse matrices
                Aw = Matrix(wrap(A, uplo))
                Dw = Matrix(wrap(D, uplo))
                Ad = Matrix(A)

                dAw = sparse(wrap(dA, uplo))
                @test dAw isa SparseMatrixType{elty}
                @test collect(dAw) ≈ Aw

                # wrapped sparse × dense
                @test collect(wrap(dA, uplo) * dx) ≈ Aw * x
                @test collect(wrap(dA, uplo) * dX) ≈ Aw * X
                y = rand(elty, n)
                dy = ROCArray(y)
                mul!(dy, wrap(dA, uplo), dx, alpha, beta)
                @test collect(dy) ≈ alpha * Aw * x + beta * y
                Y = rand(elty, n, nB)
                dY = ROCArray(Y)
                mul!(dY, wrap(dA, uplo), dX, alpha, beta)
                @test collect(dY) ≈ alpha * Aw * X + beta * Y
                if elty <: Real
                    # the materialized operand still needs eltype promotion
                    Xc = rand(complex(elty), n, nB)
                    @test collect(wrap(dA, uplo) * ROCArray(Xc)) ≈ Aw * Xc
                end

                # dense × wrapped sparse
                Yr = rand(elty, nB, n)
                dYr = ROCArray(Yr)
                mul!(dYr, dXr, wrap(dA, uplo), alpha, beta)
                @test collect(dYr) ≈ alpha * Xr * Aw + beta * Yr

                # wrapped dense operands
                @test collect(dA * wrap(dD, uplo)) ≈ Ad * Dw
                E = rand(elty, n, n)
                dE = ROCArray(E)
                mul!(dE, wrap(dD, uplo), dA, alpha, beta)
                @test collect(dE) ≈ alpha * Dw * Ad + beta * E

                # wrapped sparse × sparse
                @test collect(wrap(dA, uplo) * dA) ≈ Aw * Ad
                @test collect(dA * wrap(dA, uplo)) ≈ Ad * Aw
            end
        end

        @testset "ROCSparseMatrixBSR" begin
            dA = ROCSparseMatrixBSR(ROCSparseMatrixCSR(A), 2)
            for wrap in (Symmetric, Hermitian), uplo in (:U, :L)
                Aw = Matrix(wrap(A, uplo))
                @test collect(wrap(dA, uplo) * dx) ≈ Aw * x
                @test collect(wrap(dA, uplo) * dX) ≈ Aw * X
            end
        end
    end
end

@testset "SparseArrays.jl" begin
    @testset "findnz" begin
        n = 35
        A = sprand(n, n, 0.2)
        d_A = ROCSparseMatrixCSC(A)
        @test Array(SparseArrays.getcolptr(d_A)) == SparseArrays.getcolptr(A)

        i, j, v = findnz(A)
        d_i, d_j, d_v = findnz(d_A)
        @test Array(d_i) == i && Array(d_j) == j && Array(d_v) == v

        i = unique(sort(rand(1:n, 10)))
        vals = rand(length(i))
        d_i = ROCArray(i)
        d_vals = ROCArray(vals)
        v = sparsevec(i, vals, n)
        d_v = sparsevec(d_i, d_vals, n)
        @test Array(SparseArrays.nonzeroinds(d_v)) == v.nzind
        @test Array(d_v.nzVal) == v.nzval
        @test length(d_v) == v.n
    end
end

@testset "products that rocSPARSE does not support: $T, $S" for T in (Float32, ComplexF64), S in (
        ROCSparseMatrixCSR, ROCSparseMatrixCSC, ROCSparseMatrixCOO,
        A -> ROCSparseMatrixBSR(ROCSparseMatrixCSR(A), 2))
    # the last matrix has partial blocks in the BSR format
    for A in (sprand(T, 10, 8, 0.3), sprand(T, 7, 5, 0.5))
        dA = S(A)
        m, n = size(A)
        for op in (identity, transpose, adjoint)
            x = rand(T, size(op(A), 2))
            B, C = rand(T, size(op(A), 2), 3), rand(T, 3, size(op(A), 1))
            @test Array(op(dA) * ROCArray(x)) ≈ op(A) * x
            @test Array(op(dA) * ROCArray(B)) ≈ op(A) * B
            @test Array(op(dA) * ROCArray(permutedims(B))') ≈ op(A) * permutedims(B)'
            @test Array(ROCArray(C) * op(dA)) ≈ C * op(A)
        end
        # mixed element types, scalars that are wider than the output, and strided views
        x, y = rand(Float64, n), rand(T, m)
        @test Array(dA * ROCArray(x)) ≈ A * x
        dy = mul!(ROCArray(y), dA, ROCArray(T.(x)), 1/3, 2.0)
        @test Array(dy) ≈ mul!(copy(y), A, T.(x), 1/3, 2.0)
        dz = @view ROCArray(repeat(T.(x); inner=2))[1:2:end]
        @test Array(dA * dz) ≈ A * T.(x)
    end
end

@testset "sparse * sparse: $T, $SA, $SB" for T in (Float32, ComplexF64),
        SA in (ROCSparseMatrixCSR, ROCSparseMatrixCSC, ROCSparseMatrixCOO),
        SB in (ROCSparseMatrixCSR, ROCSparseMatrixCSC, ROCSparseMatrixCOO)
    A, B = sprand(T, 30, 20, 0.2), sprand(T, 20, 25, 0.2)
    dC = SA(A) * SB(B)
    @test dC isa SA{T,Cint}
    AMDGPU.GPUArrays.check_structure(dC)
    @test SparseMatrixCSC(dC) ≈ A * B
end

@testset "64-bit pointers and 32-bit indices: $T, $fmt" for T in (Float32, ComplexF64), fmt in (:csr, :csc)
    A, x = sprand(T, 30, 30, 0.2), rand(T, 30)
    Alias, Generic = fmt === :csr ? (ROCSparseMatrixCSR, AMDGPU.GPUArrays.GPUSparseMatrixCSR) :
        (ROCSparseMatrixCSC, AMDGPU.GPUArrays.GPUSparseMatrixCSC)
    ptr, ind, val = AMDGPU.GPUArrays.sparse_buffers(Alias(A))
    dA = Generic(ROCVector{Int64}(ptr), ind, val, size(A))
    @test !(dA isa Alias)

    @test Array(dA * ROCArray(x)) ≈ A * x
    @test isempty(AMDGPU.GPUArrays.sparse_cache(dA).plans)
    for (dB, B) in ((dA + dA, A + A), (AMDGPU.GPUArrays.GPUSparseMatrixCSC(dA), A),
                    (AMDGPU.GPUArrays.GPUSparseMatrixCSR(dA), A), (dA * dA, A * A),
                    (copy(transpose(dA)), transpose(A)))
        AMDGPU.GPUArrays.check_structure(dB)
        @test map(eltype, AMDGPU.GPUArrays.sparse_buffers(dB)) == (Int64, Int32, T)
        @test SparseMatrixCSC(dB) ≈ B
    end

    # conversions keep the pointers, unless the index type is given
    for S in (ROCSparseMatrixCSR, ROCSparseMatrixCSC)
        for (dB, B) in ((S(dA), A), (S{ComplexF32}(dA), A), (S(transpose(dA)), transpose(A)),
                        (S(adapt(Array, dA)), A))
            AMDGPU.GPUArrays.check_structure(dB)
            ptr, ind, _ = AMDGPU.GPUArrays.sparse_buffers(dB)
            @test ptr isa ROCVector{Int64} && ind isa ROCVector{Int32}
            @test SparseMatrixCSC(dB) ≈ B
        end
        @test S{T,Int32}(dA) isa S{T,Int32}
        @test SparseMatrixCSC(S{T,Int32}(dA)) == A
    end
    @test ROCSparseMatrixCOO(dA) isa ROCSparseMatrixCOO{T,Int32}
    @test SparseMatrixCSC(ROCSparseMatrixCOO(dA)) == A
    @test SparseMatrixCSC(ROCSparseMatrixBSR(dA, 2)) ≈ A

    # to a dense array, without a copy to the host
    @test which(ROCArray{T,2,AMDGPU.Mem.HIPBuffer}, Tuple{typeof(dA)}).module === rocSPARSE
    @test ROCArray(dA) isa ROCMatrix{T}
    @test Array(ROCArray(dA)) == A
    @test Array(ROCMatrix{ComplexF64}(dA)) == A
end

@testset "BSR triangular solves with $T" for T in (Float32, ComplexF64)
    # the second matrix has partial blocks, so it is converted to CSR
    for n in (8, 7)
        A = sprand(T, n, n, 0.5) + 5I
        dA = ROCSparseMatrixBSR(ROCSparseMatrixCSR(A), 2)
        b, B = rand(T, n), rand(T, n, 3)
        for W in (UpperTriangular, LowerTriangular, UnitUpperTriangular, UnitLowerTriangular)
            @test Array(W(dA) \ ROCArray(b)) ≈ W(A) \ b
            @test Array(W(dA) \ ROCArray(B)) ≈ W(A) \ B
            @test Array(transpose(W(dA)) \ ROCArray(b)) ≈ transpose(W(A)) \ b
        end
    end
end
