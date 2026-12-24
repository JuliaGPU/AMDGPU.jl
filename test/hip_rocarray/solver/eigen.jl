using Test
using AMDGPU
using AMDGPU: ROCArray, @allowscalar
using AMDGPU.rocSOLVER
using LinearAlgebra

@assert AMDGPU.functional(:rocsolver)

m, n = 15, 10
p = 5

@testset "syevd!/heevd! with outputs, elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
    R = real(elty)
    evd! = elty <: Real ? rocSOLVER.syevd! : rocSOLVER.heevd!
    H = rand(elty, m, m); H = H + H'
    refW = eigvals(Hermitian(H))
    for uplo in ('U', 'L')
        B = uplo == 'U' ? triu(H) : tril(H)
        dW, dV = ROCVector{R}(undef, m), ROCMatrix{elty}(undef, m, m)
        W, V = evd!(ROCMatrix(B), dW, dV; uplo)
        @test W === dW && V === dV
        @test Vector(W) ≈ refW
        @test H * Array(V) ≈ Array(V) * Diagonal(refW)
        # the eigenvectors overwrite A
        dA = ROCMatrix(B)
        W, V = evd!(dA, ROCVector{R}(undef, m), dA; uplo)
        @test V === dA
        @test H * Array(V) ≈ Array(V) * Diagonal(refW)
        W, V = evd!(ROCMatrix(B), ROCVector{R}(undef, m), ROCMatrix{elty}(undef, 0, 0); uplo)
        @test Vector(W) ≈ refW
    end
    W, V = evd!(ROCMatrix(H))
    @test H * Array(V) ≈ Array(V) * Diagonal(refW)
    @test_throws DimensionMismatch evd!(ROCMatrix(H), ROCVector{R}(undef, m - 1))
    @test_throws DimensionMismatch evd!(ROCMatrix(H), ROCVector{R}(undef, m), ROCMatrix{elty}(undef, m, m - 1))
    @test_throws LAPACKException evd!(ROCMatrix(fill(elty(NaN), m, m)), ROCVector{R}(undef, m),
                                      ROCMatrix{elty}(undef, m, m))

    # views into larger arrays as outputs
    dW = view(ROCVector{R}(undef, m + 2), 2:m+1)
    dV = view(ROCMatrix{elty}(undef, m + 3, m + 1), 2:m+1, 1:m)
    W, V = evd!(ROCMatrix(H), dW, dV)
    @test W === dW && V === dV
    @test Vector(W) ≈ refW
    @test H * Array(V) ≈ Array(V) * Diagonal(refW)
    # A itself as a view
    dA = view(ROCMatrix{elty}(undef, m + 1, m), 1:m, 1:m)
    copyto!(dA, ROCMatrix(H))
    W, V = evd!(dA, ROCVector{R}(undef, m), dA)
    @test H * Array(V) ≈ Array(V) * Diagonal(refW)

    # the default of check comes from check_info!
    W, V = rocSOLVER.check_info!(false) do
        evd!(ROCMatrix(H), ROCVector{R}(undef, m), ROCMatrix{elty}(undef, m, m))
    end
    @test Vector(W) ≈ refW

    # empty A
    W, V = evd!(ROCMatrix{elty}(undef, 0, 0))
    @test isempty(W) && size(V) == (0, 0)
end

@testset "Hermitian eigensolvers, elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
    R = real(elty)
    real_elty = elty <: Real
    ev! = real_elty ? rocSOLVER.syev! : rocSOLVER.heev!
    evj! = real_elty ? rocSOLVER.syevj! : rocSOLVER.heevj!
    evx! = real_elty ? rocSOLVER.syevx! : rocSOLVER.heevx!
    H = rand(elty, m, m); H = H + H'
    refW = eigvals(Hermitian(H))
    iseig(W, V) = H * Array(V) ≈ Array(V) * Diagonal(Vector(W))

    @testset "$f with outputs" for f in (ev!, evj!, evx!)
        for uplo in ('U', 'L')
            B = uplo == 'U' ? triu(H) : tril(H)
            dW, dV = ROCVector{R}(undef, m), ROCMatrix{elty}(undef, m, m)
            r = f(ROCMatrix(B), dW, dV; uplo)
            W, V = r
            @test W === dW && V === dV
            f === evx! && @test r[3] == m
            @test Vector(W) ≈ refW
            @test iseig(W, V)
            W, = f(ROCMatrix(B), ROCVector{R}(undef, m), ROCMatrix{elty}(undef, 0, 0); uplo)
            @test Vector(W) ≈ refW
        end
        W, V = f(ROCMatrix(H))
        @test iseig(W, V)
        @test_throws DimensionMismatch f(ROCMatrix(H), ROCVector{R}(undef, m - 1))
        @test_throws DimensionMismatch f(ROCMatrix(H), ROCVector{R}(undef, m), ROCMatrix{elty}(undef, m, m - 1))
    end

    @testset "$f with an empty A" for f in (ev!, evj!, evx!)
        r = f(ROCMatrix{elty}(undef, 0, 0))
        @test isempty(r[1]) && size(r[2]) == (0, 0)
        f === evx! && @test r[3] == 0
        r = f(ROCMatrix{elty}(undef, 0, 0), ROCVector{R}(undef, 0), ROCMatrix{elty}(undef, 0, 0))
        @test isempty(r[1])
    end
    W, V, residual, n_sweeps, info = evj!('U', ROCMatrix{elty}(undef, 0, 0))
    @test isempty(W) && info == 0 && n_sweeps == 0

    @testset "eigenvectors overwrite A" begin
        for f in (ev!, evj!)
            dA = ROCMatrix(H)
            W, V = f(dA, ROCVector{R}(undef, m), dA)
            @test V === dA && iseig(W, V)
        end
        dA = ROCMatrix(H)
        @test_throws ArgumentError evx!(dA, ROCVector{R}(undef, m), dA)
    end

    @testset "allocating forms" begin
        W, V = ev!('U', ROCMatrix(H))
        @test Vector(W) ≈ refW && iseig(W, V)
        W, V, residual, n_sweeps, info = evj!('L', ROCMatrix(H))
        @test Vector(W) ≈ refW && iseig(W, V)
        @test info == 0 && n_sweeps ≥ 1 && residual isa R
        W, V, residual, n_sweeps, info = evj!('U', ROCMatrix(H); check = false)
        @test residual isa ROCVector{R} && n_sweeps isa ROCVector{Cint} && info isa ROCVector{Cint}
        @test Vector(W) ≈ refW
        W, Z, k = evx!('V', 'A', 'U', ROCMatrix(H))
        @test k == m && Vector(W) ≈ refW && iseig(W, Z)
        W, Z, k = evx!('N', 'I', 'U', ROCMatrix(H); il = 2, iu = 5)
        @test Z === C_NULL && k == 4 && sort(Vector(W)[1:k]) ≈ refW[2:5]
        @test_throws ArgumentError evx!('V', 'X', 'U', ROCMatrix(H))
        @test_throws ArgumentError evx!('V', 'V', 'U', ROCMatrix(H))   # vl = vu = 0
    end

    @testset "Jacobi without sorting" begin
        W, V = evj!(ROCMatrix(H), ROCVector{R}(undef, m), ROCMatrix{elty}(undef, m, m); sort = false)
        @test sort(Vector(W)) ≈ refW && iseig(W, V)
        @test_throws LAPACKException evj!(ROCMatrix(randn(elty, 64, 64) |> X -> X + X'),
                                          ROCVector{R}(undef, 64), ROCMatrix{elty}(undef, 64, 64);
                                          max_sweeps = 1)
    end

    @testset "subsets of the eigenvalues" begin
        for uplo in ('U', 'L')
            B = uplo == 'U' ? triu(H) : tril(H)
            # by index
            W, Z, k = evx!(ROCMatrix(B), ROCVector{R}(undef, m), ROCMatrix{elty}(undef, m, m);
                           uplo, irange = 3:6)
            @test k == 4
            Wk, Zk = Vector(W)[1:k], Array(Z)[:, 1:k]
            p = sortperm(Wk)
            @test Wk[p] ≈ refW[3:6]
            @test H * Zk ≈ Zk * Diagonal(Wk)
            # by value, with bounds between eigenvalues
            vl, vu = (refW[2] + refW[3]) / 2, (refW[6] + refW[7]) / 2
            W, Z, k = evx!(ROCMatrix(B), ROCVector{R}(undef, m), ROCMatrix{elty}(undef, m, m);
                           uplo, vl, vu)
            @test k == 4
            Wk, Zk = Vector(W)[1:k], Array(Z)[:, 1:k]
            @test sort(Wk) ≈ refW[3:6]
            @test H * Zk ≈ Zk * Diagonal(Wk)
            # values only
            W, _, k = evx!(ROCMatrix(B), ROCVector{R}(undef, m), ROCMatrix{elty}(undef, 0, 0);
                           uplo, irange = 1:2)
            @test k == 2 && sort(Vector(W)[1:k]) ≈ refW[1:2]
        end
        # an index range needs only as many columns in Z
        dZ = ROCMatrix{elty}(undef, m, 4)
        W, Z, k = evx!(ROCMatrix(H), ROCVector{R}(undef, m), dZ; irange = 3:6)
        @test Z === dZ && k == 4 && Vector(W)[1:k] ≈ refW[3:6]
        @test H * Array(Z) ≈ Array(Z) * Diagonal(Vector(W)[1:k])
        W, Z, k = evx!('V', 'I', 'U', ROCMatrix(H); il = 3, iu = 6)
        @test size(Z) == (m, 4) && k == 4 && Vector(W)[1:k] ≈ refW[3:6]
        @test H * Array(Z) ≈ Array(Z) * Diagonal(Vector(W)[1:k])
        @test_throws DimensionMismatch evx!(ROCMatrix(H), ROCVector{R}(undef, m),
                                            ROCMatrix{elty}(undef, m, 3); irange = 3:6)
        @test_throws DimensionMismatch evx!(ROCMatrix(H), ROCVector{R}(undef, m), dZ;
                                            vl = refW[1] - 1, vu = refW[2])
        W, Z, k = evx!('V', 'I', 'U', ROCMatrix{elty}(undef, 0, 0))
        @test isempty(W) && size(Z) == (0, 0) && k == 0
        @test_throws TypeError evx!(ROCMatrix(H); irange = 1:2:5)
        @test_throws ArgumentError evx!(ROCMatrix(H); irange = 0:2)
        @test_throws ArgumentError evx!(ROCMatrix(H); vl = -Inf, vu = 1)
        @test_throws ArgumentError evx!(ROCMatrix(H); vl = 1)
        @test_throws ArgumentError evx!(ROCMatrix(H); irange = 1:2, vl = 0, vu = 1)
    end

    @testset "failures" begin
        nanH = fill(elty(NaN), m, m)
        @test_throws LAPACKException ev!('U', ROCMatrix(nanH))
        @test_throws LAPACKException ev!(ROCMatrix(nanH), ROCVector{R}(undef, m), ROCMatrix{elty}(undef, m, m))
    end
end

# rocSOLVER does not scale its input as LAPACK does, and fails for entries far from 1: the
# wrappers scale the triangle that is read by a power of 2, and the eigenvalues back
@testset "scaling, elty = $elty" for elty in [Float32, Float64, ComplexF32, ComplexF64]
    R = real(elty)
    real_elty = elty <: Real
    ev! = real_elty ? rocSOLVER.syev! : rocSOLVER.heev!
    evd! = real_elty ? rocSOLVER.syevd! : rocSOLVER.heevd!
    evj! = real_elty ? rocSOLVER.syevj! : rocSOLVER.heevj!
    evx! = real_elty ? rocSOLVER.syevx! : rocSOLVER.heevx!
    gvd! = real_elty ? rocSOLVER.sygvd! : rocSOLVER.hegvd!
    emax = R === Float32 ? 100 : 800
    scale2(A, e) = elty <: Complex ? complex.(ldexp.(real.(A), e), ldexp.(imag.(A), e)) : ldexp.(A, e)
    # the triangle `uplo` of A, and NaN in the other one, which is not part of the matrix
    tri(A, uplo) = uplo == 'U' ? triu(A) : tril(A)
    nans(A, uplo) = (N = fill(elty(NaN), size(A)); tri(A, uplo) + (uplo == 'U' ? tril(N, -1) : triu(N, 1)))
    newW() = ROCVector{R}(undef, m)
    newV() = ROCMatrix{elty}(undef, m, m)
    H1 = rand(elty, m, m); H1 = H1 + H1'
    P1 = rand(elty, m, m); P1 = P1 * P1' + m * I

    @testset "2^$e, uplo = $uplo" for e in (-emax, emax), uplo in ('U', 'L')
        H = scale2(H1, e)
        refW = eigvals(Hermitian(H))
        B = nans(H, uplo)
        for f in (ev!, evd!, evj!, evx!)
            r = f(ROCMatrix(B), newW(), newV(); uplo)
            hW, hV = Array(r[1]), Array(r[2])
            @test hW ≈ refW
            @test H * hV ≈ hV * Diagonal(hW)
            @test hV' * hV ≈ I
            f === evx! && @test r[3] == m
            W, = f(ROCMatrix(B), newW(), ROCMatrix{elty}(undef, 0, 0); uplo)
            @test Array(W) ≈ refW
        end
        W, V = evd!(uplo, ROCMatrix(B))
        @test Array(W) ≈ refW
        W, V = ev!(uplo, ROCMatrix(B))
        @test Array(W) ≈ refW
        W, V = evd!(ROCMatrix(B), newW(), newV(); uplo, check = false)
        @test Array(W) ≈ refW

        E = eigen(Hermitian(ROCMatrix(H)))
        @test Array(E.values) ≈ refW
        @test H * Array(E.vectors) ≈ Array(E.vectors) * Diagonal(refW)

        # some of the eigenvalues, by index
        W, Z, k = evx!(ROCMatrix(B), newW(), newV(); uplo, irange = 3:6)
        @test k == 4 && Array(W)[1:k] ≈ refW[3:6]
        # by value: the bounds scale with the matrix
        vl, vu = (refW[2] + refW[3]) / 2, (refW[6] + refW[7]) / 2
        W, Z, k = evx!(ROCMatrix(B), newW(), newV(); uplo, vl, vu)
        @test k == 4 && Array(W)[1:k] ≈ refW[3:6]
        hZ = Array(Z)[:, 1:k]
        @test H * hZ ≈ hZ * Diagonal(refW[3:6])
        W, Z, k = evx!('N', 'V', uplo, ROCMatrix(B); vl, vu)
        @test k == 4 && Array(W)[1:k] ≈ refW[3:6]
        # an interval that is empty at the scale of the matrix
        vl, vu = e > 0 ? (zero(R), floatmin(R)) : (floatmax(R) / 4, floatmax(R) / 2)
        W, Z, k = evx!(ROCMatrix(B), newW(), newV(); uplo, vl, vu)
        @test k == 0
        # a positive abstol is absolute, and scales with the matrix
        W1, = evx!(ROCMatrix(nans(H1, uplo)), newW(), newV(); uplo, abstol = 1e-3)
        W, Z, k = evx!(ROCMatrix(B), newW(), newV(); uplo, abstol = ldexp(R(1e-3), e))
        @test k == m
        @test Array(W) ≈ ldexp.(Array(W1), e) rtol = 8eps(R)

        # the residual of the Jacobi method scales with the matrix
        r1 = evj!(uplo, ROCMatrix(nans(H1, uplo)))[3]
        W, V, residual = evj!(uplo, ROCMatrix(B))
        @test residual ≈ ldexp(r1, e)
        W, V, residual = evj!(uplo, ROCMatrix(B); check = false)
        @test Array(residual) ≈ [ldexp(r1, e)]
    end

    # The imaginary part of the diagonal is not part of a Hermitian matrix: LAPACK ignores it,
    # rocSOLVER's generalized solver uses it, and its Jacobi solver takes it into the norm
    # that sets its tolerance.
    if elty <: Complex
        G = im * Diagonal([floatmax(R) / 4; rand(R, m - 1) .+ 1])
        refW = eigvals(Hermitian(H1))
        W, V = evj!('U', ROCMatrix(H1 + G))
        @test Array(W) ≈ refW
        @test H1 * Array(V) ≈ Array(V) * Diagonal(refW)
        refW = eigvals(Hermitian(H1), Hermitian(P1))
        for uplo in ('U', 'L')
            W, V = gvd!(uplo, ROCMatrix(H1 + G), ROCMatrix(P1 + G))
            @test Array(W) ≈ refW
            @test H1 * Array(V) ≈ P1 * Array(V) * Diagonal(refW)
        end
        E = eigen(Hermitian(ROCMatrix(H1 + G)), Hermitian(ROCMatrix(P1 + G)))
        @test Array(E.values) ≈ refW
    end

    # the generalized problem: A and B at scales of their own; the eigenvalues have that of A
    # over that of B
    @testset "generalized, 2^$ea and 2^$eb, uplo = $uplo" for
            (ea, eb) in ((-3emax ÷ 5, 2emax ÷ 5), (3emax ÷ 5, -2emax ÷ 5), (emax, emax), (0, 0), (0, 5)),
            uplo in ('U', 'L')
        A, B = scale2(H1, ea), scale2(P1, eb)
        ref = eigen(Hermitian(A), Hermitian(B))
        dB = ROCMatrix(nans(B, uplo))
        W, V = gvd!(uplo, ROCMatrix(nans(A, uplo)), dB)
        hW, hV = Array(W), Array(V)
        @test hW ≈ ref.values
        @test A * hV ≈ B * hV * Diagonal(hW)
        @test hV' * B * hV ≈ I
        # the Cholesky factor of B is left in its triangle, the other one as it was
        F = cholesky(Hermitian(B))
        hB = Array(dB)
        @test tri(hB, uplo) ≈ (uplo == 'U' ? F.U : F.L)
        @test all(isnan, hB[i, j] for i in 1:m, j in 1:m if (uplo == 'U' ? i > j : i < j))

        E = eigen(Hermitian(ROCMatrix(A)), Hermitian(ROCMatrix(B)))
        @test Array(E.values) ≈ ref.values
    end

    # syevd goes wrong closest to 1: for a matrix of this size, already for entries of 2^-16
    # (Float32) or 2^-40 (Float64)
    A = rand(elty, 64, 64); A = scale2(A + A', R === Float32 ? -16 : -40)
    W, V = evd!('U', ROCMatrix(A))
    @test Array(W) ≈ eigvals(Hermitian(A))
    @test A * Array(V) ≈ Array(V) * Diagonal(Array(W))
    # and with it the generalized problem, for an A that is small next to B
    B = rand(elty, 64, 64); B = B * B' + 64I
    W, V = gvd!('U', ROCMatrix(A), ROCMatrix(B))
    @test Array(W) ≈ eigen(Hermitian(A), Hermitian(B)).values

    # bounds that are equal in the element type of the matrix
    @test_throws ArgumentError evx!(ROCMatrix(H1); vl = 1, vu = 1 + big(2.0)^-80)

    # The scaling itself, exactly: the triangle goes to [1, 2), the other one stays, and the
    # factor comes back. Of the diagonal of a Hermitian matrix only the real part counts, and
    # only that part is left.
    absmax(A) = maximum(rocSOLVER.scale_absmax, A)
    @testset "the scaling of the triangle $uplo, 2^$e" for uplo in ('U', 'L'), e in (-emax - 20, -7, 0, 30, emax)
        H = scale2(H1, e)
        B = nans(H, uplo)
        a = absmax(tri(H, uplo))
        # an imaginary part on the diagonal, larger than every entry
        G = copy(B)
        elty <: Complex && (G[3, 3] += im * 4a)
        dA = ROCMatrix(G)
        anrm = rocSOLVER.eigh_scale!(dA, uplo)
        @test Array(anrm) == [a;;]
        @test isequal(tri(Array(dA), uplo), tri(scale2(B, -exponent(a)), uplo))
        @test all(isnan, Array(dA)[i, j] for i in 1:m, j in 1:m if (uplo == 'U' ? i > j : i < j))
        @test 1 ≤ absmax(tri(scale2(H, -exponent(a)), uplo)) < 2
        @test Array(rocSOLVER.unscale!(ROCArray(ones(R, 2)), anrm)) == fill(ldexp(one(R), exponent(a)), 2)
        # on the host, for syevx
        dA = ROCMatrix(B)
        @test rocSOLVER.eigh_scale_host!(dA, uplo) == a
        @test isequal(tri(Array(dA), uplo), tri(scale2(B, -exponent(a)), uplo))
    end
    # no factor helps a matrix of zeros or with a NaN or an Inf: it stays as it is
    for x in (0, NaN, Inf)
        A = x == 0 ? zeros(elty, m, m) : setindex!(copy(H1), x, 2, 3)
        dA = ROCMatrix(A)
        anrm = rocSOLVER.eigh_scale!(dA, 'U')
        @test isequal(Array(dA), A)
        @test Array(rocSOLVER.unscale!(ROCArray(ones(R, 2)), anrm)) == [1, 1]
        dA, dB = ROCMatrix(A), ROCMatrix(A)
        nrms = rocSOLVER.gvd_scale!(dA, dB, 'U')
        @test isequal(Array(dA), A) && isequal(Array(dB), A)
        dW, dV = ROCArray(ones(R, 2)), ROCArray(ones(elty, 2, 2))
        rocSOLVER.gvd_unscale!(dW, dV, dB, 'U', nrms)
        @test Array(dW) == [1, 1] && Array(dV) == ones(elty, 2, 2) && isequal(Array(dB), A)
    end
    @test rocSOLVER.eigh_scale!(ROCMatrix{elty}(undef, 0, 0), 'U') === nothing
    # the generalized problem: B goes to [1/8, 1/2), by an even power of 2
    for eb in (-emax - 20, -7, 0, 1, 30, emax)
        B = scale2(P1, eb)
        dA, dB = ROCMatrix(H1), ROCMatrix(B)
        nrms = rocSOLVER.gvd_scale!(dA, dB, 'L')
        b = absmax(tril(Array(dB)))
        @test 1 / 8 ≤ b < 1 / 2
        p = exponent(absmax(tril(B))) - exponent(b)
        @test iseven(p) && isequal(tril(Array(dB)), tril(scale2(B, -p)))
        @test triu(Array(dB), 1) == triu(B, 1)
        # the eigenvalues take the power of A over that of B, the eigenvectors and the Cholesky
        # factor the square root of the power of B
        dW, dV = ROCArray(ones(R, 2)), ROCArray(ones(elty, m, m))
        rocSOLVER.gvd_unscale!(dW, dV, dB, 'L', nrms)
        @test Array(dW) == fill(ldexp(one(R), exponent(absmax(tril(H1))) - p), 2)
        @test Array(dV) == fill(elty(ldexp(one(R), -p ÷ 2)), m, m)
        @test isequal(tril(Array(dB)), tril(scale2(B, -p ÷ 2))) && triu(Array(dB), 1) == triu(B, 1)
    end
end

@testset "eigen" begin
    @testset "matrix type = $matrix_type" for (matrix_type, eltypes) in [
        (Symmetric, [Float32, Float64]),
        (Hermitian, [Float32, Float64, ComplexF32, ComplexF64]),
    ]
        @testset "elty = $elty" for elty in eltypes
            A = matrix_type(rand(elty, m, m))
            dA = ROCMatrix(A)

            E = eigen(dA)

            for k in 1:length(E.values)
                @allowscalar lambda = E.values[k]
                @test dA * E.vectors[:, k] ≈ lambda .* E.vectors[:, k]
            end
        end
    end

    # the wrapper says which triangle of its parent holds the matrix
    @testset "uplo, matrix type = $matrix_type" for (matrix_type, eltypes) in [
        (Symmetric, [Float32, Float64]),
        (Hermitian, [Float32, Float64, ComplexF32, ComplexF64]),
    ]
        @testset "elty = $elty, uplo = $uplo" for elty in eltypes, uplo in (:U, :L)
            # the two triangles of the parent hold different matrices
            M = rand(elty, m, m)
            A = matrix_type(M, uplo)

            E = eigen(matrix_type(ROCMatrix(M), uplo))

            @test Array(E.values) ≈ eigvals(A)
            V = Array(E.vectors)
            @test Matrix(A) * V ≈ V * Diagonal(Array(E.values))
        end
    end

    @testset "generalized matrix type = $matrix_type" for (matrix_type, eltypes) in [
        (Symmetric, [Float32, Float64]),
        (Hermitian, [Float32, Float64, ComplexF32, ComplexF64]),
    ]
        @testset "elty = $elty" for elty in eltypes
            A = rand(elty, m, m); A = matrix_type(A * A' + m * I)
            B = rand(elty, m, m); B = matrix_type(B * B' + m * I)
            dA = matrix_type(ROCMatrix(Matrix(A)))
            dB = matrix_type(ROCMatrix(Matrix(B)))

            E = eigen(dA, dB)

            @test Array(E.values) ≈ eigen(A, B).values
            for k in 1:length(E.values)
                @allowscalar lambda = E.values[k]
                @test dA * E.vectors[:, k] ≈ lambda .* (dB * E.vectors[:, k])
            end
        end
    end

    @testset "generalized mixed real wrappers" begin
        @testset "elty = $elty" for elty in [Float32, Float64]
            A = rand(elty, m, m); A = A * A' + m * I
            B = rand(elty, m, m); B = B * B' + m * I
            dA = ROCMatrix(A)
            dB = ROCMatrix(B)

            for (gpu_A, gpu_B, cpu_A, cpu_B) in (
                (Hermitian(dA), Symmetric(dB), Hermitian(A), Symmetric(B)),
                (Symmetric(dA), Hermitian(dB), Symmetric(A), Hermitian(B)),
            )
                E = eigen(gpu_A, gpu_B)

                @test Array(E.values) ≈ eigen(cpu_A, cpu_B).values
                for k in 1:length(E.values)
                    @allowscalar lambda = E.values[k]
                    @test gpu_A * E.vectors[:, k] ≈ lambda .* (gpu_B * E.vectors[:, k])
                end
            end
        end
    end
end
