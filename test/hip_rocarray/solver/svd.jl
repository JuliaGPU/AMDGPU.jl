using Test
using AMDGPU
using AMDGPU: ROCArray, @allowscalar
using AMDGPU.rocSOLVER
using LinearAlgebra

@assert AMDGPU.functional(:rocsolver)

m, n = 15, 10
p = 5

@testset "gebrd!" begin
    @testset "elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
        A                             = rand(elty,m,n)
        d_A                           = ROCArray(A)
        d_A, d_D, d_E, d_tauq, d_taup = rocSOLVER.gebrd!(d_A)
        h_A                           = collect(d_A)
        h_D                           = collect(d_D)
        h_E                           = collect(d_E)
        h_tauq                        = collect(d_tauq)
        h_taup                        = collect(d_taup)
        A,d,e,q,p                     = LAPACK.gebrd!(A)
        @test A ≈ h_A
        @test d ≈ h_D
        @test e[min(m,n)-1] ≈ h_E[min(m,n)-1]
        @test q ≈ h_tauq
        @test p ≈ h_taup
    end
end

@testset "gesvd!" begin
    @testset "elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
        A = rand(elty,m,n)
        d_A = ROCMatrix(A)
        U, Σ, Vt = rocSOLVER.gesvd!('A', 'A', d_A)
        @test A ≈ collect(U[:,1:n] * Diagonal(Σ) * Vt)

        for jobu in ('A', 'S', 'N', 'O')
            for jobvt in ('A', 'S', 'N', 'O')
                (jobu == 'A') && (jobvt == 'A') && continue
                (jobu == 'O') && (jobvt == 'O') && continue
                d_A = ROCMatrix(A)
                U2, Σ2, Vt2 = rocSOLVER.gesvd!(jobu, jobvt, d_A)
                @test Σ ≈ Σ2
            end
        end
    end
end

@testset "gesvdj!" begin
    @testset "elts = ($elty, $tol_type)" for (elty, tol_type) in [
        (ComplexF64, Float64),
        (ComplexF32, Float32),
        (Float64, Float64),
        (Float32, Float32),
    ]
        A = rand(elty, m, n)
        k = min(m, n)
        refS = svdvals(A)

        # economy factorization (default job modes)
        U, S, Vt, residual, n_sweeps, info = AMDGPU.rocSOLVER.gesvdj!(ROCMatrix(A))
        @test info == 0
        @test size(U) == (m, k) && size(Vt) == (k, n)
        @test Vector(S) ≈ refS
        @test U * Diagonal(S) * Vt ≈ ROCMatrix(A)

        # full factorization
        U, S, Vt, = AMDGPU.rocSOLVER.gesvdj!(ROCMatrix(A); jobu='A', jobvt='A')
        @test size(U) == (m, m) && size(Vt) == (n, n)
        @test Array(U)[:, 1:k] * Diagonal(Vector(S)) * Array(Vt)[1:k, :] ≈ A

        # singular values only
        U, S, Vt, = AMDGPU.rocSOLVER.gesvdj!(ROCMatrix(A); jobu='N', jobvt='N')
        @test U === C_NULL && Vt === C_NULL
        @test Vector(S) ≈ refS
    end
end

@testset "SVD with outputs, elty = $elty, $(sz[1])×$(sz[2])" for
        elty in [Float32, Float64, ComplexF32, ComplexF64], sz in ((m, n), (n, m))
    R = real(elty)
    A = rand(elty, sz...)
    k = minimum(sz)
    refS = svdvals(A)
    shapes = (((sz[1], k), (k, sz[2])), ((sz[1], sz[1]), (sz[2], sz[2])),
              ((sz[1], k), (sz[2], sz[2])), ((sz[1], 0), (0, sz[2])), ((sz[1], k), (0, sz[2])))
    @testset "$f" for f in (rocSOLVER.gesvd!, rocSOLVER.gesvdj!, rocSOLVER.gesdd!)
        for (szU, szVt) in shapes
            dS, dU, dVt = ROCVector{R}(undef, k), ROCMatrix{elty}(undef, szU), ROCMatrix{elty}(undef, szVt)
            U, S, Vt = f(ROCMatrix(A), dS, dU, dVt)
            @test U === dU && S === dS && Vt === dVt
            @test Vector(S) ≈ refS
            if !isempty(U) && !isempty(Vt)
                @test Array(U)[:, 1:k] * Diagonal(refS) * Array(Vt)[1:k, :] ≈ A
            end
        end
        @test_throws DimensionMismatch f(ROCMatrix(A), ROCVector{R}(undef, k - 1),
                                         ROCMatrix{elty}(undef, sz[1], k), ROCMatrix{elty}(undef, k, sz[2]))
        @test_throws DimensionMismatch f(ROCMatrix(A), ROCVector{R}(undef, k),
                                         ROCMatrix{elty}(undef, sz[1], k + 1), ROCMatrix{elty}(undef, k, sz[2]))
    end

    # gesvd! can overwrite A with the singular vectors
    dA = ROCMatrix(A)
    if sz[1] >= sz[2]
        U, S, Vt = rocSOLVER.gesvd!(dA, ROCVector{R}(undef, k), dA, ROCMatrix{elty}(undef, k, sz[2]))
        @test U === dA
    else
        U, S, Vt = rocSOLVER.gesvd!(dA, ROCVector{R}(undef, k), ROCMatrix{elty}(undef, sz[1], k), dA)
        @test Vt === dA
    end
    @test Array(U) * Diagonal(Vector(S)) * Array(Vt) ≈ A
    # gesvdj! and gesdd! cannot overwrite A with the singular vectors
    for f in (rocSOLVER.gesvdj!, rocSOLVER.gesdd!)
        dA = ROCMatrix(A)
        @test_throws ArgumentError f(dA, ROCVector{R}(undef, k),
                                     sz[1] >= sz[2] ? dA : ROCMatrix{elty}(undef, sz[1], k),
                                     sz[1] >= sz[2] ? ROCMatrix{elty}(undef, k, sz[2]) : dA)
    end

    # gesdd! with LAPACK's job characters
    U, S, Vt = rocSOLVER.gesdd!('S', 'S', ROCMatrix(A))
    @test Array(U) * Diagonal(Vector(S)) * Array(Vt) ≈ A
    U, S, Vt = rocSOLVER.gesdd!('A', 'A', ROCMatrix(A))
    @test size(U) == (sz[1], sz[1]) && size(Vt) == (sz[2], sz[2])
    @test Array(U)[:, 1:k] * Diagonal(Vector(S)) * Array(Vt)[1:k, :] ≈ A
    U, S, Vt = rocSOLVER.gesdd!('N', 'N', ROCMatrix(A))
    @test U === C_NULL && Vt === C_NULL && Vector(S) ≈ refS
    @test_throws ArgumentError rocSOLVER.gesdd!('O', 'N', ROCMatrix(A))

    # allocated outputs
    U, S, Vt = rocSOLVER.gesvd!(ROCMatrix(A))
    @test Array(U) * Diagonal(Vector(S)) * Array(Vt) ≈ A

    # check = false skips reading the status
    U, S, Vt = rocSOLVER.gesvdj!(ROCMatrix(A), ROCVector{R}(undef, k), ROCMatrix{elty}(undef, sz[1], k),
                                 ROCMatrix{elty}(undef, k, sz[2]); check = false)
    @test Array(U) * Diagonal(Vector(S)) * Array(Vt) ≈ A
    @test_throws LAPACKException rocSOLVER.gesvdj!(ROCMatrix(randn(elty, 64, 64)), ROCVector{R}(undef, 64),
                                                   ROCMatrix{elty}(undef, 64, 64), ROCMatrix{elty}(undef, 64, 64);
                                                   max_sweeps = 1)

    @testset "$f" for f in (rocSOLVER.gesvd!, rocSOLVER.gesvdj!, rocSOLVER.gesdd!)
        # views into larger arrays as outputs: the leading dimensions differ from the sizes
        pS = ROCVector{R}(undef, k + 3)
        pU = ROCMatrix{elty}(undef, sz[1] + 2, k + 1)
        pVt = ROCMatrix{elty}(undef, k + 2, sz[2] + 1)
        dS, dU, dVt = view(pS, 2:k+1), view(pU, 2:sz[1]+1, 1:k), view(pVt, 1:k, 2:sz[2]+1)
        U, S, Vt = f(ROCMatrix(A), dS, dU, dVt)
        @test U === dU && S === dS && Vt === dVt
        @test Vector(S) ≈ refS
        @test Array(U) * Diagonal(refS) * Array(Vt) ≈ A
        # non-unit strides are rejected
        @test_throws ErrorException f(ROCMatrix(A), view(ROCVector{R}(undef, 2k), 1:2:2k),
                                      ROCMatrix{elty}(undef, sz[1], k), ROCMatrix{elty}(undef, k, sz[2]))

        # the default of check comes from check_info!
        U, S, Vt = rocSOLVER.check_info!(false) do
            f(ROCMatrix(A), ROCVector{R}(undef, k), ROCMatrix{elty}(undef, sz[1], k),
              ROCMatrix{elty}(undef, k, sz[2]))
        end
        @test Array(U) * Diagonal(Vector(S)) * Array(Vt) ≈ A

        # empty A
        U, S, Vt = f(ROCMatrix{elty}(undef, 0, sz[2]), ROCVector{R}(undef, 0),
                     ROCMatrix{elty}(undef, 0, 0), ROCMatrix{elty}(undef, 0, sz[2]))
        @test isempty(S) && size(U) == (0, 0) && size(Vt) == (0, sz[2])
    end
end

@testset "batched SVD, elty = $elty, $(sz[1])×$(sz[2])" for
        elty in [Float32, Float64, ComplexF32, ComplexF64], sz in ((m, n), (n, m))
    R = real(elty)
    b = 3
    A = rand(elty, sz..., b)
    k = minimum(sz)
    refS = stack(svdvals(A[:, :, i]) for i in 1:b)
    function check_svd(U, S, Vt)
        hU, hS, hVt = Array(U), Array(S), Array(Vt)
        @test hS ≈ refS
        for i in 1:b
            @test hU[:, 1:k, i] * Diagonal(hS[:, i]) * hVt[1:k, :, i] ≈ A[:, :, i]
        end
    end
    pointers(A) = [ROCMatrix(A[:, :, i]) for i in 1:b]
    shapes = (((sz[1], k), (k, sz[2])), ((sz[1], sz[1]), (sz[2], sz[2])), ((sz[1], k), (sz[2], sz[2])))
    @testset "$kind" for kind in (:pointers, :strided)
        batch = kind === :pointers ? pointers : ROCArray
        gesvd = kind === :pointers ? rocSOLVER.gesvd_batched! : rocSOLVER.gesvd_strided_batched!
        gesdd = kind === :pointers ? rocSOLVER.gesdd_batched! : rocSOLVER.gesdd_strided_batched!
        gesvdj = kind === :pointers ? rocSOLVER.gesvdj_batched! : rocSOLVER.gesvdj_strided_batched!
        @testset "$f with outputs" for f in (gesvd, gesdd, gesvdj)
            for (szU, szVt) in shapes
                dS, dU, dVt = ROCMatrix{R}(undef, k, b), ROCArray{elty}(undef, szU..., b),
                              ROCArray{elty}(undef, szVt..., b)
                U, S, Vt = f(batch(A), dS, dU, dVt)
                @test U === dU && S === dS && Vt === dVt
                check_svd(U, S, Vt)
            end
            U, S, Vt = f(batch(A), ROCMatrix{R}(undef, k, b), ROCArray{elty}(undef, sz[1], 0, b),
                         ROCArray{elty}(undef, 0, sz[2], b))
            @test Array(S) ≈ refS
            @test_throws DimensionMismatch f(batch(A), ROCMatrix{R}(undef, k, b - 1),
                                             ROCArray{elty}(undef, sz[1], k, b), ROCArray{elty}(undef, k, sz[2], b))
            @test_throws DimensionMismatch f(batch(A), ROCMatrix{R}(undef, k, b),
                                             ROCArray{elty}(undef, sz[1], k, b - 1), ROCArray{elty}(undef, k, sz[2], b))
            f === gesvdj || check_svd(f(batch(A))...)
        end
        @testset "allocating forms" begin
            check_svd(gesvd('S', 'S', batch(A))...)
            U, S, Vt = gesdd('A', 'A', batch(A))
            @test size(U) == (sz[1], sz[1], b) && size(Vt) == (sz[2], sz[2], b)
            check_svd(U, S, Vt)
            U, S, Vt = gesvd('N', 'N', batch(A))
            @test U === C_NULL && Vt === C_NULL && Array(S) ≈ refS
            U, S, Vt, residual, n_sweeps, info = gesvdj(batch(A))
            check_svd(U, S, Vt)
            @test info == zeros(Cint, b) && length(residual) == length(n_sweeps) == b
            U, S, Vt, residual, n_sweeps, info = gesvdj(batch(A); jobu = 'N', jobvt = 'N', check = false)
            @test U === C_NULL && info isa ROCVector{Cint} && Array(S) ≈ refS
            @test_throws ArgumentError gesdd('O', 'N', batch(A))
            @test_throws ArgumentError gesvdj(batch(A); jobu = 'O')
        end
        @testset "failures" begin
            nanA = fill(elty(NaN), sz..., b)
            @test_throws LAPACKException gesvd('S', 'S', batch(nanA))
            # 64×64 as in the gesvdj! test: up to 58×58, rocSOLVER's Jacobi method runs
            # in a single kernel and reports no failure with `max_sweeps = 1`
            J = randn(elty, 64, 64, b)
            @test_throws LAPACKException gesvdj(batch(J), ROCMatrix{R}(undef, 64, b),
                                                ROCArray{elty}(undef, 64, 64, b),
                                                ROCArray{elty}(undef, 64, 64, b); max_sweeps = 1)
        end
    end

    # a strided batch can be overwritten with its singular vectors
    dA = ROCArray(A)
    if sz[1] >= sz[2]
        U, S, Vt = rocSOLVER.gesvd_strided_batched!(dA, ROCMatrix{R}(undef, k, b), dA, ROCArray{elty}(undef, k, sz[2], b))
        @test U === dA
    else
        U, S, Vt = rocSOLVER.gesvd_strided_batched!(dA, ROCMatrix{R}(undef, k, b), ROCArray{elty}(undef, sz[1], k, b), dA)
        @test Vt === dA
    end
    check_svd(U, S, Vt)

    # empty matrices, and an empty strided batch
    for (szA, nb) in (((0, sz[2]), b), ((sz[1], 0), b), (sz, 0))
        kA = minimum(szA)
        for (f, g) in ((rocSOLVER.gesvd_batched!, rocSOLVER.gesvd_strided_batched!),
                       (rocSOLVER.gesdd_batched!, rocSOLVER.gesdd_strided_batched!),
                       (rocSOLVER.gesvdj_batched!, rocSOLVER.gesvdj_strided_batched!))
            outs = () -> (ROCMatrix{R}(undef, kA, nb), ROCArray{elty}(undef, szA[1], kA, nb),
                          ROCArray{elty}(undef, kA, szA[2], nb))
            U, S, Vt = g(ROCArray{elty}(undef, szA..., nb), outs()...)
            @test size(S) == (kA, nb)
            nb > 0 && (U, S, Vt = f([ROCMatrix{elty}(undef, szA...) for _ in 1:nb], outs()...))
            @test size(S) == (kA, nb)
        end
        U, S, Vt, residual, n_sweeps, info = rocSOLVER.gesvdj_strided_batched!(ROCArray{elty}(undef, szA..., nb))
        @test info == zeros(Cint, nb) && n_sweeps == zeros(Cint, nb)
    end

    # the matrices of a pointer batch must agree
    @test_throws DimensionMismatch rocSOLVER.gesvd_batched!([ROCMatrix(A[:, :, 1]), ROCMatrix(A[1:end-1, :, 2])])
    @test_throws ArgumentError rocSOLVER.gesvd_batched!(ROCMatrix{elty}[])
end

@testset "gesvdx, elty = $elty, $(sz[1])×$(sz[2])" for
        elty in [Float32, Float64, ComplexF32, ComplexF64], sz in ((m, n), (n, m), (m, 1), (1, n))
    R = real(elty)
    k = minimum(sz)
    A = rand(elty, sz...)
    refS = svdvals(A)
    function check_vectors(U, S, Vt, idx)
        hU, hVt = Array(U)[:, 1:length(idx)], Array(Vt)[1:length(idx), :]
        @test hU' * hU ≈ I
        @test hVt * hVt' ≈ I
        @test hU' * A * hVt' ≈ Diagonal(Array(S)[1:length(idx)])
    end

    # all singular values
    U, S, Vt, nsv = rocSOLVER.gesvdx!(ROCMatrix(A))
    @test nsv == k
    @test Array(S) ≈ refS
    check_vectors(U, S, Vt, 1:k)

    # a zero row or column: any unit vector is a singular vector
    if k == 1
        U, S, Vt, nsv = rocSOLVER.gesvdx!(ROCMatrix(zeros(elty, sz...)))
        @test nsv == 1 && iszero(Array(S))
        @test Array(U)' * Array(U) ≈ I && Array(Vt) * Array(Vt)' ≈ I
    end

    # by index
    irange = k == 1 ? (1:1) : (2:k)
    dS = ROCVector{R}(undef, k)
    dU, dVt = ROCMatrix{elty}(undef, sz[1], length(irange)), ROCMatrix{elty}(undef, length(irange), sz[2])
    U, S, Vt, nsv = rocSOLVER.gesvdx!(ROCMatrix(A), dS, dU, dVt; irange)
    @test U === dU && S === dS && Vt === dVt
    @test nsv == length(irange)
    @test Array(S)[1:nsv] ≈ refS[irange]
    check_vectors(U, S, Vt, irange)
    # an empty `U` is not computed, so check too few vectors only where that leaves some
    length(irange) > 1 &&
        @test_throws DimensionMismatch rocSOLVER.gesvdx!(ROCMatrix(A), dS, ROCMatrix{elty}(undef, sz[1], length(irange) - 1), dVt; irange)
    @test_throws DimensionMismatch rocSOLVER.gesvdx!(ROCMatrix(A), dS, ROCMatrix{elty}(undef, sz[1] + 1, length(irange)), dVt; irange)
    @test_throws ArgumentError rocSOLVER.gesvdx!(ROCMatrix(A), dS, dU, dVt; irange = 0:1)
    @test_throws TypeError rocSOLVER.gesvdx!(ROCMatrix(A); irange = 1:2:k)

    # an empty matrix, with LAPACK's empty index range
    E = ROCMatrix{elty}(undef, 0, sz[2])
    U, S, Vt, nsv = rocSOLVER.gesvdx!(E, ROCVector{R}(undef, 0), ROCMatrix{elty}(undef, 0, 0),
                                      ROCMatrix{elty}(undef, 0, sz[2]); irange = 1:0)
    @test nsv == 0 && isempty(S)
    U, S, Vt, nsv = rocSOLVER.gesvdx!('S', 'S', 'I', ROCMatrix{elty}(undef, 0, sz[2]))
    @test nsv == 0 && size(U) == (0, 0) && size(Vt) == (0, sz[2])

    # by value, in [vl, vu)
    # with a single singular value, keep it away from the open end of the interval
    vl, vu = R(refS[end] / 2), R(k == 1 ? 2refS[1] : refS[1] / 2 + refS[end] / 2)
    sel = findall(σ -> vl ≤ σ < vu, refS)
    U, S, Vt, nsv = rocSOLVER.gesvdx!(ROCMatrix(A); vl, vu)
    @test nsv == length(sel)
    @test Array(S)[1:nsv] ≈ refS[sel]
    check_vectors(U, S, Vt, sel)
    @test_throws ArgumentError rocSOLVER.gesvdx!(ROCMatrix(A); vl = -one(R), vu)
    @test_throws ArgumentError rocSOLVER.gesvdx!(ROCMatrix(A); vl)

    # LAPACK-style arguments, without singular vectors
    U, S, Vt, nsv = rocSOLVER.gesvdx!('N', 'N', 'I', ROCMatrix(A); il = 1, iu = 1)
    @test U === C_NULL && Vt === C_NULL && nsv == 1
    @test Array(S)[1] ≈ refS[1]
    U, S, Vt, nsv = rocSOLVER.gesvdx!('S', 'N', 'A', ROCMatrix(A))
    @test size(U) == (sz[1], k) && Vt === C_NULL && Array(S) ≈ refS
    @test_throws ArgumentError rocSOLVER.gesvdx!('A', 'N', 'A', ROCMatrix(A))

    # batched
    b = 3
    Ab = rand(elty, sz..., b)
    refSb = stack(svdvals(Ab[:, :, i]) for i in 1:b)
    @testset "$kind" for kind in (:pointers, :strided)
        batch = kind === :pointers ? (A -> [ROCMatrix(A[:, :, i]) for i in 1:b]) : ROCArray
        f = kind === :pointers ? rocSOLVER.gesvdx_batched! : rocSOLVER.gesvdx_strided_batched!
        U, S, Vt, nsv = f(batch(Ab))
        @test nsv == fill(k, b)
        @test Array(S) ≈ refSb
        hU, hS, hVt = Array(U), Array(S), Array(Vt)
        for i in 1:b
            @test hU[:, :, i] * Diagonal(hS[:, i]) * hVt[:, :, i] ≈ Ab[:, :, i]
        end
        U, S, Vt, nsv = f(batch(Ab), ROCMatrix{R}(undef, k, b), ROCArray{elty}(undef, sz[1], 1, b),
                          ROCArray{elty}(undef, 0, sz[2], b); irange = 1:1)
        @test nsv == ones(Int, b)
        @test Array(S)[1, :] ≈ refSb[1, :]
        U, S, Vt, nsv = f('N', 'N', 'V', batch(Ab); vl = 0, vu = R(maximum(refSb) + 1))
        @test nsv == fill(k, b) && Array(S) ≈ refSb
        @test_throws DimensionMismatch f(batch(Ab), ROCMatrix{R}(undef, k, b), ROCArray{elty}(undef, sz[1], k, b - 1),
                                         ROCArray{elty}(undef, k, sz[2], b))
        @test_throws TypeError f(batch(Ab); irange = 1:2:k)
        U, S, Vt, nsv = f('S', 'S', 'I', batch(zeros(elty, 0, sz[2], b)))
        @test nsv == zeros(Int, b) && size(S) == (0, b)
        if kind === :strided
            # an empty batch
            U, S, Vt, nsv = f(ROCArray{elty}(undef, sz..., 0); vl = 0, vu = 1)
            @test isempty(nsv) && size(S) == (k, 0)
        end
    end
end

# rocSOLVER does not scale its input as LAPACK does, and fails for entries far from 1: the
# wrappers scale the matrix by a power of 2, and the singular values back
@testset "scaling, elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
    R = real(elty)
    k = min(m, n)
    emax = R === Float32 ? 100 : 800
    scale2(A, e) = elty <: Complex ? complex.(ldexp.(real.(A), e), ldexp.(imag.(A), e)) : ldexp.(A, e)
    A1 = rand(elty, m, n)
    singles = (A -> rocSOLVER.gesvd!('S', 'S', A), A -> rocSOLVER.gesdd!('S', 'S', A),
               A -> rocSOLVER.gesvdj!(A), A -> rocSOLVER.gesvdx!(A))

    @testset "2^$e" for e in (-emax, emax)
        A = scale2(A1, e)
        refS = svdvals(A)
        for f in singles
            U, S, Vt = f(ROCMatrix(A))
            hU, hS, hVt = Array(U), Array(S), Array(Vt)
            @test hS ≈ refS
            @test hU * Diagonal(hS) * hVt ≈ A
            @test hU' * hU ≈ I && hVt * hVt' ≈ I
        end

        # a view with a leading dimension larger than its number of rows
        U, S, Vt = rocSOLVER.gesvd!('S', 'S', view(ROCMatrix([A; A]), 1:m, :))
        @test Array(S) ≈ refS
        @test Array(U) * Diagonal(Array(S)) * Array(Vt) ≈ A

        U, S, Vt = rocSOLVER.gesvd!('S', 'S', ROCMatrix(A); check = false)
        @test Array(S) ≈ refS

        F = svd(ROCMatrix(A))
        @test Array(F.U) * Diagonal(Array(F.S)) * Array(F.Vt) ≈ A
        for alg in (rocSOLVER.QRAlgorithm(), rocSOLVER.JacobiAlgorithm())
            @test Array(svdvals(ROCMatrix(A); alg)) ≈ refS
        end

        # gesvdx by index: the entries of S past nsv are not written
        dS = fill!(ROCVector{R}(undef, k), -1)
        U, S, Vt, nsv = rocSOLVER.gesvdx!(ROCMatrix(A), dS, ROCMatrix{elty}(undef, m, 3),
                                          ROCMatrix{elty}(undef, 3, n); irange = 2:4)
        @test nsv == 3 && Array(S)[1:3] ≈ refS[2:4]
        @test all(==(-1), Array(S)[4:end])
        # by value: the bounds scale with the matrix
        vl, vu = (refS[5] + refS[4]) / 2, (refS[2] + refS[1]) / 2
        U, S, Vt, nsv = rocSOLVER.gesvdx!(ROCMatrix(A); vl, vu)
        @test nsv == 3 && Array(S)[1:3] ≈ refS[2:4]
        hU, hVt = Array(U)[:, 1:3], Array(Vt)[1:3, :]
        @test hU' * hU ≈ I && hVt * hVt' ≈ I
        @test A * hVt' ≈ hU * Diagonal(refS[2:4])
        # an interval that is empty at the scale of the matrix
        if e > 0
            U, S, Vt, nsv = rocSOLVER.gesvdx!(ROCMatrix(A); vl = 0, vu = floatmin(R))
            @test nsv == 0
        end

        # a single row, which gesvdx! handles itself
        a = scale2(rand(elty, 1, n), e)
        U, S, Vt, nsv = rocSOLVER.gesvdx!(ROCMatrix(a))
        @test nsv == 1 && Array(S) ≈ [norm(a)]
        U, S, Vt, nsv = rocSOLVER.gesvdx_strided_batched!(ROCArray(reshape(a, 1, n, 1)))
        @test nsv == [1] && Array(S) ≈ [norm(a);;]
    end

    # gesdd goes wrong closest to 1: for a matrix of this size, already for entries of 2^-12
    # (Float32) or 2^-40 (Float64)
    A = scale2(rand(elty, 96, 64), R === Float32 ? -12 : -40)
    U, S, Vt = rocSOLVER.gesdd!('S', 'S', ROCMatrix(A))
    @test Array(S) ≈ svdvals(A)
    @test Array(U) * Diagonal(Array(S)) * Array(Vt) ≈ A

    # bounds that are equal in the element type of the matrix
    @test_throws ArgumentError rocSOLVER.gesvdx!(ROCMatrix(A1); vl = 1, vu = 1 + big(2.0)^-80)

    # the residual of gesvdj is that of A'A, which holds the square of the factor
    e = R === Float32 ? 40 : 300
    r1 = rocSOLVER.gesvdj!(ROCMatrix(A1))[4]
    r2 = rocSOLVER.gesvdj!(ROCMatrix(scale2(A1, e)))[4]
    @test r2 ≈ ldexp(r1, 2e)

    # a batch whose matrices differ in scale: each matrix has its factor
    Ab = [scale2(rand(elty, m, n), e) for e in (-emax, 0, emax)]
    refSb = svdvals.(Ab)
    # an interval of singular values is one for the batch, which then shares a factor
    Ae = [scale2(rand(elty, m, n), emax) for _ in 1:3]
    refSe = svdvals.(Ae)
    # bounds in the widest gaps between the singular values of the three matrices
    σs = sort(reduce(vcat, refSe))
    gapmid(σ) = (i = argmax(diff(σ)); (σ[i] + σ[i + 1]) / 2)
    vl, vu = gapmid(σs[1:(end ÷ 2)]), gapmid(σs[(end ÷ 2 + 1):end])
    @testset "$kind" for kind in (:pointers, :strided)
        batch = kind === :pointers ? (As -> ROCMatrix.(As)) : (As -> ROCArray(stack(As)))
        suffix = kind === :pointers ? "_batched!" : "_strided_batched!"
        for (name, jobs) in (("gesvd", ('S', 'S')), ("gesdd", ('S', 'S')), ("gesvdj", ()), ("gesvdx", ()))
            U, S, Vt = getfield(rocSOLVER, Symbol(name, suffix))(jobs..., batch(Ab))
            hU, hS, hVt = Array(U), Array(S), Array(Vt)
            for i in eachindex(Ab)
                @test hS[:, i] ≈ refSb[i]
                @test hU[:, :, i] * Diagonal(hS[:, i]) * hVt[:, :, i] ≈ Ab[i]
            end
        end
        gesvdx_batch! = getfield(rocSOLVER, Symbol("gesvdx", suffix))
        # by index: the entries of S past nsv are not written
        dS = fill!(ROCMatrix{R}(undef, k, 3), -1)
        U, S, Vt, nsv = gesvdx_batch!(batch(Ab), dS, ROCArray{elty}(undef, m, 2, 3),
                                      ROCArray{elty}(undef, 2, n, 3); irange = 2:3)
        hS = Array(S)
        @test nsv == [2, 2, 2] && all(==(-1), hS[3:end, :])
        @test all(hS[1:2, i] ≈ refSb[i][2:3] for i in eachindex(Ab))
        U, S, Vt, nsv = gesvdx_batch!(batch(Ae); vl, vu)
        hS = Array(S)
        for i in eachindex(Ae)
            sel = findall(σ -> vl ≤ σ < vu, refSe[i])
            @test nsv[i] == length(sel) && hS[1:nsv[i], i] ≈ refSe[i][sel]
        end
    end

    # The scaling itself is exact: the largest absolute real or imaginary part goes to [1, 2).
    absmax(A) = maximum(rocSOLVER.svd_absmax, A)
    normalized(A) = scale2(A, -exponent(absmax(A)))
    es = R === Float32 ? (-100, -3, 0, 5, 126) : (-960, -3, 0, 5, 1022)
    As = [scale2(rand(elty, m, n), e) for e in es]
    back = [ldexp(one(R), exponent(absmax(A))) for A in As]
    for (A, c) in zip(As, back)
        dA = ROCMatrix(A)
        anrm = rocSOLVER.svd_scale!(dA)
        @test Array(dA) == normalized(A) && 1 ≤ absmax(Array(dA)) < 2
        @test Array(rocSOLVER.svd_unscale!(ROCArray(ones(R, 2)), anrm)) == [c, c]
    end
    d3 = ROCArray(stack(As))
    anrm = rocSOLVER.svd_scale!(d3)
    @test Array(d3) == stack(normalized.(As))
    @test Array(rocSOLVER.svd_unscale!(ROCArray(ones(R, 2, length(As))), anrm)) == [back'; back']
    # a vector of matrices, here views with a leading dimension larger than their number of rows
    parents = [ROCMatrix([A; A]) for A in As]
    dAs = [view(P, 1:m, :) for P in parents]
    args = rocSOLVER.batch_args(dAs, 2m)
    anrm = rocSOLVER.svd_scale!(dAs, args, m, n)
    rocSOLVER.free_batch_args(dAs, args)
    @test all(Array(P) == [normalized(A); A] for (P, A) in zip(parents, As))
    @test Array(rocSOLVER.svd_unscale!(ROCArray(ones(R, 2, length(As))), anrm)) == [back'; back']
    # and matrices wide enough to be scaled by columns instead of rows
    Ws = [scale2(rand(elty, 2, 20), e) for e in es]
    dWs = ROCMatrix.(Ws)
    args = rocSOLVER.batch_args(dWs, 2)
    rocSOLVER.svd_scale!(dWs, args, 2, 20)
    rocSOLVER.free_batch_args(dWs, args)
    @test all(Array(dW) == normalized(W) for (dW, W) in zip(dWs, Ws))
    # no factor helps a matrix of zeros or with a NaN or an Inf: it stays as it is
    for x in (0, NaN, Inf)
        A = x == 0 ? zeros(elty, m, n) : setindex!(copy(A1), x, 3, 2)
        dA = ROCMatrix(A)
        anrm = rocSOLVER.svd_scale!(dA)
        @test isequal(Array(dA), A)
        @test Array(rocSOLVER.svd_unscale!(ROCArray(ones(R, 2)), anrm)) == [1, 1]
        # nor does it change the factor of its neighbour in a vector of matrices
        dAs = [ROCMatrix(A), ROCMatrix(A1)]
        args = rocSOLVER.batch_args(dAs, m)
        anrm = rocSOLVER.svd_scale!(dAs, args, m, n)
        rocSOLVER.free_batch_args(dAs, args)
        @test isequal(Array(dAs[1]), A) && Array(dAs[2]) == normalized(A1)
        @test Array(rocSOLVER.svd_unscale!(ROCArray(ones(R, 1, 2)), anrm)) == [1 ldexp(one(R), exponent(absmax(A1)))]
    end
end

@testset "scale factors, $R" for R in [Float32, Float64]
    for a in (nextfloat(zero(R)), prevfloat(floatmin(R)), floatmin(R), R(0.75), one(R), R(1.5), floatmax(R))
        c1, c2 = rocSOLVER.svd_factors(a)
        @test significand(c1) == 1 && significand(c2) == 1 && !issubnormal(c1) && !issubnormal(c2)
        @test 1 ≤ a * c1 * c2 < 2
        @test rocSOLVER.svd_scaled(a, a) * rocSOLVER.svd_inverse(a) == a
    end
    for a in R[0, NaN, Inf]
        @test rocSOLVER.svd_factors(a) == (1, 1) && rocSOLVER.svd_inverse(a) == 1
    end
end

@testset "svd / svdvals" begin
    using AMDGPU.rocSOLVER: QRAlgorithm, JacobiAlgorithm

    # Regression test for JuliaGPU/AMDGPU.jl#837: `svd`/`cond` were wrong or crashed via the divide-and-conquer (`gesdd!`) path. Was intermittent, so loop a few times.
    @testset "#837 regression" begin
        cpu = randn(10, 10)
        gpu = ROCArray(cpu)
        for _ in 1:5
            @test Vector(svd(gpu).S) ≈ svd(cpu).S
            @test cond(gpu) ≈ cond(cpu)
        end
    end

    @testset "elty=$elty $(dm)x$(dn)" for elty in (Float32, Float64, ComplexF32, ComplexF64),
                                          (dm, dn) in ((8, 8), (10, 6), (6, 10))
        k = min(dm, dn)
        A = rand(elty, dm, dn)
        dA = ROCMatrix(A)
        refS = svdvals(A)

        @testset "alg=$alg" for alg in (JacobiAlgorithm(), QRAlgorithm())
            F = svd(dA; alg)
            @test Vector(F.S) ≈ refS
            @test Array(F.U) * Diagonal(Vector(F.S)) * Array(F.Vt) ≈ A
            @test size(F.U) == (dm, k) && size(F.Vt) == (k, dn)
            @test Vector(svdvals(dA; alg)) ≈ refS

            FF = svd(dA; full = true, alg)
            @test size(FF.U) == (dm, dm) && size(FF.Vt) == (dn, dn)
            @test Array(FF.U)[:, 1:k] * Diagonal(Vector(FF.S)) * Array(FF.Vt)[1:k, :] ≈ A
        end

        # svd! is destructive; the non-destructive svd leaves dA intact
        @test Vector(svd!(copy(dA)).S) ≈ refS
        @test Array(dA) ≈ A

        @test cond(dA) ≈ cond(A)
    end

    @testset "default = QR, elty = $elty" for elty in (Float32, Float64, ComplexF32, ComplexF64)
        # tall, wide, square and rank-deficient
        rankdef = rand(elty, n, n); rankdef[:, 2:2:end] .= rankdef[:, 1:2:end]
        for A in (rand(elty, m, n), rand(elty, n, m), rand(elty, n, n), rankdef)
            dA = ROCMatrix(A)
            F = svd(dA)
            @test Vector(F.S) ≈ svdvals(A)
            # rocSOLVER's cgesvd returns a non-unit singular vector for a zero singular value of a rank-deficient ComplexF32 matrix (reported upstream; the singular values and the reconstruction are fine): check the vectors of the non-zero singular values only there.
            r = (elty == ComplexF32 && A === rankdef) ? n ÷ 2 : length(F.S)
            @test collect(F.U[:, 1:r]' * F.U[:, 1:r]) ≈ I
            @test collect(F.Vt[1:r, :] * F.Vt[1:r, :]') ≈ I
            @test collect(F.U * Diagonal(F.S) * F.Vt) ≈ A
            @test Vector(svdvals(dA)) ≈ svdvals(A)
            # the default is QR iteration, also for LinearAlgebra's default singleton
            @test svdvals(dA) == svdvals(dA; alg = QRAlgorithm())
            @test svdvals!(copy(dA)) == svdvals(dA)
            @test svd(dA).U ≈ svd(dA; alg = QRAlgorithm()).U
            @test svd(dA; alg = LinearAlgebra.DivideAndConquer()).U ≈ svd(dA; alg = QRAlgorithm()).U
        end
        Z = ROCMatrix(zeros(elty, m, n))
        F = svd(Z)
        @test all(iszero, Array(F.S)) && all(iszero, Array(svdvals(Z)))
        @test collect(F.U' * F.U) ≈ I && collect(F.Vt * F.Vt') ≈ I
    end

    # The default resolves the small singular values of a graded matrix; rocSOLVER's Jacobi method works on A'A and loses those below sqrt(eps)·σ₁ (relative error ~1e-8 here, with info = 0).
    @testset "graded matrix, elty = $elty" for elty in (Float64, ComplexF64)
        k = 64
        Q = Matrix(qr(randn(elty, k, k)).Q); W = Matrix(qr(randn(elty, k, k)).Q)
        A = Q * Diagonal(10.0 .^ range(0, -20; length = k)) * W'
        dA = ROCMatrix(A)
        ref = svdvals(A)
        @test Vector(svdvals(dA)) ≈ ref rtol = 1e-12
        F = svd(dA)
        @test Vector(F.S) ≈ ref rtol = 1e-12
        @test norm(collect(F.U * Diagonal(F.S) * F.Vt) - A) < 1e-12 * norm(A)
    end

    # LinearAlgebra's algorithm singletons remain accepted
    @testset "alg-singleton compat" begin
        A = randn(Float64, 8, 8); dA = ROCMatrix(A); refS = svdvals(A)
        @test Vector(svd(dA; alg = LinearAlgebra.QRIteration()).S) ≈ refS
        @test Vector(svd(dA; alg = LinearAlgebra.DivideAndConquer()).S) ≈ refS
        @test Vector(svdvals(dA; alg = LinearAlgebra.QRIteration())) ≈ refS
    end
end
