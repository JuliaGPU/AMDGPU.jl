using Test
using AMDGPU
using AMDGPU: ROCVector, ROCMatrix, ROCArray
using AMDGPU.rocSPARSE
using SparseArrays
using LinearAlgebra

@assert AMDGPU.functional(:rocsparse)

n = 32
p = 5
blockdim = 4

@testset "Preconditioners" begin
    @testset "$SparseMatrixType" for SparseMatrixType in (ROCSparseMatrixCSR, ROCSparseMatrixCSC, ROCSparseMatrixBSR)
        @testset "ILU(0) -- $elty" for elty in (Float32, Float64, ComplexF32, ComplexF64)
            A = rand(elty,n,n) + I
            A = sparse(A)
            d_A = SparseMatrixType == ROCSparseMatrixBSR ? SparseMatrixType(ROCSparseMatrixCSR(A), blockdim) : SparseMatrixType(A)
            d_P = rocSPARSE.ilu0(d_A, 'O')
            @test mapreduce(isfinite, &, collect(nonzeros(d_P)))
        end

        @testset "IC(0) -- $elty" for elty in (Float32, Float64, ComplexF32, ComplexF64)
            A = rand(elty,n,n)
            A = A * A'
            A = sparse(A)
            d_A = SparseMatrixType == ROCSparseMatrixBSR ? SparseMatrixType(ROCSparseMatrixCSR(A), blockdim) : SparseMatrixType(A)
            d_P = rocSPARSE.ic0(d_A, 'O')
            @test mapreduce(isfinite, &, collect(nonzeros(d_P)))
        end
    end
end

@testset "Triangular solves" begin
    @testset "$SparseMatrixType" for SparseMatrixType in (ROCSparseMatrixCSR, ROCSparseMatrixCSC, ROCSparseMatrixBSR)
        @testset "y = T \\ x -- $elty" for elty in (Float32, Float64, ComplexF32, ComplexF64)
            for (trans, op) in (('N', identity), ('T', transpose), ('C', adjoint))
                (trans == 'C') && continue
                for uplo in ('L', 'U')
                    for diag in ('N', 'U')
                        @testset "trans = $trans | uplo = $uplo | diag = $diag" begin
                            T = rand(elty,n,n)
                            T = uplo == 'L' ? tril(T) : triu(T)
                            T = diag == 'N' ? T : T - Diagonal(T) + I
                            T = sparse(T)
                            d_T = SparseMatrixType == ROCSparseMatrixBSR ?
                                SparseMatrixType(ROCSparseMatrixCSR(T), blockdim) :
                                SparseMatrixType(T)
                            x = rand(elty,n)
                            d_x = ROCVector{elty}(x)
                            d_y = rocSPARSE.sv2(trans, uplo, diag, d_T, d_x, 'O')
                            y = op(T) \ x
                            @test collect(d_y) ≈ y
                        end
                    end
                end
            end
        end

        @testset "Y = T \\ X -- $elty" for elty in (Float32, Float64, ComplexF32, ComplexF64)
            for (transT, opT) in (('N', identity), ('T', transpose), ('C', adjoint))
                (transT == 'C') && continue
                for (transX, opX) in (('N', identity), ('T', transpose))
                    for uplo in ('L', 'U')
                        for diag in ('N', 'U')
                            @testset "transT = $transT | transX = $transX | uplo = $uplo | diag = $diag" begin
                                T = rand(elty,n,n)
                                T = uplo == 'L' ? tril(T) : triu(T)
                                T = diag == 'N' ? T : T - Diagonal(T) + I
                                T = sparse(T)
                                d_T = SparseMatrixType == ROCSparseMatrixBSR ?
                                    SparseMatrixType(ROCSparseMatrixCSR(T), blockdim) :
                                    SparseMatrixType(T)
                                X = transX == 'N' ? rand(elty,n,p) : rand(elty,p,n)
                                d_X = ROCMatrix{elty}(X)
                                d_Y = rocSPARSE.sm2(transT, transX, uplo, diag, d_T, d_X, 'O')
                                Y = opT(T) \ opX(X)
                                @test collect(d_Y) ≈ (transX == 'N' ? Y : transpose(Y))
                            end
                        end
                    end
                end
            end
        end
    end
end

@testset "zero pivots" begin
    # All diagonal entries are stored, so the analysis finds no missing pivot. Eliminating the
    # first or third column makes the next pivot zero.
    formats = (ROCSparseMatrixCSR, ROCSparseMatrixCSC, S -> ROCSparseMatrixBSR(ROCSparseMatrixCSR(S), 2))
    full(M) = (S = sparse(ones(4, 4)); nonzeros(S) .= vec(M); S)
    for f in (rocSPARSE.ic0, rocSPARSE.ilu0), format in formats,
        M in ([1 1 0 0; 1 1 0 0; 0 0 2 0; 0 0 0 2], [2 0 0 0; 0 2 0 0; 0 0 1 1; 0 0 1 1])
        @test_throws "zero_pivot" f(format(full(M)), 'O')
    end

    x, X = ROCArray(ones(4)), ROCArray(ones(4, 2))
    T = triu(ones(4, 4)) + 3I
    T[3, 3] = 0
    for format in formats
        dT = format(full(T))
        @test_throws "zero_pivot" rocSPARSE.sv2('N', 'U', 'N', dT, x, 'O')
        @test_throws "zero_pivot" rocSPARSE.sm2('N', 'N', 'U', 'N', dT, X, 'O')
        # a unit diagonal is not read
        @test Array(rocSPARSE.sv2('N', 'U', 'U', dT, x, 'O')) ≈ UnitUpperTriangular(T) \ ones(4)
        @test Array(rocSPARSE.sm2('N', 'N', 'U', 'U', dT, X, 'O')) ≈ UnitUpperTriangular(T) \ ones(4, 2)
    end
end

@testset "BSR matrices with partial blocks" begin
    dA = ROCSparseMatrixBSR(ROCSparseMatrixCSR(sparse(ones(5, 5) + 5I)), 2)
    x, X = ROCArray(ones(5)), ROCArray(ones(5, 2))
    @test_throws ArgumentError rocSPARSE.mv!('N', 1.0, dA, x, 0.0, similar(x), 'O')
    @test_throws ArgumentError rocSPARSE.mm!('N', 'N', 1.0, dA, X, 0.0, similar(X), 'O')
    @test_throws ArgumentError rocSPARSE.sv2('N', 'U', 'N', dA, x, 'O')
    @test_throws ArgumentError rocSPARSE.sm2('N', 'N', 'U', 'N', dA, X, 'O')
    @test_throws ArgumentError rocSPARSE.ic0(dA, 'O')
    @test_throws ArgumentError rocSPARSE.ilu0(dA, 'O')
end
