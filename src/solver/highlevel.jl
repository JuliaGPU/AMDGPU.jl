# default of the wrappers' `check` keyword
const check_info_scope = ScopedValues.ScopedValue(true)

"""
    check_info!(f, enabled::Bool)

Run `f` with the wrappers' check of the rocSOLVER status (LAPACK's `info`) enabled or
disabled.

After a call, [`gesvd!`](@ref), [`gesdd!`](@ref), [`gesvdj!`](@ref), `syev!`/`heev!`,
`syevd!`/`heevd!`, `syevj!`/`heevj!`, `syevx!`/`heevx!`, `sygvd!`/`hegvd!`, `geblttrf!`,
[`gesvdx!`](@ref), and the batched [`gesvd_batched!`](@ref), [`gesdd_batched!`](@ref),
[`gesvdj_batched!`](@ref) and [`gesvdx_batched!`](@ref) and their `_strided_batched!` forms
copy the status that rocSOLVER wrote to device memory back to the host, and throw if it
reports an invalid argument or a failure to converge. That copy waits for all work queued on
the stream. Code that queues many solver calls can skip it with
`check_info!(false) do ... end`, which sets the default of these wrappers' `check` keyword,
so it also covers `LinearAlgebra` functions like `svd` and `eigen` that call them. A call
that passes `check` explicitly is not affected.

Without the check, a failure that rocSOLVER reports through the status goes unreported, and
the outputs may be invalid. Arguments are still validated before the call. Wrappers that
return `info` to the caller, like `potrf!` and `getrf!`, always read it. Some rocSOLVER
routines wait for queued work internally (see [`check_info`](@ref)), so they wait with or
without the check.

The setting applies to the tasks that `f` runs and spawns, but not to tasks that were
started outside of it.

!!! note

    On Julia 1.10, `Logging.with_logger` hides the setting from the code it runs.
    Use `ScopedValues.with_logger` instead.
"""
check_info!(f::Function, enabled::Bool) = ScopedValues.with(f, check_info_scope => enabled)

"""
    check_info(devinfo::ROCVector{Cint}, chk = chklapackerror; check::Bool = check_info_scope[])

Consume the status (LAPACK's `info`) that a rocSOLVER routine wrote to the device array
`devinfo`. With `check = true`, copy it to the host (which synchronizes the stream), free
`devinfo` and pass the value to `chk`: `chklapackerror` throws an `ArgumentError` for
`info < 0` and a `LAPACKException` for `info > 0` (no convergence), `chkargsok` only the
former. With `check = false`, only free `devinfo`: no synchronization, and a failure of
the routine goes unreported. `check` defaults to the value set by [`check_info!`](@ref).

rocSOLVER routines also synchronize internally (in ROCm 7.2.3 `gesvd` and `syevd` always,
`gesvdj` beyond a few dozen rows), so skipping the check does not always let the host run
ahead.
"""
function check_info(devinfo::ROCVector{Cint}, chk = chklapackerror; check::Bool = check_info_scope[])
    if check
        info = AMDGPU.@allowscalar devinfo[1]
        AMDGPU.unsafe_free!(devinfo)
        chk(BlasInt(info))
    else
        AMDGPU.unsafe_free!(devinfo)
    end
    return
end

# `info > 0` of the generalized eigensolvers (`sygvd!`/`hegvd!`): the eigensolver failed
# (`info ≤ n`), or the leading minor `info - n` of `B` is not positive definite.
# LinearAlgebra reports both as `PosDefException`.
chkargsposdef(info::BlasInt) = (chkargsok(info); chkposdef(info))

for (fname, elty) in (
    (:rocsolver_spotrf, :Float32),
    (:rocsolver_dpotrf, :Float64),
    (:rocsolver_cpotrf, :ComplexF32),
    (:rocsolver_zpotrf, :ComplexF64),
)
    @eval begin
        function potrf!(uplo::Char, A::StridedROCMatrix{$elty})
            chkuplo(uplo)
            n = checksquare(A)
            lda = max(1, stride(A, 2))

            devinfo = ROCVector{Cint}(undef, 1)
            $fname(rocBLAS.handle(), uplo, n, A, lda, devinfo)

            info = AMDGPU.@allowscalar devinfo[1]
            AMDGPU.unsafe_free!(devinfo)
            chkargsok(BlasInt(info))

            A, info
        end
    end
end

for (fname, elty) in (
    (:rocsolver_spotrs, :Float32),
    (:rocsolver_dpotrs, :Float64),
    (:rocsolver_cpotrs, :ComplexF32),
    (:rocsolver_zpotrs, :ComplexF64),
)
    @eval begin
        function potrs!(uplo::Char, A::StridedROCMatrix{$elty}, B::StridedROCVecOrMat{$elty})
            chkuplo(uplo)
            n = checksquare(A)
            m = size(B, 1)
            nrhs = size(B, 2)
            (m == n) || throw(DimensionMismatch("first dimension of B, $m, must match second dimension of A, $n"))
            lda = max(1, stride(A, 2))
            ldb = max(1, stride(B, 2))
            $fname(rocBLAS.handle(), uplo, n, nrhs, A, lda, B, ldb)

            B
        end
    end
end

for (fname, elty) in (
    (:rocsolver_ssytrf, :Float32),
    (:rocsolver_dsytrf, :Float64),
    (:rocsolver_csytrf, :ComplexF32),
    (:rocsolver_zsytrf, :ComplexF64),
)
    @eval begin
        function sytrf!(uplo::Char, A::StridedROCMatrix{$elty})
            m, n = size(A)
            ipiv = ROCVector{Cint}(undef, n)
            sytrf!(uplo, A, ipiv)
        end

        function sytrf!(uplo::Char, A::StridedROCMatrix{$elty}, ipiv::ROCVector{Cint})
            chkuplo(uplo)
            n = checksquare(A)
            lda = max(1, stride(A, 2))

            devinfo = ROCVector{Cint}(undef, 1)
            $fname(rocBLAS.handle(), uplo, n, A, lda, ipiv, devinfo)

            info = AMDGPU.@allowscalar devinfo[1]
            AMDGPU.unsafe_free!(devinfo)
            chkargsok(BlasInt(info))

            A, ipiv, info
        end
    end
end

for (fname, elty) in (
    (:rocsolver_sgeqrf, :Float32),
    (:rocsolver_dgeqrf, :Float64),
    (:rocsolver_cgeqrf, :ComplexF32),
    (:rocsolver_zgeqrf, :ComplexF64),
)
    @eval begin
        function geqrf!(A::StridedROCMatrix{$elty})
            m, n = size(A)
            tau = ROCVector{$elty}(undef, min(m, n))
            geqrf!(A, tau)
        end

        function geqrf!(A::StridedROCMatrix{$elty}, tau::ROCVector{$elty})
            m, n = size(A)
            lda = max(1, stride(A, 2))
            $fname(rocBLAS.handle(), m, n, A, lda, tau)
            A, tau
        end
    end
end

# Blocked Householder (compact WY) application of Q
#
# Applies the reflectors from geqrf a panel at a time using only rocBLAS GEMM, TRMM and
# TRSM. Scratch space is O(nb * width), so it does not grow with the number of rows of A.
const HOUSEHOLDER_BLOCKSIZE = 128

# whether to prefer the blocked implementation even when rocSOLVER could accept the problem.
prefer_blocked(m, k) = m >= max(2^15, 8k)

# compute R for the panel V with reflector coefficients τ.
function householder_ut!(R, V1, V, tau)
    T = eltype(V)
    mv, jb = size(V)
    transv = T <: Real ? 'T' : 'C'
    V1 .= ifelse.((1:jb) .> (1:jb)', view(V, 1:jb, :), ifelse.((1:jb) .== (1:jb)', one(T), zero(T)))
    rocBLAS.gemm!(transv, 'N', one(T), V1, V1, zero(T), R)
    if mv > jb
        V2 = view(V, (jb+1):mv, :)
        rocBLAS.gemm!(transv, 'N', one(T), V2, V2, one(T), R)
    end
    R .= tau .* R
end

function householder_t!(side, adj, R, tau, W)
    T = eltype(W)
    transr = T <: Real ? 'T' : 'C'
    if side == 'L'
        if adj
            rocBLAS.trsm!('L', 'U', transr, 'U', one(T), R, W)
            W .= conj.(tau) .* W
        else
            W .= tau .* W
            rocBLAS.trsm!('L', 'U', 'N', 'U', one(T), R, W)
        end
    else
        if adj
            W .= W .* adjoint(tau)
            rocBLAS.trsm!('R', 'U', transr, 'U', one(T), R, W)
        else
            rocBLAS.trsm!('R', 'U', 'N', 'U', one(T), R, W)
            W .= W .* transpose(tau)
        end
    end
    W
end

# apply H = I - V T Vᴴ, or Hᴴ, to C from the left or the right, similar to LAPACK's larfb.
function apply_block_reflector!(side, adj, V, R, tau, C, W)
    T = eltype(C)
    mv, jb = size(V)
    transv = T <: Real ? 'T' : 'C'
    V1 = view(V, 1:jb, :)
    V2 = view(V, (jb+1):mv, :)
    if side == 'L'
        C1 = view(C, 1:jb, :)
        C2 = view(C, (jb+1):mv, :)
        rocBLAS.trmm!('L', 'L', transv, 'U', one(T), V1, C1, W)      # W = Vᴴ C
        mv > jb && rocBLAS.gemm!(transv, 'N', one(T), V2, C2, one(T), W)
        householder_t!('L', adj, R, tau, W)                         # W = op(T) W
        mv > jb && rocBLAS.gemm!('N', 'N', -one(T), V2, W, one(T), C2)
        rocBLAS.trmm!('L', 'L', 'N', 'U', one(T), V1, W, W)          # C -= V W
        C1 .-= W
    else
        C1 = view(C, :, 1:jb)
        C2 = view(C, :, (jb+1):mv)
        rocBLAS.trmm!('R', 'L', 'N', 'U', one(T), V1, C1, W)         # W = C V
        mv > jb && rocBLAS.gemm!('N', 'N', one(T), C2, V2, one(T), W)
        householder_t!('R', adj, R, tau, W)                         # W = W op(T)
        mv > jb && rocBLAS.gemm!('N', transv, -one(T), W, V2, one(T), C2)
        rocBLAS.trmm!('R', 'L', transv, 'U', one(T), V1, W, W)       # C -= W Vᴴ
        C1 .-= W
    end
    C
end

function ormqr_blocked!(side::Char, trans::Char, A::StridedROCMatrix{T},
                        tau::StridedROCVector{T}, C::StridedROCVecOrMat{T},
                        nb::Integer) where {T}
    mA = size(A, 1)
    k = length(tau)
    k == 0 && return C
    if C isa AbstractVector && !(C isa ROCVector)
        c = copy(C)
        ormqr_blocked!(side, trans, A, tau, c, nb)
        copyto!(C, c)
        AMDGPU.unsafe_free!(c)
        return C
    end
    Cm = C isa AbstractVector ? reshape(C, length(C), 1) : C
    nb = min(nb, k)
    R = similar(A, nb, nb)
    V1 = similar(A, nb, nb)
    W = side == 'L' ? similar(A, nb, size(Cm, 2)) : similar(A, size(Cm, 1), nb)
    try
        forward = (side == 'L') != (trans == 'N')
        for j in (forward ? (0:nb:k-1) : reverse(0:nb:k-1))
            jb = min(nb, k - j)
            V = view(A, (j+1):mA, (j+1):(j+jb))
            tauj = view(tau, (j+1):(j+jb))
            Rj = view(R, 1:jb, 1:jb)
            householder_ut!(Rj, view(V1, 1:jb, 1:jb), V, tauj)
            Cj = side == 'L' ? view(Cm, (j+1):mA, :) : view(Cm, :, (j+1):mA)
            Wj = side == 'L' ? view(W, 1:jb, :) : view(W, :, 1:jb)
            apply_block_reflector!(side, trans != 'N', V, Rj, tauj, Cj, Wj)
        end
    finally
        AMDGPU.unsafe_free!(R)
        AMDGPU.unsafe_free!(V1)
        AMDGPU.unsafe_free!(W)
    end
    C
end

# overwrite A[:, 1:n] with the first n columns of Q, back to front as LAPACK's orgqr does
function orgqr_blocked!(A::StridedROCMatrix{T}, tau::StridedROCVector{T}, n::Integer,
                        nb::Integer) where {T}
    m = size(A, 1)
    k = length(tau)
    if k < n
        view(A, :, (k+1):n) .= ifelse.((1:m) .== ((k+1):n)', one(T), zero(T))
    end
    k == 0 && return A
    nb = min(nb, k)
    R = similar(A, nb, nb)
    V1 = similar(A, nb, nb)
    Y = similar(A, nb, nb)
    W = similar(A, nb, n)
    try
        for j in reverse(0:nb:k-1)
            jb = min(nb, k - j)
            V = view(A, (j+1):m, (j+1):(j+jb))
            tauj = view(tau, (j+1):(j+jb))
            Rj = view(R, 1:jb, 1:jb)
            V1j = view(V1, 1:jb, 1:jb)
            householder_ut!(Rj, V1j, V, tauj)

            if j + jb < n
                apply_block_reflector!('L', false, V, Rj, tauj, view(A, (j+1):m, (j+jb+1):n),
                                       view(W, 1:jb, 1:(n-j-jb)))
            end
            Yj = view(Y, 1:jb, 1:jb)
            Yj .= adjoint(V1j)
            householder_t!('L', false, Rj, tauj, Yj)
            copyto!(view(V, 1:jb, :), V1j)
            rocBLAS.trmm!('R', 'U', 'N', 'N', -one(T), Yj, V, V)
            view(V, 1:jb, :) .+= ifelse.((1:jb) .== (1:jb)', one(T), zero(T))
            fill!(view(A, 1:j, (j+1):(j+jb)), zero(T))
        end
    finally
        AMDGPU.unsafe_free!(R)
        AMDGPU.unsafe_free!(V1)
        AMDGPU.unsafe_free!(Y)
        AMDGPU.unsafe_free!(W)
    end
    A
end

for (fname, elty) in (
    (:rocsolver_sormqr, :Float32),
    (:rocsolver_dormqr, :Float64),
    (:rocsolver_cunmqr, :ComplexF32),
    (:rocsolver_zunmqr, :ComplexF64),
)
    @eval begin
        function ormqr!(
            side::Char, trans::Char, A::StridedROCMatrix{$elty},
            τ::ROCVector{$elty}, C::StridedROCVecOrMat{$elty};
            blocksize::Union{Nothing, Integer} = nothing,
        )
            $elty <: Complex && trans == 'T' && throw(ArgumentError(
                "rocSOLVER.ormqr! supports only 'N' or 'C' for Complex types, " *
                "but `$trans` was passed."))

            trans = ($elty <: Real && trans == 'C') ? 'T' : trans

            chkside(side)
            chktrans(trans)

            m, n = (ndims(C) == 2) ? size(C) : (length(C), 1)
            k = length(τ)
            mA  = size(A, 1)

            side == 'L' && m != mA && throw(DimensionMismatch(
                "for a left-sided multiplication, the first dimension of C, $m, must equal the second dimension of A, $mA"))
            side == 'R' && n != mA && throw(DimensionMismatch(
                "for a right-sided multiplication, the second dimension of C, $m, must equal the second dimension of A, $mA"))
            side == 'L' && k > m && throw(DimensionMismatch(
                "invalid number of reflectors: k = $k should be <= m = $m"))
            side == 'R' && k > n && throw(DimensionMismatch(
                "invalid number of reflectors: k = $k should be <= n = $n"))

            lda = max(1, stride(A, 2))
            ldc = max(1, stride(C, 2))
            if blocksize === nothing && prefer_blocked(mA, k)
                blocksize = HOUSEHOLDER_BLOCKSIZE
            end
            if blocksize !== nothing
                return ormqr_blocked!(side, trans, A, τ, C, blocksize)
            end
            $fname(rocBLAS.handle(), side, trans, m, n, k, A, lda, τ, C, ldc)
            return C
        end
    end
end

for (fname, elty) in (
    (:rocsolver_sorgqr, :Float32),
    (:rocsolver_dorgqr, :Float64),
    (:rocsolver_cungqr, :ComplexF32),
    (:rocsolver_zungqr, :ComplexF64),
)
    @eval begin
        function orgqr!(
            A::StridedROCMatrix{$elty}, tau::ROCVector{$elty};
            blocksize::Union{Nothing, Integer} = nothing,
        )
            m, n = size(A)
            lda = max(1, stride(A, 2))
            k = length(tau)
            n > m && throw(DimensionMismatch(
                "A has more columns ($n) than rows ($m)"))
            k > n && throw(DimensionMismatch(
                "invalid number of reflectors: k = $k should be <= n = $n"))
            if blocksize === nothing && prefer_blocked(m, k)
                blocksize = HOUSEHOLDER_BLOCKSIZE
            end
            if blocksize !== nothing
                return orgqr_blocked!(A, tau, n, blocksize)
            end
            $fname(rocBLAS.handle(), m, n, k, A, lda, tau)
            A
        end
    end
end

for (fname, elty) in (
    (:rocsolver_sgetrf, :Float32),
    (:rocsolver_dgetrf, :Float64),
    (:rocsolver_cgetrf, :ComplexF32),
    (:rocsolver_zgetrf, :ComplexF64),
)
    @eval begin
        function getrf!(A::StridedROCMatrix{$elty})
            m, n = size(A)
            ipiv = ROCArray{Cint}(undef, min(m, n))
            getrf!(A, ipiv)
        end

        function getrf!(A::StridedROCMatrix{$elty}, ipiv::ROCVector{Cint})
            m, n = size(A)
            lda = max(1, stride(A, 2))

            devinfo = ROCArray{Cint}(undef, 1)
            $fname(rocBLAS.handle(), m, n, A, lda, ipiv, devinfo)

            info = AMDGPU.@allowscalar devinfo[1]
            AMDGPU.unsafe_free!(devinfo)
            chkargsok(BlasInt(info))

            A, ipiv, info
        end
    end
end

for (fname, elty) in (
    (:rocsolver_sgetrs, :Float32),
    (:rocsolver_dgetrs, :Float64),
    (:rocsolver_cgetrs, :ComplexF32),
    (:rocsolver_zgetrs, :ComplexF64),
)
    @eval begin
        function getrs!(
            trans::Char, A::StridedROCMatrix{$elty}, ipiv::ROCVector{Cint},
            B::StridedROCVecOrMat{$elty}
        )
            trans = ($elty <: Real && trans == 'C') ? 'T' : trans
            chktrans(trans)
            n = checksquare(A)

            size(B, 1) != n && throw(DimensionMismatch(
                "first dimension of B, $(size(B,1)), must match dimension of A, $n"))
            length(ipiv) != n && throw(DimensionMismatch(
                "length of ipiv, $(length(ipiv)), must match dimension of A, $n"))

            nrhs = size(B, 2)
            lda = max(1, stride(A, 2))
            ldb = max(1, stride(B, 2))

            $fname(rocBLAS.handle(), trans, n, nrhs, A, lda, ipiv, B, ldb)
            B
        end
    end
end

for (fname, elty) in (
    (:rocsolver_sgeblttrf_npvt, :Float32),
    (:rocsolver_dgeblttrf_npvt, :Float64),
    (:rocsolver_cgeblttrf_npvt, :ComplexF32),
    (:rocsolver_zgeblttrf_npvt, :ComplexF64),
)
    @eval begin
        function geblttrf!(A::StridedROCArray{$elty,3}, B::StridedROCArray{$elty,3}, C::StridedROCArray{$elty,3}; check::Bool = check_info_scope[])
            mA, nA, nblocksA = size(A)
            mB, nB, nblocksB = size(B)
            mC, nC, nblocksC = size(C)
            (mA == nA == mB == nB == mC == nC) || throw(DimensionMismatch("The first two dimensions of A, B and C must match"))
            (nblocksA == nblocksB - 1 == nblocksC) || throw(DimensionMismatch("Inconsistency for the last dimension of A, B and C"))

            lda = max(1, stride(A, 2))
            ldb = max(1, stride(B, 2))
            ldc = max(1, stride(C, 2))

            devinfo = ROCArray{Cint}(undef, 1)
            $fname(rocBLAS.handle(), mB, nblocksB, A, lda, B, ldb, C, ldc, devinfo)
            check_info(devinfo, chkargsok; check)
            B, C
        end
    end
end

for (fname, elty) in (
    (:rocsolver_sgeblttrs_npvt, :Float32),
    (:rocsolver_dgeblttrs_npvt, :Float64),
    (:rocsolver_cgeblttrs_npvt, :ComplexF32),
    (:rocsolver_zgeblttrs_npvt, :ComplexF64),
)
    @eval begin
        function geblttrs!(A::StridedROCArray{$elty,3}, B::StridedROCArray{$elty,3}, C::StridedROCArray{$elty,3}, X::StridedROCArray{$elty,3})
            mA, nA, nblocksA = size(A)
            mB, nB, nblocksB = size(B)
            mC, nC, nblocksC = size(C)
            mX, nblocksX, nrhs = size(X)
            (mA == nA == mB == nB == mC == nC) || throw(DimensionMismatch("The first two dimensions of A, B and C must match"))
            (mX == mA) || throw(DimensionMismatch("The first dimension of X is inconsistent with first two dimensions of A, B and C"))
            (nblocksA == nblocksB - 1 == nblocksX - 1 == nblocksC) || throw(DimensionMismatch("Inconsistency for the number of blocks in A, B, C and X"))

            lda = max(1, stride(A, 2))
            ldb = max(1, stride(B, 2))
            ldc = max(1, stride(C, 2))
            ldx = max(1, stride(X, 2))

            $fname(rocBLAS.handle(), mB, nblocksB, nrhs, A, lda, B, ldb, C, ldc, X, ldx)
            X
        end
    end
end

for (fname, elty, relty) in ((:rocsolver_sgebrd, :Float32   , :Float32),
                             (:rocsolver_dgebrd, :Float64   , :Float64),
                             (:rocsolver_cgebrd, :ComplexF32, :Float32),
                             (:rocsolver_zgebrd, :ComplexF64, :Float64))
    @eval begin
        function gebrd!(A::StridedROCMatrix{$elty})
            m, n = size(A)
            lda  = max(1, stride(A, 2))
            k    = min(m, n)
            D    = ROCVector{$relty}(undef, k)
            E    = ROCVector{$relty}(undef, k-1)
            tauq = ROCVector{$elty}(undef, k)
            taup = ROCVector{$elty}(undef, k)

            $fname(rocBLAS.handle(), m, n, A, lda, D, E, tauq, taup)
            A, D, E, tauq, taup
        end
    end
end

# The job of a singular value decomposition from the shapes of the outputs, for `U`
# (`side = :U`, with `size(U, 1) == size(A, 1)`) or `Vt` (`side = :Vt`, transposed): `'N'`
# for an empty output, `'S'` for `min(m, n)` vectors, `'A'` for all of them, or `'O'` when
# `overwrite` is allowed and the output is `A` itself.
function svd_job(A, X, side::Symbol; overwrite::Bool)
    m, n = size(A)
    minmn = min(m, n)
    isempty(X) && return 'N'
    len, nvec = side === :U ? (size(X, 1), size(X, 2)) : (size(X, 2), size(X, 1))
    dim = side === :U ? m : n
    len == dim ||
        throw(DimensionMismatch(side === :U ? "row size mismatch between A and U" :
                                              "column size mismatch between A and Vt"))
    if nvec == minmn
        X === A || return 'S'
        overwrite || throw(ArgumentError("$side cannot be A itself"))
        return 'O'
    elseif nvec == dim
        X === A && throw(ArgumentError("$side cannot be A itself"))
        return 'A'
    else
        throw(DimensionMismatch(side === :U ? "invalid column size of U" : "invalid row size of Vt"))
    end
end

# The method signatures already require `S` to have the real element type of `A`.
function check_svd_values(A, S)
    length(S) == minimum(size(A)) || throw(DimensionMismatch("length mismatch between A and S"))
end

## Scaling of the input of the SVD and symmetric eigenvalue routines

# LAPACK's SVD and symmetric eigenvalue routines scale a matrix whose entries are far from 1
# before they work on it. rocSOLVER's do not: away from 1 they return wrong singular values
# and eigenvalues, often without an error (`gesdd` already for entries of 2^-8, `syevd` for
# entries of 2^-16). The wrappers therefore multiply the matrix by the power of 2 that brings
# `a`, its largest absolute real or imaginary part, into [1, 2), and the singular values or
# eigenvalues by the inverse power. Both products are exact, and the vectors are those of the
# scaled matrix. A matrix whose `a` is 0, NaN or Inf is passed on as it is.

# the unsigned integer with the bits of a float type, the bits of its significand, its
# exponent bias
scale_bits(::Type{Float32}) = (UInt32, 23, 127)
scale_bits(::Type{Float64}) = (UInt64, 52, 1023)

# The binary exponent `e` of `a = x * 2^e`, `1 ≤ x < 2`; 0 for an `a` that is 0, NaN or Inf.
# Like `scale_pow2` it runs on the device, where `exponent` and `ldexp` are of no use: they
# have branches that throw.
@inline function scale_exponent(a::R) where {R <: Union{Float32, Float64}}
    U, p, bias = scale_bits(R)
    (zero(R) < a) & (a < R(Inf)) || return 0
    bits = reinterpret(U, a)
    field = (bits >> p) % Int
    # a subnormal number has the exponent of its leading bit
    return field == 0 ? 8 * sizeof(U) - leading_zeros(bits) - p - bias : field - bias
end

# `2^k`, for `k` from the exponent of the smallest subnormal number to that of `floatmax`
@inline function scale_pow2(::Type{R}, k::Int) where {R <: Union{Float32, Float64}}
    U, p, bias = scale_bits(R)
    return reinterpret(R, k > -bias ? ((k + bias) % U) << p : one(U) << (k + bias + p - 1))
end

# `2^k` as two powers of 2, for a `k` that one power cannot hold; otherwise the second one is
# 1. A `k` beyond what two powers hold gives the nearest such product.
@inline function scale_pow2_pair(::Type{R}, k::Int) where {R <: Union{Float32, Float64}}
    _, _, bias = scale_bits(R)
    k1 = clamp(k, 1 - bias, bias)
    return scale_pow2(R, k1), scale_pow2(R, clamp(k - k1, 1 - bias, bias))
end

# The two powers of 2 whose product scales a matrix with the largest entry `a`: a single
# power would be beyond `floatmax` for a subnormal `a`, and subnormal for an `a` next to
# `floatmax`. `scale_inverse` is the power of 2 that scales back.
@inline scale_factors(a::R) where {R <: Union{Float32, Float64}} =
    scale_pow2_pair(R, -scale_exponent(a))
@inline scale_inverse(a::R) where {R <: Union{Float32, Float64}} = scale_pow2(R, scale_exponent(a))

# an entry of a matrix with the largest entry `a`, scaled, and a singular value or eigenvalue,
# scaled back
@inline function scaled(x, a)
    c1, c2 = scale_factors(a)
    return x * c1 * c2
end
@inline unscaled(s, a) = s * scale_inverse(a)

@inline scale_absmax(z::Real) = abs(z)
@inline scale_absmax(z::Complex) = max(abs(real(z)), abs(imag(z)))

# `a` of a matrix, or of each matrix of a 3-D array, on the device
svd_anrm(A::StridedROCArray{T}) where {T} =
    mapreduce(scale_absmax, max, A; dims = (1, 2), init = zero(real(T)))

# Scale a matrix, or each matrix of a 3-D array. Returns `a` on the device, for
# `unscale!`, or `nothing` for an empty array. Nothing here waits for the device.
function svd_scale!(A::StridedROCArray)
    isempty(A) && return nothing
    anrm = svd_anrm(A)
    A .= scaled.(A, anrm)
    return anrm
end

# Scale back the singular values or eigenvalues `S`, a vector or one column for each matrix of
# a batch, of the matrices scaled with `anrm`, and free `anrm`.
unscale!(S, ::Nothing) = S
function unscale!(S::StridedROCArray, anrm::ROCArray)
    S .= unscaled.(S, ndims(S) == 1 ? reshape(anrm, :) : reshape(anrm, 1, :))
    AMDGPU.unsafe_free!(anrm)
    return S
end

# The residual that `gesvdj` returns is that of the Gram matrix of the scaled matrix: it
# takes the inverse factor twice.
svd_unscale_residual!(residual, ::Nothing) = residual
function svd_unscale_residual!(residual::ROCVector, anrm::ROCArray)
    a = reshape(anrm, :)
    residual .= unscaled.(unscaled.(residual, a), a)
    return residual
end

# `gesvdx!` takes an interval of singular values, whose bounds scale with the matrix: `a` on
# the host, which waits for the device, and the bounds for the scaled matrix.
function svd_scale_host!(A::StridedROCMatrix{T}) where {T}
    a = mapreduce(scale_absmax, max, A; init = zero(real(T)))
    all(==(1), scale_factors(a)) || (A .= scaled.(A, a))
    return a
end
scaled_bounds(vl::R, vu::R, a::R) where {R} =
    clamp(scaled(vl, a), -floatmax(R), floatmax(R)), clamp(scaled(vu, a), -floatmax(R), floatmax(R))

# The symmetric eigenvalue routines read one triangle of the matrix, `uplo`; the other one may
# hold anything. `a` is taken over that triangle, and only that triangle is scaled. Of a
# diagonal entry of a Hermitian matrix only the real part counts, as in LAPACK: the scaling
# drops the imaginary part, which rocSOLVER's `heevj` and `hegvd` would read.
@inline eigh_in(upper::Bool, i, j) = upper ? i <= j : i >= j
@inline eigh_entry(z::Real, i, j) = z
@inline eigh_entry(z::Complex, i, j) = i == j ? complex(real(z)) : z
@inline eigh_part(z, i, j, upper) =
    eigh_in(upper, i, j) ? scale_absmax(eigh_entry(z, i, j)) : zero(real(typeof(z)))
@inline eigh_scaled(z, a, i, j, upper) =
    eigh_in(upper, i, j) ? scaled(eigh_entry(z, i, j), a) : z

# what the entries of `A` contribute to `a`, as a lazy broadcast
eigh_parts(A::StridedROCMatrix, uplo::Char) = Broadcast.instantiate(
    Broadcast.broadcasted(eigh_part, A, 1:size(A, 1), (1:size(A, 2))', uplo == 'U'))

# `a` of the triangle `uplo` of `A`, on the device
eigh_anrm(A::StridedROCMatrix{T}, uplo::Char) where {T} =
    mapreduce(identity, max, eigh_parts(A, uplo); dims = (1, 2), init = zero(real(T)))

# Scale the triangle `uplo` of `A`. Returns `a` on the device, for `unscale!`, or `nothing`
# for an empty matrix. Nothing here waits for the device.
function eigh_scale!(A::StridedROCMatrix, uplo::Char)
    isempty(A) && return nothing
    anrm = eigh_anrm(A, uplo)
    A .= eigh_scaled.(A, anrm, 1:size(A, 1), (1:size(A, 2))', uplo == 'U')
    return anrm
end

# `syevx!` takes an interval of eigenvalues and an absolute tolerance, which scale with the
# matrix: `a` on the host, which waits for the device.
function eigh_scale_host!(A::StridedROCMatrix{T}, uplo::Char) where {T}
    a = mapreduce(identity, max, eigh_parts(A, uplo); init = zero(real(T)))
    all(==(1), scale_factors(a)) ||
        (A .= eigh_scaled.(A, a, 1:size(A, 1), (1:size(A, 2))', uplo == 'U'))
    return a
end

# The generalized problem `A x = λ B x`: rocSOLVER's `sygvd` applies `syevd` to
# `C = L⁻¹AL⁻ᴴ`, where `B = LLᴴ`, so it is `C` that has to stay away from the small norms at
# which `syevd` fails. Its largest eigenvalue in magnitude is the maximum of `|xᴴAx| / xᴴBx`:
# for an `A` scaled as above at least `1 / 2b`, with `b` the largest entry of `B` (take a unit
# vector, or the sum of two, for `x`). `B` is therefore scaled by the even power of 2 that
# brings `b` into [1/8, 1/2). The norm of `C` is then at least 1, and the square root of that
# power, by which the Cholesky factor of `B` and the eigenvectors scale, is a power of 2 too.

# the even `p` for which `b * 2^-p` is in [1/8, 1/2); 0 for a `b` that is 0, NaN or Inf
@inline function gvd_exponent(b::R) where {R <: Union{Float32, Float64}}
    (zero(R) < b) & (b < R(Inf)) || return 0
    e = scale_exponent(b)
    return e + 2 + (e & 1)
end
# an entry of `B` with the largest entry `b`, scaled
@inline function gvd_scaled(z, b, i, j, upper)
    c1, c2 = scale_pow2_pair(typeof(b), -gvd_exponent(b))
    return eigh_in(upper, i, j) ? eigh_entry(z, i, j) * c1 * c2 : z
end
# An eigenvalue, scaled back: by the power of `B` over that of `A`. The second factor goes
# first: that product is exact, so that a subnormal eigenvalue is rounded once only.
@inline function gvd_value(w, a, b)
    c1, c2 = scale_pow2_pair(typeof(a), scale_exponent(a) - gvd_exponent(b))
    return w * c2 * c1
end
# an entry of an eigenvector, which `xᴴBx = 1` normalizes, and one of the Cholesky factor that
# is left in `B`, scaled back
@inline gvd_vector(z, b) = z * scale_pow2(typeof(b), -(gvd_exponent(b) >> 1))
@inline gvd_factor(z, b, i, j, upper) =
    eigh_in(upper, i, j) ? z * scale_pow2(typeof(b), gvd_exponent(b) >> 1) : z

# Scale the triangles `uplo` of `A` and `B`. Returns their `a` and `b` on the device, for
# `gvd_unscale!`, or `nothing` for empty matrices. Nothing here waits for the device.
function gvd_scale!(A::StridedROCMatrix, B::StridedROCMatrix, uplo::Char)
    isempty(A) && return nothing
    rows, cols, upper = 1:size(A, 1), (1:size(A, 2))', uplo == 'U'
    anrm, bnrm = eigh_anrm(A, uplo), eigh_anrm(B, uplo)
    A .= eigh_scaled.(A, anrm, rows, cols, upper)
    B .= gvd_scaled.(B, bnrm, rows, cols, upper)
    return anrm, bnrm
end

# Scale back the eigenvalues `D`, the eigenvectors `V` and the Cholesky factor in the triangle
# `uplo` of `B`, and free the factors.
gvd_unscale!(D, V, B, uplo, ::Nothing) = D
function gvd_unscale!(D::StridedROCVector, V::StridedROCMatrix, B::StridedROCMatrix, uplo::Char,
                      (anrm, bnrm)::Tuple{ROCArray, ROCArray})
    D .= gvd_value.(D, reshape(anrm, :), reshape(bnrm, :))
    V .= gvd_vector.(V, bnrm)
    B .= gvd_factor.(B, bnrm, 1:size(B, 1), (1:size(B, 2))', uplo == 'U')
    AMDGPU.unsafe_free!(anrm)
    AMDGPU.unsafe_free!(bnrm)
    return D
end

for (fname, elty, relty) in ((:rocsolver_sgesvd, :Float32, :Float32),
                             (:rocsolver_dgesvd, :Float64, :Float64),
                             (:rocsolver_cgesvd, :ComplexF32, :Float32),
                             (:rocsolver_zgesvd, :ComplexF64, :Float64))
    @eval begin
        function gesvd!(jobu::Char,
                        jobvt::Char,
                        A::StridedROCMatrix{$elty};
                        check::Bool = check_info_scope[])
            m, n = size(A)
            k = min(m, n)

            U = if jobu === 'A'
                ROCMatrix{$elty}(undef, m, m)
            elseif jobu === 'S'
                ROCMatrix{$elty}(undef, m, k)
            elseif jobu === 'N' || jobu === 'O'
                C_NULL
            else
                error("jobu must be one of 'A', 'S', 'O', or 'N'")
            end

            S = ROCVector{$relty}(undef, k)

            Vt = if jobvt === 'A'
                ROCMatrix{$elty}(undef, n, n)
            elseif jobvt === 'S'
                ROCMatrix{$elty}(undef, k, n)
            elseif jobvt === 'N' || jobvt === 'O'
                C_NULL
            else
                error("jobvt must be one of 'A', 'S', 'O', or 'N'")
            end

            _gesvd!(jobu, jobvt, A, S, U, Vt, check)
            return U, S, Vt
        end

        function gesvd!(A::StridedROCMatrix{$elty},
                        S::StridedROCVector{$relty} = similar(A, $relty, min(size(A)...)),
                        U::StridedROCMatrix{$elty} = similar(A, $elty, size(A, 1), min(size(A)...)),
                        Vt::StridedROCMatrix{$elty} = similar(A, $elty, min(size(A)...), size(A, 2));
                        check::Bool = check_info_scope[])
            chkstride1(A, S, U, Vt)
            check_svd_values(A, S)
            U === A && Vt === A && throw(ArgumentError("A cannot hold both U and Vt"))
            jobu = svd_job(A, U, :U; overwrite = true)
            jobvt = svd_job(A, Vt, :Vt; overwrite = true)
            _gesvd!(jobu, jobvt, A, S,
                    jobu in ('N', 'O') ? C_NULL : U,
                    jobvt in ('N', 'O') ? C_NULL : Vt, check)
            return U, S, Vt
        end

        # `U` and `Vt` are `C_NULL` when they are not referenced
        function _gesvd!(jobu::Char, jobvt::Char, A::StridedROCMatrix{$elty},
                         S::StridedROCVector{$relty}, U, Vt, check::Bool)
            m, n = size(A)
            k = min(m, n)
            # rocSOLVER returns at once for an empty matrix, without setting `info`
            k == 0 && return S
            lda = max(1, stride(A, 2))
            ldu = U == C_NULL ? 1 : max(1, stride(U, 2))
            ldvt = Vt == C_NULL ? 1 : max(1, stride(Vt, 2))

            E = ROCVector{$relty}(undef, k-1)
            devinfo = ROCArray{Cint}(undef, 1)
            anrm = svd_scale!(A)
            $fname(rocBLAS.handle(), jobu, jobvt, m, n, A, lda, S, U, ldu, Vt, ldvt, E, 'I', devinfo)
            unscale!(S, anrm)
            AMDGPU.unsafe_free!(E)

            # `info = i > 0`: the bidiagonal QR iteration did not converge.
            check_info(devinfo, chklapackerror; check)
            return S
        end
    end
end

"""
    gesvd!(jobu, jobvt, A; check = check_info_scope[]) -> (U, S, Vt)
    gesvd!(A, S, U, Vt; check = check_info_scope[]) -> (U, S, Vt)

Singular value decomposition of `A` by bidiagonalization and QR iteration
(`rocsolver_Xgesvd`), destroying `A`. `jobu` and `jobvt` are LAPACK's: all (`'A'`), the
first `min(m, n)` (`'S'`), overwriting `A` (`'O'`) or no (`'N'`) singular vectors; a factor
that is not returned separately is `C_NULL`.

The second form writes to the arrays that are passed, and chooses the job from their
shapes: `U` is `m×min(m, n)` (`'S'`), `m×m` (`'A'`) or empty (`'N'`), and `Vt` is
`min(m, n)×n`, `n×n` or empty. Passing `A` itself as `U` or `Vt` overwrites `A` with it
(`'O'`). `S` has length `min(m, n)`. Without `S`, `U` and `Vt`, they are allocated with the
smaller sizes.

Throws a `LAPACKException` when the iteration did not converge; `check = false` skips
reading the status (no synchronization, failures unreported), see [`check_info`](@ref).
`check` defaults to `true`, or to the value set by [`check_info!`](@ref).
"""
gesvd!

# The job of a Hermitian eigendecomposition from the shapes of the outputs: the eigenvectors
# are computed when `V` is not empty, which then is `n×n`, or has at least `nvec` columns
# when only `nvec` eigenvectors are computed.
function eigh_job(A, W, V; nvec::Integer = size(A, 2))
    chkstride1(A, W, V)
    n = checksquare(A)
    length(W) == n || throw(DimensionMismatch("length mismatch between A and W"))
    isempty(V) && return rocblas_evect_none
    size(V, 1) == n && nvec ≤ size(V, 2) ≤ n ||
        throw(DimensionMismatch("size mismatch between A and V"))
    return rocblas_evect_original
end

for (jname, fname, elty, relty) in (
    (:syevd!, :rocsolver_dsyevd, :Float64   , :Float64),
    (:syevd!, :rocsolver_ssyevd, :Float32   , :Float32),
    (:heevd!, :rocsolver_zheevd, :ComplexF64, :Float64),
    (:heevd!, :rocsolver_cheevd, :ComplexF32, :Float32),
)
    @eval begin
        function $jname(uplo::Char, A::StridedROCMatrix{$elty}; check::Bool = check_info_scope[])
            D = ROCVector{$relty}(undef, size(A, 2))
            _syevd!(rocblas_evect_original, uplo, A, D, check)
            D, A
        end

        function $jname(A::StridedROCMatrix{$elty},
                        W::StridedROCVector{$relty} = similar(A, $relty, checksquare(A)),
                        V::StridedROCMatrix{$elty} = similar(A, $elty, size(A));
                        uplo::Char = 'U', check::Bool = check_info_scope[])
            jobz = eigh_job(A, W, V)
            _syevd!(jobz, uplo, A, W, check)
            isempty(V) || V === A || copyto!(V, A)
            W, V
        end

        function _syevd!(jobz::rocblas_evect, uplo::Char, A::StridedROCMatrix{$elty},
                         D::StridedROCVector{$relty}, check::Bool)
            chkuplo(uplo)

            n = size(A, 2)
            lda = max(1, stride(A, 2))

            E = ROCVector{$relty}(undef, n)

            dev_info = ROCVector{Cint}(undef, 1)

            anrm = eigh_scale!(A, uplo)
            $fname(
                rocBLAS.handle(),
                jobz,
                uplo,
                n, A, lda,
                D, E,
                dev_info
            )
            unscale!(D, anrm)

            AMDGPU.unsafe_free!(E)

            # `info > 0`: the tridiagonal eigensolver did not converge.
            check_info(dev_info, chklapackerror; check)

            D
        end
    end
end

"""
    syevd!(uplo, A; check = check_info_scope[]) -> (W, A)
    syevd!(A, W, V; uplo = 'U', check = check_info_scope[]) -> (W, V)

Eigenvalues `W`, in ascending order, and eigenvectors of the real symmetric matrix `A`,
read from the triangle `uplo`, by rocSOLVER's divide-and-conquer method
(`rocsolver_Xsyevd`). The first form overwrites `A` with the eigenvectors. The second
writes the eigenvalues to `W`, and the eigenvectors to the `n×n` matrix `V`, unless it is
empty; `V` can be `A` itself. `A` is overwritten in either case: with the eigenvectors, or,
when `V` is empty, with intermediate results. Without `W` and `V`, they are allocated. [`heevd!`](@ref) is
the same for complex Hermitian matrices.

Throws a `LAPACKException` when the eigensolver did not converge; `check = false` skips
reading the status (no synchronization, failures unreported), see [`check_info`](@ref).
`check` defaults to `true`, or to the value set by [`check_info!`](@ref).
"""
syevd!

"""
    heevd!(uplo, A; check = check_info_scope[]) -> (W, A)
    heevd!(A, W, V; uplo = 'U', check = check_info_scope[]) -> (W, V)

[`syevd!`](@ref) for complex Hermitian matrices (`rocsolver_Xheevd`).
"""
heevd!

for (jname, fname, elty, relty) in (
    (:sygvd!, :rocsolver_dsygvd, :Float64   , :Float64),
    (:sygvd!, :rocsolver_ssygvd, :Float32   , :Float32),
    (:hegvd!, :rocsolver_zhegvd, :ComplexF64, :Float64),
    (:hegvd!, :rocsolver_chegvd, :ComplexF32, :Float32),
)
    @eval begin
        function $jname(uplo::Char, A::StridedROCMatrix{$elty}, B::StridedROCMatrix{$elty}; check::Bool = check_info_scope[])
            chkuplo(uplo)

            n = checksquare(A)
            checksquare(B) == n || throw(DimensionMismatch("A and B must have the same size"))
            lda = max(1, stride(A, 2))
            ldb = max(1, stride(B, 2))

            D = ROCVector{$relty}(undef, n)
            E = ROCVector{$relty}(undef, n)

            dev_info = ROCVector{Cint}(undef, 1)

            nrms = gvd_scale!(A, B, uplo)
            $fname(
                rocBLAS.handle(),
                rocblas_eform_ax,
                rocblas_evect_original,
                uplo,
                n, A, lda,
                B, ldb,
                D, E,
                dev_info
            )
            gvd_unscale!(D, A, B, uplo, nrms)

            AMDGPU.unsafe_free!(E)

            check_info(dev_info, chkargsposdef; check)

            D, A
        end
    end
end

for (fname, matrix_elty, vector_elty) in (
    (:rocsolver_zgesvdj, :ComplexF64, :Float64),
    (:rocsolver_cgesvdj, :ComplexF32, :Float32),
    (:rocsolver_dgesvdj, :Float64, :Float64),
    (:rocsolver_sgesvdj, :Float32, :Float32),
)
    @eval begin
        function gesvdj!(
            A::StridedROCMatrix{$matrix_elty};
            jobu::Char='S', jobvt::Char='S',
            abstol::Real=eps($vector_elty), max_sweeps::Integer=100,
            check::Bool=check_info_scope[],
        )
            m, n = size(A)
            k = min(m, n)

            # `U` holds the left singular vectors (m×m for 'A', m×k for 'S').
            U = if jobu === 'A'
                ROCMatrix{$matrix_elty}(undef, m, m)
            elseif jobu === 'S'
                ROCMatrix{$matrix_elty}(undef, m, k)
            elseif jobu === 'N'
                C_NULL
            else
                error("jobu must be one of 'A', 'S', or 'N'")
            end

            S = ROCVector{$vector_elty}(undef, k)

            # `Vt` holds the (conjugate-)transposed right singular vectors, laid
            # out exactly as `gesvd!` returns them (n×n for 'A', k×n for 'S'),
            # so both routines share the `(U, S, Vt)` convention.
            Vt = if jobvt === 'A'
                ROCMatrix{$matrix_elty}(undef, n, n)
            elseif jobvt === 'S'
                ROCMatrix{$matrix_elty}(undef, k, n)
            elseif jobvt === 'N'
                C_NULL
            else
                error("jobvt must be one of 'A', 'S', or 'N'")
            end

            dev_residual, dev_n_sweeps, dev_info =
                _gesvdj!(jobu, jobvt, A, S, U, Vt, abstol, max_sweeps)

            # Without `check`, the diagnostics stay on the device: reading them would synchronize.
            check || return U, S, Vt, dev_residual, dev_n_sweeps, dev_info

            residual = AMDGPU.@allowscalar dev_residual[1]
            AMDGPU.unsafe_free!(dev_residual)

            n_sweeps = AMDGPU.@allowscalar dev_n_sweeps[1]
            AMDGPU.unsafe_free!(dev_n_sweeps)

            info = AMDGPU.@allowscalar dev_info[1]
            AMDGPU.unsafe_free!(dev_info)
            # `info = 1`: not converged within `max_sweeps`; the result is not accurate to `abstol`.
            chklapackerror(BlasInt(info))

            return U, S, Vt, residual, n_sweeps, info
        end

        function gesvdj!(
            A::StridedROCMatrix{$matrix_elty},
            S::StridedROCVector{$vector_elty},
            U::StridedROCMatrix{$matrix_elty},
            Vt::StridedROCMatrix{$matrix_elty};
            abstol::Real=eps($vector_elty), max_sweeps::Integer=100,
            check::Bool=check_info_scope[],
        )
            chkstride1(A, S, U, Vt)
            check_svd_values(A, S)
            jobu = svd_job(A, U, :U; overwrite = false)
            jobvt = svd_job(A, Vt, :Vt; overwrite = false)
            dev_residual, dev_n_sweeps, dev_info =
                _gesvdj!(jobu, jobvt, A, S, jobu == 'N' ? C_NULL : U,
                         jobvt == 'N' ? C_NULL : Vt, abstol, max_sweeps)
            AMDGPU.unsafe_free!(dev_residual)
            AMDGPU.unsafe_free!(dev_n_sweeps)
            # `info = 1`: not converged within `max_sweeps`; the result is not accurate to `abstol`.
            check_info(dev_info, chklapackerror; check)
            return U, S, Vt
        end

        # `U` and `Vt` are `C_NULL` when they are not referenced. Returns the device arrays
        # that hold the residual, the number of sweeps and the status.
        function _gesvdj!(jobu::Char, jobvt::Char, A::StridedROCMatrix{$matrix_elty},
                          S::StridedROCVector{$vector_elty}, U, Vt,
                          abstol::Real, max_sweeps::Integer)
            m, n = size(A)
            lda = max(1, stride(A, 2))
            ldu = U == C_NULL ? 1 : max(1, stride(U, 2))
            ldvt = Vt == C_NULL ? 1 : max(1, stride(Vt, 2))

            dev_residual = ROCVector{$vector_elty}(undef, 1)
            dev_n_sweeps = ROCVector{Cint}(undef, 1)
            dev_info = ROCVector{Cint}(undef, 1)

            anrm = svd_scale!(A)
            $fname(
                rocBLAS.handle(),
                jobu, jobvt,
                m, n, A, lda,
                $vector_elty(abstol),
                dev_residual,
                Cint(max_sweeps),
                dev_n_sweeps,
                S,
                U, ldu,
                Vt, ldvt,
                dev_info
            )
            svd_unscale_residual!(dev_residual, anrm)
            unscale!(S, anrm)
            return dev_residual, dev_n_sweeps, dev_info
        end
    end
end

"""
    gesvdj!(A; jobu = 'S', jobvt = 'S', abstol = eps(real(eltype(A))), max_sweeps = 100,
            check = check_info_scope[]) -> (U, S, Vt, residual, n_sweeps, info)
    gesvdj!(A, S, U, Vt; abstol = eps(real(eltype(A))), max_sweeps = 100,
            check = check_info_scope[]) -> (U, S, Vt)

Singular value decomposition of `A` by rocSOLVER's Jacobi method (`rocsolver_Xgesvdj`),
destroying `A`. `jobu` and `jobvt` select all (`'A'`), the first `min(m, n)` (`'S'`) or no
(`'N'`, returned as `C_NULL`) singular vectors; `Vt` holds the adjoint of the right
singular vectors, as for `gesvd!`. The iteration stops when the off-diagonal part of the
implicit `A'A` is below `abstol` relative to its norm (`abstol ≤ 0`: machine precision) or
after `max_sweeps` sweeps; `residual` and `n_sweeps` report where it stopped.

The second form writes to the arrays that are passed, and chooses the job from their
shapes: `U` is `m×min(m, n)` (`'S'`), `m×m` (`'A'`) or empty (`'N'`), and `Vt` is
`min(m, n)×n`, `n×n` or empty. `S` has length `min(m, n)`. It does not return the
diagnostics.

Throws a `LAPACKException` when `max_sweeps` was exhausted (`info = 1`); `check = false`
skips reading the status (no synchronization, failures unreported) and, in the first form,
returns `residual`, `n_sweeps` and `info` as one-element device arrays, see
[`check_info`](@ref). `check` defaults to `true`, or to the value set by
[`check_info!`](@ref).
"""
gesvdj!

for (fname, elty, relty) in ((:rocsolver_sgesdd, :Float32, :Float32),
                             (:rocsolver_dgesdd, :Float64, :Float64),
                             (:rocsolver_cgesdd, :ComplexF32, :Float32),
                             (:rocsolver_zgesdd, :ComplexF64, :Float64))
    @eval begin
        function gesdd!(jobu::Char, jobvt::Char, A::StridedROCMatrix{$elty};
                        check::Bool = check_info_scope[])
            m, n = size(A)
            k = min(m, n)
            U = if jobu === 'A'
                ROCMatrix{$elty}(undef, m, m)
            elseif jobu === 'S'
                ROCMatrix{$elty}(undef, m, k)
            elseif jobu === 'N'
                C_NULL
            else
                throw(ArgumentError("jobu must be one of 'A', 'S' or 'N'"))
            end
            S = ROCVector{$relty}(undef, k)
            Vt = if jobvt === 'A'
                ROCMatrix{$elty}(undef, n, n)
            elseif jobvt === 'S'
                ROCMatrix{$elty}(undef, k, n)
            elseif jobvt === 'N'
                C_NULL
            else
                throw(ArgumentError("jobvt must be one of 'A', 'S' or 'N'"))
            end
            _gesdd!(jobu, jobvt, A, S, U, Vt, check)
            return U, S, Vt
        end

        function gesdd!(A::StridedROCMatrix{$elty},
                        S::StridedROCVector{$relty} = similar(A, $relty, min(size(A)...)),
                        U::StridedROCMatrix{$elty} = similar(A, $elty, size(A, 1), min(size(A)...)),
                        Vt::StridedROCMatrix{$elty} = similar(A, $elty, min(size(A)...), size(A, 2));
                        check::Bool = check_info_scope[])
            chkstride1(A, S, U, Vt)
            check_svd_values(A, S)
            jobu = svd_job(A, U, :U; overwrite = false)
            jobvt = svd_job(A, Vt, :Vt; overwrite = false)
            _gesdd!(jobu, jobvt, A, S, jobu == 'N' ? C_NULL : U, jobvt == 'N' ? C_NULL : Vt, check)
            return U, S, Vt
        end

        # `U` and `Vt` are `C_NULL` when they are not referenced
        function _gesdd!(jobu::Char, jobvt::Char, A::StridedROCMatrix{$elty},
                         S::StridedROCVector{$relty}, U, Vt, check::Bool)
            m, n = size(A)
            # rocSOLVER returns at once for an empty matrix, without setting `info`
            min(m, n) == 0 && return S
            lda = max(1, stride(A, 2))
            ldu = U == C_NULL ? 1 : max(1, stride(U, 2))
            ldvt = Vt == C_NULL ? 1 : max(1, stride(Vt, 2))
            devinfo = ROCVector{Cint}(undef, 1)
            anrm = svd_scale!(A)
            $fname(rocBLAS.handle(), jobu, jobvt, m, n, A, lda, S, U, ldu, Vt, ldvt, devinfo)
            unscale!(S, anrm)
            # `info = 1`: the algorithm did not converge.
            check_info(devinfo, chklapackerror; check)
            return S
        end
    end
end

"""
    gesdd!(jobu, jobvt, A; check = check_info_scope[]) -> (U, S, Vt)
    gesdd!(A, S, U, Vt; check = check_info_scope[]) -> (U, S, Vt)

Singular value decomposition of `A` by `rocsolver_Xgesdd` (ROCm 6.4.2 or newer), destroying
`A`. `jobu` and `jobvt` select all (`'A'`), the first `min(m, n)` (`'S'`) or no (`'N'`,
returned as `C_NULL`) singular vectors; `Vt` holds the adjoint of the right singular vectors,
as for [`gesvd!`](@ref). Unlike `gesvd!`, it cannot overwrite `A` with them.

Unlike LAPACK's `gesdd`, rocSOLVER applies the divide-and-conquer method to `A'A` (`AA'` if
`m < n`). Singular values near or below `sqrt(eps(real(eltype(A))))` times the largest one are
inaccurate and can be out of order, without an error. Use `gesvd!` when they matter.

The second form writes to the arrays that are passed, and chooses the job from their
shapes: `U` is `m×min(m, n)` (`'S'`), `m×m` (`'A'`) or empty (`'N'`), and `Vt` is
`min(m, n)×n`, `n×n` or empty. `S` has length `min(m, n)`. Without `S`, `U` and `Vt`, they
are allocated with the smaller sizes.

Throws a `LAPACKException` when the algorithm did not converge; `check = false` skips
reading the status (no synchronization, failures unreported), see [`check_info`](@ref).
`check` defaults to `true`, or to the value set by [`check_info!`](@ref).
"""
gesdd!

# The range of the eigenvalues that `syevx!` computes, and its bounds `vl`, `vu`, `il`, `iu`:
# those with an index in `irange`, those in the interval `(vl, vu]`, or all of them.
function evx_range(n::Integer, irange, vl, vu)
    if irange !== nothing
        vl === vu === nothing || throw(ArgumentError("pass either irange, or vl and vu"))
        il, iu = first(irange), last(irange)
        # LAPACK's empty range for an empty matrix is 1:0
        (n == 0 && isempty(irange)) || 1 ≤ il ≤ iu ≤ n ||
            throw(ArgumentError("irange = $irange must satisfy 1 ≤ first(irange) ≤ last(irange) ≤ n = $n"))
        return rocblas_erange_index, 0, 0, il, iu
    elseif vl !== nothing || vu !== nothing
        vl !== nothing && vu !== nothing || throw(ArgumentError("pass both vl and vu"))
        isfinite(vl) && isfinite(vu) && vl < vu ||
            throw(ArgumentError("vl = $vl and vu = $vu must be finite, with vl < vu"))
        return rocblas_erange_value, vl, vu, 0, 0
    else
        return rocblas_erange_all, 0, 0, 0, 0
    end
end

for (ev, evj, evx, fev, fevj, fevx, elty, relty) in (
    (:syev!, :syevj!, :syevx!, :rocsolver_ssyev, :rocsolver_ssyevj, :rocsolver_ssyevx, :Float32, :Float32),
    (:syev!, :syevj!, :syevx!, :rocsolver_dsyev, :rocsolver_dsyevj, :rocsolver_dsyevx, :Float64, :Float64),
    (:heev!, :heevj!, :heevx!, :rocsolver_cheev, :rocsolver_cheevj, :rocsolver_cheevx, :ComplexF32, :Float32),
    (:heev!, :heevj!, :heevx!, :rocsolver_zheev, :rocsolver_zheevj, :rocsolver_zheevx, :ComplexF64, :Float64),
)
    @eval begin
        ## QR iteration

        function $ev(uplo::Char, A::StridedROCMatrix{$elty}; check::Bool = check_info_scope[])
            D = ROCVector{$relty}(undef, checksquare(A))
            _syev!(rocblas_evect_original, uplo, A, D, check)
            D, A
        end

        function $ev(A::StridedROCMatrix{$elty},
                     W::StridedROCVector{$relty} = similar(A, $relty, checksquare(A)),
                     V::StridedROCMatrix{$elty} = similar(A, $elty, size(A));
                     uplo::Char = 'U', check::Bool = check_info_scope[])
            jobz = eigh_job(A, W, V)
            _syev!(jobz, uplo, A, W, check)
            isempty(V) || V === A || copyto!(V, A)
            W, V
        end

        function _syev!(jobz::rocblas_evect, uplo::Char, A::StridedROCMatrix{$elty},
                        D::StridedROCVector{$relty}, check::Bool)
            chkuplo(uplo)
            n = size(A, 2)
            # rocSOLVER returns at once for an empty matrix, without setting `info`
            n == 0 && return D
            lda = max(1, stride(A, 2))
            E = ROCVector{$relty}(undef, n)
            dev_info = ROCVector{Cint}(undef, 1)
            anrm = eigh_scale!(A, uplo)
            $fev(rocBLAS.handle(), jobz, uplo, n, A, lda, D, E, dev_info)
            unscale!(D, anrm)
            AMDGPU.unsafe_free!(E)
            # `info = i > 0`: the QR iteration did not converge.
            check_info(dev_info, chklapackerror; check)
            D
        end

        ## Jacobi

        function $evj(uplo::Char, A::StridedROCMatrix{$elty};
                      abstol::Real = 0, max_sweeps::Integer = 100, sort::Bool = true,
                      check::Bool = check_info_scope[])
            D = ROCVector{$relty}(undef, checksquare(A))
            dev_residual, dev_n_sweeps, dev_info =
                _syevj!(rocblas_evect_original, uplo, A, D, abstol, max_sweeps, sort)

            # Without `check`, the diagnostics stay on the device: reading them would synchronize.
            check || return D, A, dev_residual, dev_n_sweeps, dev_info

            residual = AMDGPU.@allowscalar dev_residual[1]
            AMDGPU.unsafe_free!(dev_residual)
            n_sweeps = AMDGPU.@allowscalar dev_n_sweeps[1]
            AMDGPU.unsafe_free!(dev_n_sweeps)
            info = AMDGPU.@allowscalar dev_info[1]
            AMDGPU.unsafe_free!(dev_info)
            # `info = 1`: not converged within `max_sweeps`.
            chklapackerror(BlasInt(info))
            return D, A, residual, n_sweeps, info
        end

        function $evj(A::StridedROCMatrix{$elty},
                      W::StridedROCVector{$relty} = similar(A, $relty, checksquare(A)),
                      V::StridedROCMatrix{$elty} = similar(A, $elty, size(A));
                      uplo::Char = 'U', abstol::Real = 0, max_sweeps::Integer = 100,
                      sort::Bool = true, check::Bool = check_info_scope[])
            jobz = eigh_job(A, W, V)
            dev_residual, dev_n_sweeps, dev_info =
                _syevj!(jobz, uplo, A, W, abstol, max_sweeps, sort)
            AMDGPU.unsafe_free!(dev_residual)
            AMDGPU.unsafe_free!(dev_n_sweeps)
            # `info = 1`: not converged within `max_sweeps`.
            check_info(dev_info, chklapackerror; check)
            isempty(V) || V === A || copyto!(V, A)
            W, V
        end

        # Returns the device arrays that hold the residual, the number of sweeps and the status.
        function _syevj!(jobz::rocblas_evect, uplo::Char, A::StridedROCMatrix{$elty},
                         W::StridedROCVector{$relty}, abstol::Real, max_sweeps::Integer,
                         sort::Bool)
            chkuplo(uplo)
            n = size(A, 2)
            dev_residual = ROCVector{$relty}(undef, 1)
            dev_n_sweeps = ROCVector{Cint}(undef, 1)
            dev_info = ROCVector{Cint}(undef, 1)
            # rocSOLVER returns at once for an empty matrix, without setting its outputs
            if n == 0
                fill!(dev_residual, zero($relty))
                fill!(dev_n_sweeps, zero(Cint))
                fill!(dev_info, zero(Cint))
                return dev_residual, dev_n_sweeps, dev_info
            end
            lda = max(1, stride(A, 2))
            esort = sort ? rocblas_esort_ascending : rocblas_esort_none
            anrm = eigh_scale!(A, uplo)
            $fevj(rocBLAS.handle(), esort, jobz, uplo, n, A, lda, $relty(abstol),
                  dev_residual, Cint(max_sweeps), dev_n_sweeps, W, dev_info)
            # the residual is that of the scaled matrix
            dev_residual .= unscaled.(dev_residual, reshape(anrm, :))
            unscale!(W, anrm)
            return dev_residual, dev_n_sweeps, dev_info
        end

        ## bisection, for some of the eigenvalues

        function $evx(jobz::Char, range::Char, uplo::Char, A::StridedROCMatrix{$elty};
                      vl::Real = 0, vu::Real = 0, il::Integer = 1, iu::Integer = size(A, 1),
                      abstol::Real = -1, check::Bool = check_info_scope[])
            n = checksquare(A)
            jobz in ('N', 'V') || throw(ArgumentError("jobz must be 'N' or 'V'"))
            W = ROCVector{$relty}(undef, n)
            nvec = range == 'I' ? min(n, length(il:iu)) : n
            Z = ROCMatrix{$elty}(undef, jobz == 'V' ? (n, nvec) : (0, 0))
            kw = if range == 'A'
                (;)
            elseif range == 'V'
                (; vl, vu)
            elseif range == 'I'
                (; irange = il:iu)
            else
                throw(ArgumentError("range must be one of 'A', 'V' or 'I'"))
            end
            W, Z, m = $evx(A, W, Z; uplo, abstol, check, kw...)
            return W, jobz == 'V' ? Z : C_NULL, m
        end

        function $evx(A::StridedROCMatrix{$elty},
                      W::StridedROCVector{$relty} = similar(A, $relty, checksquare(A)),
                      Z::StridedROCMatrix{$elty} = similar(A, $elty, size(A));
                      uplo::Char = 'U', irange::Union{Nothing, AbstractUnitRange{<:Integer}} = nothing,
                      vl = nothing, vu = nothing,
                      abstol::Real = -1, check::Bool = check_info_scope[])
            chkuplo(uplo)
            n = checksquare(A)
            erange, vl′, vu′, il, iu = evx_range(n, irange, vl, vu)
            # `vl < vu` must also hold for the values that rocSOLVER gets
            erange == rocblas_erange_value && !($relty(vl′) < $relty(vu′)) &&
                throw(ArgumentError("vl = $vl and vu = $vu are not distinct $($relty) values"))
            # rocSOLVER can use all `n` columns of `Z`, except for an index range
            jobz = eigh_job(A, W, Z; nvec = irange === nothing ? n : length(irange))
            Z === A && throw(ArgumentError("Z cannot be A itself"))
            n == 0 && return W, Z, 0
            lda = max(1, stride(A, 2))
            Z′ = jobz == rocblas_evect_none ? C_NULL : Z
            ldz = Z′ == C_NULL ? n : max(1, stride(Z, 2))
            # the bounds of an interval of eigenvalues and a positive `abstol`, which is
            # absolute, are scaled with the matrix
            a = eigh_scale_host!(A, uplo)
            vl″, vu″ = scaled_bounds($relty(vl′), $relty(vu′), a)
            # the scaling can make the interval empty: no eigenvalue lies in it then
            erange == rocblas_erange_value && !(vl″ < vu″) && return W, Z, 0
            abstol′ = abstol > 0 ? min(scaled($relty(abstol), a), floatmax($relty)) : $relty(abstol)
            dev_nev = ROCVector{Cint}(undef, 1)
            ifail = ROCVector{Cint}(undef, n)
            dev_info = ROCVector{Cint}(undef, 1)
            $fevx(rocBLAS.handle(), jobz, erange, uplo, n, A, lda, vl″, vu″,
                  il, iu, abstol′, dev_nev, W, Z′, ldz, ifail, dev_info)
            AMDGPU.unsafe_free!(ifail)
            # `info = i > 0`: `i` eigenvectors did not converge.
            check_info(dev_info, chklapackerror; check)
            m = Int(AMDGPU.@allowscalar dev_nev[1])
            AMDGPU.unsafe_free!(dev_nev)
            # scale back the eigenvalues that were found: the other entries of `W` stay as
            # they are
            m == 0 || (view(W, 1:m) .= unscaled.(view(W, 1:m), a))
            W, Z, m
        end
    end
end

"""
    syev!(uplo, A; check = check_info_scope[]) -> (W, A)
    syev!(A, W, V; uplo = 'U', check = check_info_scope[]) -> (W, V)

Like [`syevd!`](@ref), but with the QR iteration (`rocsolver_Xsyev`). [`heev!`](@ref) is
the same for complex Hermitian matrices.
"""
syev!

"""
    heev!(uplo, A; check = check_info_scope[]) -> (W, A)
    heev!(A, W, V; uplo = 'U', check = check_info_scope[]) -> (W, V)

[`syev!`](@ref) for complex Hermitian matrices (`rocsolver_Xheev`).
"""
heev!

"""
    syevj!(uplo, A; abstol = 0, max_sweeps = 100, sort = true,
           check = check_info_scope[]) -> (W, A, residual, n_sweeps, info)
    syevj!(A, W, V; uplo = 'U', abstol = 0, max_sweeps = 100, sort = true,
           check = check_info_scope[]) -> (W, V)

Like [`syevd!`](@ref), but with rocSOLVER's Jacobi method (`rocsolver_Xsyevj`). The
iteration stops when the Frobenius norm of the off-diagonal part is below `abstol` times the
norm of `A` (`abstol ≤ 0`: machine precision) or after `max_sweeps` sweeps; `residual` (the
norm of the off-diagonal part, not divided by that of `A`) and `n_sweeps` report where it
stopped. With `sort = false`, the eigenvalues are not sorted.

Throws a `LAPACKException` when `max_sweeps` was exhausted (`info = 1`); `check = false`
skips reading the status (no synchronization, failures unreported) and, in the first form,
returns `residual`, `n_sweeps` and `info` as one-element device arrays, see
[`check_info`](@ref). [`heevj!`](@ref) is the same for complex Hermitian matrices.
"""
syevj!

"""
    heevj!(uplo, A; abstol = 0, max_sweeps = 100, sort = true, check = check_info_scope[])
    heevj!(A, W, V; uplo = 'U', abstol = 0, max_sweeps = 100, sort = true, check = check_info_scope[])

[`syevj!`](@ref) for complex Hermitian matrices (`rocsolver_Xheevj`).
"""
heevj!

"""
    syevx!(jobz, range, uplo, A; vl, vu, il = 1, iu = n, abstol = -1,
           check = check_info_scope[]) -> (W, Z, m)
    syevx!(A, W, Z; uplo = 'U', irange = nothing, vl = nothing, vu = nothing, abstol = -1,
           check = check_info_scope[]) -> (W, Z, m)

Some of the eigenvalues, and with `jobz = 'V'` the eigenvectors, of the real symmetric
matrix `A`, read from the triangle `uplo`, by bisection and inverse iteration
(`rocsolver_Xsyevx`): all of them (`range = 'A'`), those in the interval `(vl, vu]`
(`range = 'V'`), or the `il`-th through `iu`-th (`range = 'I'`). The first `m` entries of
`W`, and columns of `Z`, hold the result, in ascending order. `A` is destroyed; `Z` is
`C_NULL` without eigenvectors, and has `iu - il + 1` columns for `range = 'I'`. `vl` and `vu`
must be finite, and distinct in the real element type of `A`. `abstol` is the absolute
tolerance of the eigenvalues: negative for machine precision times the 1-norm of the
tridiagonal form of `A`, and `0` for twice the underflow threshold.

The second form writes to `W`, and to the `n×n` matrix `Z` unless it is empty; it selects
the eigenvalues with an index in `irange`, or those in `(vl, vu]`, or all of them. With
`irange`, `Z` needs only `length(irange)` columns. Reading `m` always synchronizes.

Throws a `LAPACKException` when eigenvectors did not converge; `check = false` skips
reading the status, see [`check_info`](@ref). [`heevx!`](@ref) is the same for complex
Hermitian matrices.
"""
syevx!

"""
    heevx!(jobz, range, uplo, A; vl, vu, il = 1, iu = n, abstol = -1, check = check_info_scope[])
    heevx!(A, W, Z; uplo = 'U', irange = nothing, vl = nothing, vu = nothing, abstol = -1,
           check = check_info_scope[])

[`syevx!`](@ref) for complex Hermitian matrices (`rocsolver_Xheevx`).
"""
heevx!

## batched SVD

# `m`, `n`, the batch size and the leading dimension of a batch of matrices: a vector of
# matrices of the same size and leading dimension, or the slices of a 3-D array.
function batch_size(A::Vector{<:StridedROCMatrix})
    isempty(A) && throw(ArgumentError("the batch is empty"))
    m, n = size(first(A))
    lda = stride(first(A), 2)
    for Ai in A
        chkstride1(Ai)
        size(Ai) == (m, n) ||
            throw(DimensionMismatch("the matrices of the batch must have the same size"))
        stride(Ai, 2) == lda ||
            throw(ArgumentError("the matrices of the batch must have the same leading dimension"))
    end
    return m, n, length(A), max(1, lda)
end
function batch_size(A::StridedROCArray{<:Any, 3})
    chkstride1(A)
    return size(A, 1), size(A, 2), size(A, 3), max(1, stride(A, 2))
end

# the arguments that describe the batch to rocSOLVER: device pointers to the matrices and the
# leading dimension, or the array, its leading dimension and the stride between the matrices
batch_args(A::Vector{<:StridedROCMatrix}, lda) = (device_batch(A), lda)
batch_args(A::StridedROCArray{<:Any, 3}, lda) = (A, lda, stride(A, 3))
free_batch_args(A::Vector{<:StridedROCMatrix}, args) = AMDGPU.unsafe_free!(args[1])
free_batch_args(A::StridedROCArray{<:Any, 3}, args) = nothing

# The scaling of a batch, as `svd_scale!` does it for a matrix: `a` of each matrix, on the
# device, and each matrix scaled for its entry of `anrm`.
svd_batch_anrm(A::StridedROCArray{<:Any, 3}, args, m, n) = svd_anrm(A)
function svd_batch_scale!(A::StridedROCArray{<:Any, 3}, args, m, n, anrm)
    A .= scaled.(A, anrm)
    return anrm
end

# The matrices of a vector are reached through their device pointers `ptrs`, in broadcasts
# over the pointers and the lines of a matrix: one thread reads, or scales, one row. The
# threads of neighbouring rows then walk neighbouring memory, which takes about an eighth of
# the time of walking the columns (MI300A, MI250X): a thread only takes a column when the
# rows are more than 8 times as long. `svd_lines` gives the index of the first entry of each
# line of an `m×n` matrix with the leading dimension `lda`, the step between the entries of a
# line and their number.
svd_lines(m, n, lda) = n > 8m ? (1:lda:(1 + lda * (n - 1)), 1, m) : (1:1:m, lda, n)
@inline function svd_anrm(p::Ptr{T}, i, step, len) where {T}
    a = zero(real(T))
    for l in 0:(len - 1)
        a = max(a, scale_absmax(unsafe_load(p, i + l * step)))
    end
    return a
end
@inline function svd_scale!(p::Ptr, a, i, step, len)
    c1, c2 = scale_factors(a)
    if (c1 != 1) | (c2 != 1)
        for l in 0:(len - 1)
            unsafe_store!(p, unsafe_load(p, i + l * step) * c1 * c2, i + l * step)
        end
    end
    return a
end
function svd_batch_anrm(A::Vector{<:StridedROCMatrix}, (ptrs, lda), m, n)
    lines = svd_anrm.(reshape(ptrs, 1, :), svd_lines(m, n, lda)...)
    anrm = maximum(lines; dims = 1)
    AMDGPU.unsafe_free!(lines)
    return anrm
end
function svd_batch_scale!(A::Vector{<:StridedROCMatrix}, (ptrs, lda), m, n, anrm)
    firsts, step, len = svd_lines(m, n, lda)
    # the broadcast needs a destination: one entry for each line
    lines = similar(anrm, length(firsts), length(ptrs))
    lines .= svd_scale!.(reshape(ptrs, 1, :), anrm, firsts, step, len)
    AMDGPU.unsafe_free!(lines)
    return anrm
end

function svd_scale!(A, args, m, n)
    (m == 0 || n == 0) && return nothing
    return svd_batch_scale!(A, args, m, n, svd_batch_anrm(A, args, m, n))
end

# outputs of a batched SVD, allocated with the smaller sizes, each on its own: they are the
# defaults of separate arguments
function batch_svd_S(A, T)
    m, n, b, _ = batch_size(A)
    return similar(A isa AbstractVector ? first(A) : A, real(T), min(m, n), b)
end
function batch_svd_U(A, T)
    m, n, b, _ = batch_size(A)
    return similar(A isa AbstractVector ? first(A) : A, T, m, min(m, n), b)
end
function batch_svd_Vt(A, T)
    m, n, b, _ = batch_size(A)
    return similar(A isa AbstractVector ? first(A) : A, T, min(m, n), n, b)
end

# The job for `U` or `Vt` of a batched SVD, as for `svd_job`, also checking the batch size.
# Only a 3-D `A` can be overwritten with `U` or `Vt`.
function batched_svd_job(A, b, X, side::Symbol; overwrite::Bool)
    job = svd_job(A isa AbstractVector ? first(A) : A, X, side; overwrite)
    job == 'N' || size(X, 3) == b ||
        throw(DimensionMismatch("batch size mismatch between A and $side"))
    return job
end

function check_batched_svd_values(A, m, n, b, S)
    eltype(S) == real(eltype(eltype(A))) ||
        throw(ArgumentError("S does not have the real element type of A"))
    size(S) == (min(m, n), b) || throw(DimensionMismatch("size mismatch between A and S"))
end

# allocate `U` or `Vt` of a batched SVD for a job character; `C_NULL` for 'N' and 'O'
function batch_svd_vectors(A, T, job::Char, side::Symbol, m, n, b; overwrite::Bool)
    k = min(m, n)
    A1 = A isa AbstractVector ? first(A) : A
    if job == 'A'
        side === :U ? similar(A1, T, m, m, b) : similar(A1, T, n, n, b)
    elseif job == 'S'
        side === :U ? similar(A1, T, m, k, b) : similar(A1, T, k, n, b)
    elseif job == 'N' || (overwrite && job == 'O')
        C_NULL
    else
        throw(ArgumentError("job$(side === :U ? "u" : "vt") must be one of 'A', 'S', $(overwrite ? "'O', " : "")or 'N'"))
    end
end

# the leading dimension and the stride of `U` or `Vt` of a batched SVD, or `C_NULL`
batch_ld(X) = X == C_NULL ? (1, 1) : (max(1, stride(X, 2)), stride(X, 3))

# consume the status of every matrix of a batch, as `check_info` does
function check_info_batch(devinfo::ROCVector{Cint}, chk = chklapackerror; check::Bool = check_info_scope[])
    if check
        info = Array(devinfo)
        AMDGPU.unsafe_free!(devinfo)
        foreach(i -> chk(BlasInt(i)), info)
    else
        AMDGPU.unsafe_free!(devinfo)
    end
    return
end

for (elty, relty, t) in ((:Float32, :Float32, :s), (:Float64, :Float64, :d),
                         (:ComplexF32, :Float32, :c), (:ComplexF64, :Float64, :z))
    for (AT, csuffix, jsuffix) in ((:(Vector{<:StridedROCMatrix{$elty}}), :_batched, :_batched!),
                                   (:(StridedROCArray{$elty, 3}), :_strided_batched, :_strided_batched!))
        gesvd, _gesvd, fgesvd = Symbol(:gesvd, jsuffix), Symbol(:_gesvd, jsuffix), Symbol(:rocsolver_, t, :gesvd, csuffix)
        gesdd, _gesdd, fgesdd = Symbol(:gesdd, jsuffix), Symbol(:_gesdd, jsuffix), Symbol(:rocsolver_, t, :gesdd, csuffix)
        gesvdj, _gesvdj, fgesvdj = Symbol(:gesvdj, jsuffix), Symbol(:_gesvdj, jsuffix), Symbol(:rocsolver_, t, :gesvdj, csuffix)
        @eval begin
            ## QR iteration

            function $gesvd(jobu::Char, jobvt::Char, A::$AT; check::Bool = check_info_scope[])
                m, n, b, _ = batch_size(A)
                U = batch_svd_vectors(A, $elty, jobu, :U, m, n, b; overwrite = true)
                Vt = batch_svd_vectors(A, $elty, jobvt, :Vt, m, n, b; overwrite = true)
                S = batch_svd_S(A, $elty)
                $_gesvd(jobu, jobvt, A, S, U, Vt, check)
                return U, S, Vt
            end

            function $gesvd(A::$AT,
                            S::StridedROCMatrix{$relty} = batch_svd_S(A, $elty),
                            U::StridedROCArray{$elty, 3} = batch_svd_U(A, $elty),
                            Vt::StridedROCArray{$elty, 3} = batch_svd_Vt(A, $elty);
                            check::Bool = check_info_scope[])
                m, n, b, _ = batch_size(A)
                chkstride1(S, U, Vt)
                check_batched_svd_values(A, m, n, b, S)
                U === A && Vt === A && throw(ArgumentError("A cannot hold both U and Vt"))
                jobu = batched_svd_job(A, b, U, :U; overwrite = true)
                jobvt = batched_svd_job(A, b, Vt, :Vt; overwrite = true)
                $_gesvd(jobu, jobvt, A, S, jobu in ('N', 'O') ? C_NULL : U,
                        jobvt in ('N', 'O') ? C_NULL : Vt, check)
                return U, S, Vt
            end

            # `U` and `Vt` are `C_NULL` when they are not referenced
            function $_gesvd(jobu::Char, jobvt::Char, A::$AT, S::StridedROCMatrix{$relty},
                             U, Vt, check::Bool)
                m, n, b, lda = batch_size(A)
                k = min(m, n)
                # rocSOLVER returns at once for empty matrices, without setting `info`
                (k == 0 || b == 0) && return S
                ldu, strideU = batch_ld(U)
                ldvt, strideVt = batch_ld(Vt)
                strideE = max(k - 1, 1)
                E = ROCVector{$relty}(undef, b * strideE)
                devinfo = ROCVector{Cint}(undef, b)
                args = batch_args(A, lda)
                anrm = svd_scale!(A, args, m, n)
                $fgesvd(rocBLAS.handle(), jobu, jobvt, m, n, args..., S, stride(S, 2),
                        U, ldu, strideU, Vt, ldvt, strideVt, E, strideE, 'I', devinfo, b)
                free_batch_args(A, args)
                unscale!(S, anrm)
                AMDGPU.unsafe_free!(E)
                # `info = i > 0`: the bidiagonal QR iteration did not converge.
                check_info_batch(devinfo, chklapackerror; check)
                return S
            end

            ## divide and conquer

            function $gesdd(jobu::Char, jobvt::Char, A::$AT; check::Bool = check_info_scope[])
                m, n, b, _ = batch_size(A)
                U = batch_svd_vectors(A, $elty, jobu, :U, m, n, b; overwrite = false)
                Vt = batch_svd_vectors(A, $elty, jobvt, :Vt, m, n, b; overwrite = false)
                S = batch_svd_S(A, $elty)
                $_gesdd(jobu, jobvt, A, S, U, Vt, check)
                return U, S, Vt
            end

            function $gesdd(A::$AT,
                            S::StridedROCMatrix{$relty} = batch_svd_S(A, $elty),
                            U::StridedROCArray{$elty, 3} = batch_svd_U(A, $elty),
                            Vt::StridedROCArray{$elty, 3} = batch_svd_Vt(A, $elty);
                            check::Bool = check_info_scope[])
                m, n, b, _ = batch_size(A)
                chkstride1(S, U, Vt)
                check_batched_svd_values(A, m, n, b, S)
                jobu = batched_svd_job(A, b, U, :U; overwrite = false)
                jobvt = batched_svd_job(A, b, Vt, :Vt; overwrite = false)
                $_gesdd(jobu, jobvt, A, S, jobu == 'N' ? C_NULL : U,
                        jobvt == 'N' ? C_NULL : Vt, check)
                return U, S, Vt
            end

            function $_gesdd(jobu::Char, jobvt::Char, A::$AT, S::StridedROCMatrix{$relty},
                             U, Vt, check::Bool)
                m, n, b, lda = batch_size(A)
                # rocSOLVER returns at once for empty matrices, without setting `info`
                (min(m, n) == 0 || b == 0) && return S
                ldu, strideU = batch_ld(U)
                ldvt, strideVt = batch_ld(Vt)
                devinfo = ROCVector{Cint}(undef, b)
                args = batch_args(A, lda)
                anrm = svd_scale!(A, args, m, n)
                $fgesdd(rocBLAS.handle(), jobu, jobvt, m, n, args..., S, stride(S, 2),
                        U, ldu, strideU, Vt, ldvt, strideVt, devinfo, b)
                free_batch_args(A, args)
                unscale!(S, anrm)
                # `info = 1`: the algorithm did not converge.
                check_info_batch(devinfo, chklapackerror; check)
                return S
            end

            ## Jacobi

            function $gesvdj(A::$AT; jobu::Char = 'S', jobvt::Char = 'S',
                             abstol::Real = eps($relty), max_sweeps::Integer = 100,
                             check::Bool = check_info_scope[])
                m, n, b, _ = batch_size(A)
                U = batch_svd_vectors(A, $elty, jobu, :U, m, n, b; overwrite = false)
                Vt = batch_svd_vectors(A, $elty, jobvt, :Vt, m, n, b; overwrite = false)
                S = batch_svd_S(A, $elty)
                dev_residual, dev_n_sweeps, dev_info =
                    $_gesvdj(jobu, jobvt, A, S, U, Vt, abstol, max_sweeps)

                # Without `check`, the diagnostics stay on the device: reading them would synchronize.
                check || return U, S, Vt, dev_residual, dev_n_sweeps, dev_info

                residual = Array(dev_residual)
                AMDGPU.unsafe_free!(dev_residual)
                n_sweeps = Array(dev_n_sweeps)
                AMDGPU.unsafe_free!(dev_n_sweeps)
                info = Array(dev_info)
                AMDGPU.unsafe_free!(dev_info)
                # `info = 1`: not converged within `max_sweeps`.
                foreach(i -> chklapackerror(BlasInt(i)), info)
                return U, S, Vt, residual, n_sweeps, info
            end

            function $gesvdj(A::$AT, S::StridedROCMatrix{$relty}, U::StridedROCArray{$elty, 3},
                             Vt::StridedROCArray{$elty, 3};
                             abstol::Real = eps($relty), max_sweeps::Integer = 100,
                             check::Bool = check_info_scope[])
                m, n, b, _ = batch_size(A)
                chkstride1(S, U, Vt)
                check_batched_svd_values(A, m, n, b, S)
                jobu = batched_svd_job(A, b, U, :U; overwrite = false)
                jobvt = batched_svd_job(A, b, Vt, :Vt; overwrite = false)
                dev_residual, dev_n_sweeps, dev_info =
                    $_gesvdj(jobu, jobvt, A, S, jobu == 'N' ? C_NULL : U,
                             jobvt == 'N' ? C_NULL : Vt, abstol, max_sweeps)
                AMDGPU.unsafe_free!(dev_residual)
                AMDGPU.unsafe_free!(dev_n_sweeps)
                # `info = 1`: not converged within `max_sweeps`.
                check_info_batch(dev_info, chklapackerror; check)
                return U, S, Vt
            end

            # Returns the device arrays that hold the residual, the number of sweeps and the
            # status of each matrix.
            function $_gesvdj(jobu::Char, jobvt::Char, A::$AT, S::StridedROCMatrix{$relty},
                              U, Vt, abstol::Real, max_sweeps::Integer)
                m, n, b, lda = batch_size(A)
                ldu, strideU = batch_ld(U)
                ldvt, strideVt = batch_ld(Vt)
                dev_residual = ROCVector{$relty}(undef, b)
                dev_n_sweeps = ROCVector{Cint}(undef, b)
                dev_info = ROCVector{Cint}(undef, b)
                # rocSOLVER returns at once for empty matrices, without setting its outputs
                if min(m, n) == 0 || b == 0
                    fill!(dev_residual, zero($relty))
                    fill!(dev_n_sweeps, zero(Cint))
                    fill!(dev_info, zero(Cint))
                    return dev_residual, dev_n_sweeps, dev_info
                end
                args = batch_args(A, lda)
                anrm = svd_scale!(A, args, m, n)
                $fgesvdj(rocBLAS.handle(), jobu, jobvt, m, n, args..., $relty(abstol),
                         dev_residual, Cint(max_sweeps), dev_n_sweeps, S, stride(S, 2),
                         U, ldu, strideU, Vt, ldvt, strideVt, dev_info, b)
                free_batch_args(A, args)
                svd_unscale_residual!(dev_residual, anrm)
                unscale!(S, anrm)
                return dev_residual, dev_n_sweeps, dev_info
            end
        end
    end
end

"""
    gesvd_batched!(jobu, jobvt, A; check = check_info_scope[]) -> (U, S, Vt)
    gesvd_batched!(A, S, U, Vt; check = check_info_scope[]) -> (U, S, Vt)
    gesvd_strided_batched!(jobu, jobvt, A; check = check_info_scope[]) -> (U, S, Vt)
    gesvd_strided_batched!(A, S, U, Vt; check = check_info_scope[]) -> (U, S, Vt)

[`gesvd!`](@ref) for each `m×n` matrix of a batch (`rocsolver_Xgesvd_batched` and
`rocsolver_Xgesvd_strided_batched`): a `Vector` of matrices of the same size and leading
dimension, or the slices `A[:, :, i]` of a 3-D array. Column `i` of the
`min(m, n)×batch` matrix `S`, and slice `i` of the 3-D arrays `U` and `Vt`, hold the result
for matrix `i`. Passing the 3-D array `A` itself as `U` or `Vt` overwrites it with them.

Throws a `LAPACKException` when the iteration did not converge for one of the matrices;
`check = false` skips reading the statuses, see [`check_info`](@ref).
"""
gesvd_batched!

"""
    gesvd_strided_batched!

[`gesvd_batched!`](@ref) for the slices `A[:, :, i]` of a 3-D array
(`rocsolver_Xgesvd_strided_batched`).
"""
gesvd_strided_batched!

"""
    gesdd_batched!(jobu, jobvt, A; check = check_info_scope[]) -> (U, S, Vt)
    gesdd_batched!(A, S, U, Vt; check = check_info_scope[]) -> (U, S, Vt)
    gesdd_strided_batched!(jobu, jobvt, A; check = check_info_scope[]) -> (U, S, Vt)
    gesdd_strided_batched!(A, S, U, Vt; check = check_info_scope[]) -> (U, S, Vt)

[`gesdd!`](@ref) for each matrix of a batch (`rocsolver_Xgesdd_batched` and
`rocsolver_Xgesdd_strided_batched`), with the arguments and results of
[`gesvd_batched!`](@ref). `A` cannot be overwritten with `U` or `Vt`.

As for `gesdd!`, rocSOLVER applies the divide-and-conquer method to `A'A` (`AA'` if `m < n`):
singular values near or below `sqrt(eps(real(eltype(A))))` times the largest one are
inaccurate and can be out of order, without an error. Use [`gesvd_batched!`](@ref) when they
matter.
"""
gesdd_batched!

"""
    gesdd_strided_batched!

[`gesdd_batched!`](@ref) for the slices `A[:, :, i]` of a 3-D array
(`rocsolver_Xgesdd_strided_batched`).
"""
gesdd_strided_batched!

"""
    gesvdj_batched!(A; jobu = 'S', jobvt = 'S', abstol = eps(real(eltype(A))), max_sweeps = 100,
                    check = check_info_scope[]) -> (U, S, Vt, residual, n_sweeps, info)
    gesvdj_batched!(A, S, U, Vt; abstol, max_sweeps = 100, check = check_info_scope[]) -> (U, S, Vt)
    gesvdj_strided_batched!(A; ...) -> (U, S, Vt, residual, n_sweeps, info)
    gesvdj_strided_batched!(A, S, U, Vt; ...) -> (U, S, Vt)

[`gesvdj!`](@ref) for each matrix of a batch (`rocsolver_Xgesvdj_batched` and
`rocsolver_Xgesvdj_strided_batched`), with the arguments and results of
[`gesvd_batched!`](@ref). `residual`, `n_sweeps` and `info` are vectors with an entry for
each matrix, on the device with `check = false`. `A` cannot be overwritten with `U` or `Vt`.
"""
gesvdj_batched!

"""
    gesvdj_strided_batched!

[`gesvdj_batched!`](@ref) for the slices `A[:, :, i]` of a 3-D array
(`rocsolver_Xgesvdj_strided_batched`).
"""
gesvdj_strided_batched!

## SVD by bisection, for some of the singular values

# The range of the singular values that `gesvdx!` computes, its bounds `vl`, `vu`, `il`, `iu`,
# and the most singular values it can find: those with an index in `irange`, counting from
# the largest, those in the interval `[vl, vu)`, or all of them.
function svx_range(k::Integer, irange, vl, vu)
    if irange !== nothing
        vl === vu === nothing || throw(ArgumentError("pass either irange, or vl and vu"))
        il, iu = first(irange), last(irange)
        # LAPACK's empty range for an empty matrix is 1:0
        (k == 0 && isempty(irange)) || 1 ≤ il ≤ iu ≤ k ||
            throw(ArgumentError("irange = $irange must satisfy 1 ≤ first(irange) ≤ last(irange) ≤ min(m, n) = $k"))
        return rocblas_srange_index, 0, 0, il, iu, length(irange)
    elseif vl !== nothing || vu !== nothing
        vl !== nothing && vu !== nothing || throw(ArgumentError("pass both vl and vu"))
        isfinite(vu) && 0 ≤ vl < vu ||
            throw(ArgumentError("vl = $vl and vu = $vu must be finite, with 0 ≤ vl < vu"))
        return rocblas_srange_value, vl, vu, 0, 0, k
    else
        return rocblas_srange_all, 0, 0, 0, 0, k
    end
end

# `vl < vu` must also hold for the values that rocSOLVER gets, of the real element type `R`
function svx_check_values(::Type{R}, srange, vl, vu) where {R}
    srange == rocblas_srange_value && !(R(vl) < R(vu)) &&
        throw(ArgumentError("vl = $vl and vu = $vu are not distinct $R values"))
    return
end

# whether the range of `svx_range` selects the singular value `σ` of a matrix with one row
# or column
svx_selects(srange, vl, vu, il, iu, σ) =
    srange == rocblas_srange_all || (srange == rocblas_srange_index && il == 1) ||
    (srange == rocblas_srange_value && vl ≤ σ < vu)

# entry `i` of the singular values of a matrix scaled for `a`, of which `nsv` were found
@inline svx_unscaled(s, i, nsv, a) = i ≤ nsv ? unscaled(s, a) : s

# The job for `U` (`side = :U`) or `Vt` of `gesvdx!`: `'N'` for an empty output, otherwise
# `'S'`, for at least `maxnsv` vectors. A batch has a third dimension of size `b`.
function svx_job(m, n, X, side::Symbol, maxnsv; b = nothing)
    isempty(X) && return 'N'
    len, nvec = side === :U ? (size(X, 1), size(X, 2)) : (size(X, 2), size(X, 1))
    len == (side === :U ? m : n) ||
        throw(DimensionMismatch(side === :U ? "row size mismatch between A and U" :
                                              "column size mismatch between A and Vt"))
    nvec ≥ maxnsv ||
        throw(DimensionMismatch("$side must hold at least $maxnsv singular vectors"))
    b === nothing || size(X, 3) == b ||
        throw(DimensionMismatch("batch size mismatch between A and $side"))
    return 'S'
end

# the outputs of `gesvdx!` with LAPACK-style arguments: `U` and `Vt` hold `maxnsv` vectors
function svx_outputs(A1, T, jobu, jobvt, m, n, maxnsv, b...)
    jobu in ('S', 'N') || throw(ArgumentError("jobu must be 'S' or 'N'"))
    jobvt in ('S', 'N') || throw(ArgumentError("jobvt must be 'S' or 'N'"))
    U = similar(A1, T, m, jobu == 'S' ? maxnsv : 0, b...)
    Vt = similar(A1, T, jobvt == 'S' ? maxnsv : 0, n, b...)
    return U, Vt
end
function svx_kwargs(srange::Char, vl, vu, il, iu)
    srange == 'A' && return (;)
    srange == 'V' && return (; vl, vu)
    srange == 'I' && return (; irange = il:iu)
    throw(ArgumentError("srange must be one of 'A', 'V' or 'I'"))
end
function svx_maxnsv(srange::Char, k, il, iu)
    srange == 'I' ? max(iu - il + 1, 0) : k
end

# For a matrix with a single row or column, rocSOLVER's `gesvdx` (ROCm 7.2.3 and 10.2) often
# finds no singular value (`nsv = 0`, `info = 0`) for the range of all of them or of an index;
# a range of values works. So compute its SVD directly: `σ = norm(A)`, and the normalized row
# or column.
function gesvdx_rank1!(A::StridedROCMatrix{T}, S, U, Vt, jobu, jobvt) where {T}
    n = size(A, 2)
    σ = norm(A)
    fill!(view(S, 1:1), σ)
    # `x` holds the normalized vector, `e` the trivial one
    x, e = n == 1 ? (jobu == 'S' ? view(U, :, 1) : nothing, jobvt == 'S' ? view(Vt, 1, :) : nothing) :
                    (jobvt == 'S' ? view(Vt, 1, :) : nothing, jobu == 'S' ? view(U, :, 1) : nothing)
    if x !== nothing
        if iszero(σ)
            # any unit vector
            fill!(x, zero(T))
            fill!(view(x, 1:1), one(T))
        else
            x .= (n == 1 ? view(A, :, 1) : view(A, 1, :)) ./ σ
        end
    end
    e === nothing || fill!(e, one(T))
    return σ
end

for (elty, relty, t) in ((:Float32, :Float32, :s), (:Float64, :Float64, :d),
                         (:ComplexF32, :Float32, :c), (:ComplexF64, :Float64, :z))
    fsingle = Symbol(:rocsolver_, t, :gesvdx)
    @eval begin
        function gesvdx!(jobu::Char, jobvt::Char, srange::Char, A::StridedROCMatrix{$elty};
                         vl::Real = 0, vu::Real = 0, il::Integer = 1,
                         iu::Integer = minimum(size(A)), check::Bool = check_info_scope[])
            m, n = size(A)
            k = min(m, n)
            U, Vt = svx_outputs(A, $elty, jobu, jobvt, m, n, svx_maxnsv(srange, k, il, iu))
            U, S, Vt, nsv = gesvdx!(A, similar(A, $relty, k), U, Vt; check,
                                    svx_kwargs(srange, vl, vu, il, iu)...)
            return jobu == 'S' ? U : C_NULL, S, jobvt == 'S' ? Vt : C_NULL, nsv
        end

        function gesvdx!(A::StridedROCMatrix{$elty},
                         S::StridedROCVector{$relty} = similar(A, $relty, min(size(A)...)),
                         U::StridedROCMatrix{$elty} = similar(A, $elty, size(A, 1), min(size(A)...)),
                         Vt::StridedROCMatrix{$elty} = similar(A, $elty, min(size(A)...), size(A, 2));
                         irange::Union{Nothing, AbstractUnitRange{<:Integer}} = nothing,
                         vl = nothing, vu = nothing, check::Bool = check_info_scope[])
            chkstride1(A, S, U, Vt)
            check_svd_values(A, S)
            m, n = size(A)
            k = min(m, n)
            srange, vl′, vu′, il, iu, maxnsv = svx_range(k, irange, vl, vu)
            svx_check_values($relty, srange, vl′, vu′)
            jobu = svx_job(m, n, U, :U, maxnsv)
            jobvt = svx_job(m, n, Vt, :Vt, maxnsv)
            (U === A || Vt === A) && throw(ArgumentError("U and Vt cannot be A itself"))
            k == 0 && return U, S, Vt, 0
            if k == 1
                σ = gesvdx_rank1!(A, S, U, Vt, jobu, jobvt)
                return U, S, Vt, Int(svx_selects(srange, vl′, vu′, il, iu, σ))
            end

            lda = max(1, stride(A, 2))
            U′, ldu = jobu == 'N' ? (C_NULL, 1) : (U, max(1, stride(U, 2)))
            Vt′, ldvt = jobvt == 'N' ? (C_NULL, 1) : (Vt, max(1, stride(Vt, 2)))
            # the bounds of an interval of singular values are scaled with the matrix
            a = svd_scale_host!(A)
            vl″, vu″ = scaled_bounds($relty(vl′), $relty(vu′), a)
            # the scaling can make the interval empty: no singular value lies in it then
            srange == rocblas_srange_value && !(vl″ < vu″) && return U, S, Vt, 0
            dev_nsv = ROCVector{Cint}(undef, 1)
            ifail = ROCVector{Cint}(undef, k)
            devinfo = ROCVector{Cint}(undef, 1)
            $fsingle(rocBLAS.handle(), jobu, jobvt, srange, m, n, A, lda, vl″, vu″,
                     il, iu, dev_nsv, S, U′, ldu, Vt′, ldvt, ifail, devinfo)
            AMDGPU.unsafe_free!(ifail)
            # `info = i > 0`: `i` singular vectors did not converge.
            check_info(devinfo, chklapackerror; check)
            nsv = Int(AMDGPU.@allowscalar dev_nsv[1])
            AMDGPU.unsafe_free!(dev_nsv)
            nsv == 0 || (view(S, 1:nsv) .= unscaled.(view(S, 1:nsv), a))
            return U, S, Vt, nsv
        end
    end

    for (AT, csuffix, jsuffix) in ((:(Vector{<:StridedROCMatrix{$elty}}), :_batched, :_batched!),
                                   (:(StridedROCArray{$elty, 3}), :_strided_batched, :_strided_batched!))
        gesvdx, fgesvdx = Symbol(:gesvdx, jsuffix), Symbol(:rocsolver_, t, :gesvdx, csuffix)
        gesvdj = Symbol(:gesvdj, jsuffix)
        @eval begin
            function $gesvdx(jobu::Char, jobvt::Char, srange::Char, A::$AT;
                             vl::Real = 0, vu::Real = 0, il::Integer = 1,
                             iu::Integer = min(batch_size(A)[1:2]...),
                             check::Bool = check_info_scope[])
                m, n, b, _ = batch_size(A)
                k = min(m, n)
                A1 = A isa AbstractVector ? first(A) : A
                U, Vt = svx_outputs(A1, $elty, jobu, jobvt, m, n, svx_maxnsv(srange, k, il, iu), b)
                U, S, Vt, nsv = $gesvdx(A, similar(A1, $relty, k, b), U, Vt; check,
                                        svx_kwargs(srange, vl, vu, il, iu)...)
                return jobu == 'S' ? U : C_NULL, S, jobvt == 'S' ? Vt : C_NULL, nsv
            end

            function $gesvdx(A::$AT,
                             S::StridedROCMatrix{$relty} = batch_svd_S(A, $elty),
                             U::StridedROCArray{$elty, 3} = batch_svd_U(A, $elty),
                             Vt::StridedROCArray{$elty, 3} = batch_svd_Vt(A, $elty);
                             irange::Union{Nothing, AbstractUnitRange{<:Integer}} = nothing,
                             vl = nothing, vu = nothing, check::Bool = check_info_scope[])
                m, n, b, lda = batch_size(A)
                chkstride1(S, U, Vt)
                check_batched_svd_values(A, m, n, b, S)
                k = min(m, n)
                srange, vl′, vu′, il, iu, maxnsv = svx_range(k, irange, vl, vu)
                svx_check_values($relty, srange, vl′, vu′)
                jobu = svx_job(m, n, U, :U, maxnsv; b)
                jobvt = svx_job(m, n, Vt, :Vt, maxnsv; b)
                (U === A || Vt === A) && throw(ArgumentError("U and Vt cannot be A itself"))
                (k == 0 || b == 0) && return U, S, Vt, zeros(Int, b)
                if k == 1
                    # see `gesvdx_rank1!`; the Jacobi method computes these SVDs exactly
                    A1 = A isa AbstractVector ? first(A) : A
                    $gesvdj(A, S, jobu == 'S' ? view(U, :, 1:1, :) : similar(A1, $elty, m, 0, b),
                            jobvt == 'S' ? view(Vt, 1:1, :, :) : similar(A1, $elty, 0, n, b); check)
                    σ = Array(view(S, 1, :))
                    nsv = [Int(svx_selects(srange, vl′, vu′, il, iu, σi)) for σi in σ]
                    return U, S, Vt, nsv
                end

                U′, ldu, strideU = jobu == 'N' ? (C_NULL, 1, 1) : (U, max(1, stride(U, 2)), stride(U, 3))
                Vt′, ldvt, strideVt = jobvt == 'N' ? (C_NULL, 1, 1) : (Vt, max(1, stride(Vt, 2)), stride(Vt, 3))
                args = batch_args(A, lda)
                anrm = svd_batch_anrm(A, args, m, n)
                vl″, vu″ = $relty(vl′), $relty(vu′)
                if srange == rocblas_srange_value
                    # The bounds of an interval are scaled with the matrices. rocSOLVER takes
                    # one interval for the batch: its matrices share the factor of the largest
                    # entry of all, which is needed on the host.
                    a = maximum(x -> isfinite(x) ? x : zero(x), anrm)
                    fill!(anrm, a)
                    vl″, vu″ = scaled_bounds(vl″, vu″, a)
                    # the scaling can make the interval empty: no singular value lies in it
                    if !(vl″ < vu″)
                        free_batch_args(A, args)
                        AMDGPU.unsafe_free!(anrm)
                        return U, S, Vt, zeros(Int, b)
                    end
                end
                svd_batch_scale!(A, args, m, n, anrm)
                dev_nsv = ROCVector{Cint}(undef, b)
                ifail = ROCVector{Cint}(undef, k * b)
                devinfo = ROCVector{Cint}(undef, b)
                $fgesvdx(rocBLAS.handle(), jobu, jobvt, srange, m, n, args...,
                         vl″, vu″, il, iu, dev_nsv, S, stride(S, 2),
                         U′, ldu, strideU, Vt′, ldvt, strideVt, ifail, k, devinfo, b)
                free_batch_args(A, args)
                AMDGPU.unsafe_free!(ifail)
                # `info[i] = j > 0`: `j` singular vectors of matrix `i` did not converge.
                check_info_batch(devinfo, chklapackerror; check)
                nsv = Int.(Array(dev_nsv))
                # scale back the singular values that were found: the other entries of `S`
                # stay as they are
                S .= svx_unscaled.(S, 1:k, reshape(dev_nsv, 1, :), reshape(anrm, 1, :))
                AMDGPU.unsafe_free!(dev_nsv)
                AMDGPU.unsafe_free!(anrm)
                return U, S, Vt, nsv
            end
        end
    end
end

"""
    gesvdx!(jobu, jobvt, srange, A; vl = 0, vu = 0, il = 1, iu = min(m, n),
            check = check_info_scope[]) -> (U, S, Vt, nsv)
    gesvdx!(A, S, U, Vt; irange = nothing, vl = nothing, vu = nothing,
            check = check_info_scope[]) -> (U, S, Vt, nsv)

Some of the singular values, and with `jobu`, `jobvt` `'S'` the singular vectors, of `A` by
bisection and inverse iteration (`rocsolver_Xgesvdx`): all of them (`srange = 'A'`), those
in the half-open interval `[vl, vu)` (`srange = 'V'`), or the `il`-th through `iu`-th
largest (`srange = 'I'`). The first `nsv` entries of `S`, in descending order, columns of
`U` and rows of `Vt` hold the result; the other entries are not written. `vl` and `vu`
must be finite, with `0 ≤ vl < vu` in the real element type of `A`. `A` is destroyed. With
`jobu` or `jobvt` `'N'`, `U` or `Vt` is returned as `C_NULL`.

The second form writes to the arrays that are passed, and selects the singular values with
an index in the unit range `irange`, those in `[vl, vu)`, or all of them. `S` has length `min(m, n)`, and
`U` (`m` rows) and `Vt` (`n` columns) hold at least `min(m, n)` singular vectors, or
`length(irange)`; pass an empty `U` or `Vt` to not compute it. Without `S`, `U` and `Vt`,
they are allocated for `min(m, n)` singular values. Reading `nsv` always synchronizes.

rocSOLVER can miss the singular value of a matrix with a single row or column; such
matrices are decomposed directly instead. As with LAPACK's `gesvdx`, the singular vectors
of singular values that are zero or below about `10eps` times the largest one (of a
rank-deficient `A`) can be far from orthogonal, without an error: use [`gesvd!`](@ref) for
those.

Throws a `LAPACKException` when singular vectors did not converge; `check = false` skips
reading the status, see [`check_info`](@ref).
"""
gesvdx!

"""
    gesvdx_batched!(jobu, jobvt, srange, A; vl = 0, vu = 0, il = 1, iu = min(m, n),
                    check = check_info_scope[]) -> (U, S, Vt, nsv)
    gesvdx_batched!(A, S, U, Vt; irange = nothing, vl = nothing, vu = nothing,
                    check = check_info_scope[]) -> (U, S, Vt, nsv)

[`gesvdx!`](@ref) for each matrix of a batch (`rocsolver_Xgesvdx_batched`): a `Vector` of
matrices of the same size and leading dimension. Column `i` of the `min(m, n)×batch` matrix
`S`, and slice `i` of the 3-D arrays `U` and `Vt`, hold the result for matrix `i`, of which
there are `nsv[i]` singular values.

Each matrix is scaled before the call, as for the other SVD wrappers. An interval
`[vl, vu)` is one for the whole batch, whose matrices then share the factor of the largest
entry of all: the result for a matrix whose entries are smaller than that one by more than
about `2^56` (single precision) or `2^500` (double precision) is wrong.
"""
gesvdx_batched!

"""
    gesvdx_strided_batched!

[`gesvdx_batched!`](@ref) for the slices `A[:, :, i]` of a 3-D array
(`rocsolver_Xgesvdx_strided_batched`).
"""
gesvdx_strided_batched!

for (fname, elty) in
        ((:rocsolver_dgetrf_batched,:Float64),
         (:rocsolver_sgetrf_batched,:Float32),
         (:rocsolver_zgetrf_batched,:ComplexF64),
         (:rocsolver_cgetrf_batched,:ComplexF32))
    @eval begin
        function getrf_batched!(A::Vector{<:StridedROCMatrix{$elty}})
            nb = length(A)
            m,n = size(A[1])
            ipiv = ROCVector{Cint}(undef, nb*n)
            getrf_batched!(A, ipiv)
        end

        function getrf_batched!(A::Vector{<:StridedROCMatrix{$elty}}, ipiv::ROCVector{Cint})
            m,n = size(A[1])
            lda = max(1, stride(A[1], 2))
            strideP = min(m,n)
            batch_count = length(A)
            info = ROCVector{Cint}(undef, batch_count)
            Aptrs = device_batch(A)
            $fname(rocBLAS.handle(), m, n, Aptrs, lda, ipiv, strideP, info, batch_count)

            flags = AMDGPU.@allowscalar collect(info)
            AMDGPU.unsafe_free!(info)
            return ipiv, flags, A
        end
    end
end

for (fname, elty) in
    ((:rocsolver_dgetri_batched, :Float64),
     (:rocsolver_sgetri_batched, :Float32),
     (:rocsolver_zgetri_batched, :ComplexF64),
     (:rocsolver_cgetri_batched, :ComplexF32))
    @eval begin
        function getri_batched!(A::Vector{<:StridedROCMatrix{$elty}}, ipiv::ROCVector{Cint})
            n = checksquare(A[1])
            lda = max(1, stride(A[1], 2))
            strideP = n
            batch_count = length(A)
            info = ROCVector{Cint}(undef, batch_count)
            Aptrs = device_batch(A)
            $fname(rocBLAS.handle(), n, Aptrs, lda, ipiv, strideP, info, batch_count)

            flags = AMDGPU.@allowscalar collect(info)
            AMDGPU.unsafe_free!(info)
            return ipiv, flags, A
        end
    end
end

# Conversions.

AMDGPU.ROCArray(Q::AbstractQ) = ROCMatrix(Q)
AMDGPU.ROCArray{T}(Q::AbstractQ) where T = ROCMatrix{T}(Q)

AMDGPU.ROCMatrix(Q::AbstractQ{T}) where T = ROCMatrix{T}(Q)
AMDGPU.ROCMatrix{T}(Q::QRPackedQ{S}) where {T, S} =
    ROCMatrix{T}(lmul!(Q, ROCMatrix{S}(I, size(Q, 1), min(size(Q.factors)...))))
AMDGPU.ROCMatrix{T, B}(Q::QRPackedQ{S}) where {T, B, S} = ROCMatrix{T}(Q)
AMDGPU.ROCMatrix{T}(Q::QRCompactWYQ) where T = error("QRCompactWY format is not supported.")

Matrix{T}(Q::QRPackedQ{S ,<:ROCArray, <:ROCArray}) where {T, S} = Array(ROCMatrix{T}(Q))
Matrix{T}(Q::QRCompactWYQ{S, <:ROCArray, <:ROCArray}) where {T, S} = Array(ROCMatrix{T}(Q))

function Base.getindex(Q::QRPackedQ{<:Any, <:ROCArray}, ::Colon, j::Int)
    y = AMDGPU.zeros(eltype(Q), size(Q, 2))
    y[j] = 1
    lmul!(Q, y)
end

const ROCMatOrAdj{T} = Union{
    ROCMatrix{T},
    LinearAlgebra.Adjoint{T, <:ROCMatrix{T}},
    LinearAlgebra.Transpose{T, <:ROCMatrix{T}}}

const ROCOrAdj{T} = Union{
    ROCVecOrMat{T},
    LinearAlgebra.Adjoint{T, <:ROCVecOrMat{T}},
    LinearAlgebra.Transpose{T, <:ROCVecOrMat{T}}}

function copy_rocblasfloat(As...)
    eltypes = eltype.(As)
    promoted_eltype = reduce(promote_type, eltypes)
    rocblasfloat = promote_type(Float32, promoted_eltype)
    rocblasfloat <: rocBLAS.ROCBLASFloat ||
        throw(ArgumentError("Cannot promote eltypes `$eltypes` to a ROCBLAS float type `$(rocBLAS.ROCBLASFloat)`."))

    out = _copywitheltype(rocblasfloat, As...)
    length(out) == 1 && return first(out)
    return out
end

_copywitheltype(::Type{T}, As...) where T = map(A -> copyto!(similar(A, T), A), As)

function Base.:\(_A::ROCMatOrAdj, _B::ROCOrAdj)
    A, B = copy_rocblasfloat(_A, _B)
    T = eltype(A)
    n, m = size(A)

    if n < m # LQ decomposition
        F, τ = geqrf!(ROCMatrix(A'))
        if B isa ROCVector{T}
            rocBLAS.trsv!('U', 'C', 'N', F[1:n, 1:n], B) # TODO use @view
            X = AMDGPU.zeros(T, m)
            view(X, 1:n) .= B
        else
            rocBLAS.trsm!('L', 'U', 'C', 'N', one(T), F[1:n, 1:n], B) # TODO use @view
            X = AMDGPU.zeros(T, m, size(B, 2))
            view(X, 1:n, :) .= B
        end
        ormqr!('L', 'N', F, τ, X)
    elseif n == m # LU decomposition with partial pivoting
        F, p, _ = getrf!(A)
        X = getrs!('N', F, p, B)
    else # QR decomposition
        F, τ = geqrf!(A)
        ormqr!('L', 'C', F, τ, B)
        if B isa ROCVector{T}
            X = B[1:m]
            rocBLAS.trsv!('U', 'N', 'N', F[1:m, 1:m], X) # TODO use @view
        else
            X = B[1:m, :]
            rocBLAS.trsm!('L', 'U', 'N', 'N', one(T), F[1:m, 1:m], X) # TODO use @view
        end
    end
    return X
end

LinearAlgebra.qr!(A::StridedROCMatrix{T}) where T = QR(geqrf!(A)...)

LinearAlgebra.lmul!(
    A::QRPackedQ{T,<:ROCArray,<:ROCArray}, B::StridedROCVecOrMat{T},
) where T =
    ormqr!('L', 'N', A.factors, A.τ, B)

LinearAlgebra.lmul!(
    adjA::LinearAlgebra.AdjointQ{<:Any,<:QRPackedQ{T,<:ROCArray,<:ROCArray}},
    B::StridedROCVecOrMat{T},
) where T <: rocBLAS.ROCBLASReal =
    ormqr!('L', 'T', adjA.Q.factors, adjA.Q.τ, B)

LinearAlgebra.lmul!(
    adjA::LinearAlgebra.AdjointQ{<:Any,<:QRPackedQ{T,<:ROCArray,<:ROCArray}},
    B::StridedROCVecOrMat{T},
) where T <: rocBLAS.ROCBLASComplex =
    ormqr!('L', 'C', adjA.Q.factors, adjA.Q.τ, B)

LinearAlgebra.rmul!(
    A::StridedROCVecOrMat{T},
    B::QRPackedQ{T,<:ROCArray,<:ROCArray},
) where T <: rocBLAS.ROCBLASFloat =
    ormqr!('R', 'N', B.factors, B.τ, A)

LinearAlgebra.rmul!(
    A::StridedROCVecOrMat{T},
    adjB::LinearAlgebra.AdjointQ{<:Any,<:QRPackedQ{T,<:ROCArray,<:ROCArray}},
) where T <: rocBLAS.ROCBLASReal =
    ormqr!('R', 'T', adjB.Q.factors, adjB.Q.τ, A)

LinearAlgebra.rmul!(
    A::StridedROCVecOrMat{T},
    adjB::LinearAlgebra.AdjointQ{<:Any,<:QRPackedQ{T,<:ROCArray,<:ROCArray}},
) where T <: rocBLAS.ROCBLASComplex =
    ormqr!('R', 'C', adjB.Q.factors, adjB.Q.τ, A)

function LinearAlgebra.ldiv!(_qr::QR, b::ROCVector)
    m, n = size(_qr)
    _x = UpperTriangular(_qr.R[1:min(m, n), 1:n]) \ ((_qr.Q' * b)[1:n])
    b[1:n] .= _x
    AMDGPU.unsafe_free!(_x)
    return b[1:n]
end

function LinearAlgebra.ldiv!(_qr::QR, B::ROCMatrix)
    m,n = size(_qr)
    _x = UpperTriangular(_qr.R[1:min(m,n), 1:n]) \ ((_qr.Q' * B)[1:n, 1:size(B, 2)])
    B[1:n, 1:size(B, 2)] .= _x
    AMDGPU.unsafe_free!(_x)
    return B[1:n, 1:size(B, 2)]
end

function LinearAlgebra.ldiv!(x::ROCArray, _qr::QR, b::ROCArray)
    _x = ldiv!(_qr, b)
    x .= vec(_x)
    AMDGPU.unsafe_free!(_x)
    return x
end

# Override \ for GPU QR to avoid stdlib's _zeros() allocating CPU arrays.
function Base.:\(F::QR{T,<:ROCMatrix,<:ROCVector}, b::ROCVector{T}) where T
    ldiv!(F, copy(b))
end

function Base.:\(F::QR{<:Any,<:ROCMatrix,<:ROCVector}, b::ROCVector)
    factors, τ, b = copy_rocblasfloat(F.factors, F.τ, b)
    ldiv!(QR(factors, τ), b)
end

function Base.:\(F::QR{T,<:ROCMatrix,<:ROCVector}, B::ROCMatrix{T}) where T
    ldiv!(F, copy(B))
end

function Base.:\(F::QR{<:Any,<:ROCMatrix,<:ROCVector}, B::ROCMatrix)
    factors, τ, B = copy_rocblasfloat(F.factors, F.τ, B)
    ldiv!(QR(factors, τ), B)
end

# Cholesky

function LinearAlgebra.ldiv!(C::Cholesky{T,<:ROCMatrix}, B::ROCVecOrMat{T}) where T <: rocBLAS.ROCBLASFloat
    rocSOLVER.potrs!(C.uplo, C.factors, B)
    return B
end

function Base.:\(F::Cholesky{T,<:ROCMatrix}, b::ROCVector{T}) where T
    ldiv!(F, copy(b))
end

function Base.:\(F::Cholesky{<:Any,<:ROCMatrix}, b::ROCVector)
    factors, b = copy_rocblasfloat(F.factors, b)
    ldiv!(Cholesky(factors, F.uplo, F.info), b)
end

function Base.:\(F::Cholesky{T,<:ROCMatrix}, B::ROCMatrix{T}) where T
    ldiv!(F, copy(B))
end

function Base.:\(F::Cholesky{<:Any,<:ROCMatrix}, B::ROCMatrix)
    factors, B = copy_rocblasfloat(F.factors, B)
    ldiv!(Cholesky(factors, F.uplo, F.info), B)
end

# LU
function LinearAlgebra.ldiv!(F::LU{T,<:ROCMatrix,<:ROCVector{Cint}}, B::ROCVecOrMat{T}) where T <: rocBLAS.ROCBLASFloat
    rocSOLVER.getrs!('N', F.factors, F.ipiv, B)
    return B
end

function Base.:\(F::LU{T,<:ROCMatrix,<:ROCVector{Cint}}, b::ROCVector{T}) where T
    ldiv!(F, copy(b))
end

function Base.:\(F::LU{<:Any,<:ROCMatrix,<:ROCVector{Cint}}, b::ROCVector)
    factors, b = copy_rocblasfloat(F.factors, b)
    ldiv!(LU{eltype(factors),typeof(factors),typeof(F.ipiv)}(factors, F.ipiv, F.info), b)
end

function Base.:\(F::LU{T,<:ROCMatrix,<:ROCVector{Cint}}, B::ROCMatrix{T}) where T
    ldiv!(F, copy(B))
end

function Base.:\(F::LU{<:Any,<:ROCMatrix,<:ROCVector{Cint}}, B::ROCMatrix)
    factors, B = copy_rocblasfloat(F.factors, B)
    ldiv!(LU{eltype(factors),typeof(factors),typeof(F.ipiv)}(factors, F.ipiv, F.info), B)
end

function LinearAlgebra.lu!(
    A::ROCMatrix{T}, ::LinearAlgebra.RowMaximum = LinearAlgebra.RowMaximum();
    check::Bool = true,
    allowsingular::Bool = false,
) where T <: rocBLAS.ROCBLASFloat
    factors, ipiv, info = rocSOLVER.getrf!(A)
    check && !allowsingular && LinearAlgebra.checknonsingular(BlasInt(info))
    return LU{T,typeof(factors),typeof(ipiv)}(factors, ipiv, BlasInt(info))
end

# SVD

"""
    SVDAlgorithm

Abstract supertype selecting which rocSOLVER routine backs `svd`/`svdvals` on a
`ROCArray`: [`QRAlgorithm`](@ref) (the default) or [`JacobiAlgorithm`](@ref).
"""
abstract type SVDAlgorithm end

"""
    QRAlgorithm <: SVDAlgorithm

Compute the SVD by bidiagonalization and QR iteration (rocSOLVER's `gesvd!`). The
default for `ROCMatrix`: accurate for every singular value, like LAPACK's `gesvd`.
"""
struct QRAlgorithm <: SVDAlgorithm end

"""
    JacobiAlgorithm <: SVDAlgorithm

Compute the SVD with rocSOLVER's Jacobi method (`gesvdj!`). Several times faster than
[`QRAlgorithm`](@ref), but it works on `A'A`, so singular values below `sqrt(eps) * σ₁`
and their singular vectors are inaccurate without any indication. Use it for
well-conditioned matrices when speed matters; it was the default in earlier versions.
"""
struct JacobiAlgorithm <: SVDAlgorithm end

# QR iteration is accurate for every singular value; rocSOLVER's Jacobi method is faster but
# loses those below sqrt(eps)·σ₁ without reporting it (see `JacobiAlgorithm`).
default_svd_algorithm(::ROCMatrix) = QRAlgorithm()

# NOTE: LinearAlgebra's default SVD path calls `LAPACK.gesdd!`, which rocSOLVER does not implement, so we own the whole `svd`/`svdvals` family for ROCMatrix and dispatch to `gesvd!`/`gesvdj!` (see JuliaGPU/AMDGPU.jl#837).

function LinearAlgebra.svd!(
    A::ROCMatrix{T}; full::Bool = false, alg = default_svd_algorithm(A),
) where T <: rocBLAS.ROCBLASFloat
    return _svd!(A, full, alg)
end

LinearAlgebra.svd(A::ROCMatrix; full::Bool = false, alg = default_svd_algorithm(A)) =
    svd!(copy_rocblasfloat(A); full, alg)

function _svd!(A::ROCMatrix{T}, full::Bool, ::QRAlgorithm) where T <: rocBLAS.ROCBLASFloat
    job = full ? 'A' : 'S'
    U, S, Vt = gesvd!(job, job, A)
    return LinearAlgebra.SVD(U, S, Vt)
end

function _svd!(A::ROCMatrix{T}, full::Bool, ::JacobiAlgorithm) where T <: rocBLAS.ROCBLASFloat
    job = full ? 'A' : 'S'
    U, S, Vt = gesvdj!(A; jobu = job, jobvt = job)
    return LinearAlgebra.SVD(U, S, Vt)
end

# Accept LinearAlgebra's own algorithm singletons: `QRIteration` maps to our QR path (keeps the old `svd(A; alg=QRIteration())` workaround working), and `DivideAndConquer` (whose `gesdd!` is unavailable) maps to the default.
_svd!(A::ROCMatrix, full::Bool, ::LinearAlgebra.QRIteration) = _svd!(A, full, QRAlgorithm())
_svd!(A::ROCMatrix, full::Bool, ::LinearAlgebra.DivideAndConquer) = _svd!(A, full, default_svd_algorithm(A))
_svd!(A::ROCMatrix, full::Bool, alg) =
    throw(ArgumentError("Unsupported SVD algorithm `$alg` for ROCArray."))

function LinearAlgebra.svdvals!(A::ROCMatrix{T}; alg = default_svd_algorithm(A)) where T <: rocBLAS.ROCBLASFloat
    return _svdvals!(A, alg)
end

LinearAlgebra.svdvals(A::ROCMatrix; alg = default_svd_algorithm(A)) =
    svdvals!(copy_rocblasfloat(A); alg)

_svdvals!(A::ROCMatrix{T}, ::QRAlgorithm) where T <: rocBLAS.ROCBLASFloat =
    gesvd!('N', 'N', A)[2]
_svdvals!(A::ROCMatrix{T}, ::JacobiAlgorithm) where T <: rocBLAS.ROCBLASFloat =
    gesvdj!(A; jobu = 'N', jobvt = 'N')[2]
_svdvals!(A::ROCMatrix, ::LinearAlgebra.QRIteration) = _svdvals!(A, QRAlgorithm())
_svdvals!(A::ROCMatrix, ::LinearAlgebra.DivideAndConquer) = _svdvals!(A, default_svd_algorithm(A))
_svdvals!(A::ROCMatrix, alg) =
    throw(ArgumentError("Unsupported SVD algorithm `$alg` for ROCArray."))

# LAPACK

for elty in (:Float32, :Float64, :ComplexF32, :ComplexF64)
    @eval begin
        LinearAlgebra.LAPACK.potrf!(uplo::Char, A::StridedROCMatrix{$elty}) = rocSOLVER.potrf!(uplo, A)
        LinearAlgebra.LAPACK.potrs!(uplo::Char, A::ROCMatrix{$elty}, B::StridedROCVecOrMat{$elty}) = rocSOLVER.potrs!(uplo, A, B)
        LinearAlgebra.LAPACK.sytrf!(uplo::Char, A::ROCMatrix{$elty}) = rocSOLVER.sytrf!(uplo, A)
        LinearAlgebra.LAPACK.sytrf!(uplo::Char, A::ROCMatrix{$elty}, ipiv::ROCVector{Cint}) = rocSOLVER.sytrf!(uplo, A, ipiv)
        LinearAlgebra.LAPACK.geqrf!(A::ROCMatrix{$elty}) = rocSOLVER.geqrf!(A)
        LinearAlgebra.LAPACK.geqrf!(A::ROCMatrix{$elty}, tau::ROCVector{$elty}) = rocSOLVER.geqrf!(A, tau)
        LinearAlgebra.LAPACK.getrf!(A::ROCMatrix{$elty}) = rocSOLVER.getrf!(A)
        LinearAlgebra.LAPACK.getrf!(A::ROCMatrix{$elty}, ipiv::ROCVector{Cint}) = rocSOLVER.getrf!(A, ipiv)
        LinearAlgebra.LAPACK.getrs!(trans::Char, A::ROCMatrix{$elty}, ipiv::ROCVector{Cint}, B::StridedROCVecOrMat{$elty}) = rocSOLVER.getrs!(trans, A, ipiv, B)
        LinearAlgebra.LAPACK.ormqr!(side::Char, trans::Char, A::ROCMatrix{$elty}, tau::ROCVector{$elty}, C::StridedROCVecOrMat{$elty}) = rocSOLVER.ormqr!(side, trans, A, tau, C)
        LinearAlgebra.LAPACK.orgqr!(A::ROCMatrix{$elty}, tau::ROCVector{$elty}) = rocSOLVER.orgqr!(A, tau)
        LinearAlgebra.LAPACK.gebrd!(A::ROCMatrix{$elty}) = rocSOLVER.gebrd!(A)
        LinearAlgebra.LAPACK.gesvd!(jobu::Char, jobvt::Char, A::ROCMatrix{$elty}) = rocSOLVER.gesvd!(jobu, jobvt, A)
        # rocSOLVER has no divide-and-conquer SVD; route any generic path that still reaches `gesdd!` to `gesvd!` so it runs on-device (see #837).
        LinearAlgebra.LAPACK.gesdd!(job::Char, A::ROCMatrix{$elty}) = rocSOLVER.gesvd!(job, job, A)
    end
end

function LinearAlgebra.eigen(A::Symmetric{T,<:ROCMatrix}) where {T<:BlasReal}
    A2 = copy(A.data)
    Eigen(syevd!(A.uplo, A2)...)
end

function LinearAlgebra.eigen(A::Hermitian{T,<:ROCMatrix}) where {T<:BlasComplex}
    A2 = copy(A.data)
    Eigen(heevd!(A.uplo, A2)...)
end

function LinearAlgebra.eigen(A::Hermitian{T,<:ROCMatrix}) where {T<:BlasReal}
    eigen(Symmetric(A))
end

function LinearAlgebra.eigen(A::Symmetric{T,<:ROCMatrix}, B::Symmetric{T,<:ROCMatrix}) where {T<:BlasReal}
    A2 = copy(A.data)
    B2 = copy(B.uplo == A.uplo ? B.data : B.data')
    Eigen(sygvd!(A.uplo, A2, B2)...)
end

function LinearAlgebra.eigen(A::Hermitian{T,<:ROCMatrix}, B::Hermitian{T,<:ROCMatrix}) where {T<:BlasComplex}
    A2 = copy(A.data)
    B2 = copy(B.uplo == A.uplo ? B.data : B.data')
    Eigen(hegvd!(A.uplo, A2, B2)...)
end

function LinearAlgebra.eigen(A::Hermitian{T,<:ROCMatrix}, B::Hermitian{T,<:ROCMatrix}) where {T<:BlasReal}
    eigen(Symmetric(A), Symmetric(B))
end

function LinearAlgebra.eigen(A::Hermitian{T,<:ROCMatrix}, B::Symmetric{T,<:ROCMatrix}) where {T<:BlasReal}
    eigen(Symmetric(A), B)
end

function LinearAlgebra.eigen(A::Symmetric{T,<:ROCMatrix}, B::Hermitian{T,<:ROCMatrix}) where {T<:BlasReal}
    eigen(A, Symmetric(B))
end

function LinearAlgebra.eigen(A::ROCMatrix{T}) where {T<:BlasReal}
    A2 = copy(A)
    issymmetric(A) ? Eigen(syevd!('U', A2)...) : error("GPU eigensolver supports only Hermitian or Symmetric matrices.")
end

function LinearAlgebra.eigen(A::ROCMatrix{T}) where {T<:BlasComplex}
    A2 = copy(A)
    ishermitian(A) ? Eigen(heevd!('U', A2)...) : error("GPU eigensolver supports only Hermitian or Symmetric matrices.")
end
