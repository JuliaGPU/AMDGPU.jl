using Test
using AMDGPU
using AMDGPU: BFloat16, ROCArray, @roc
using AMDGPU.Device: MFMA_CDNA, workgroupIdx

AMDGPU.allowscalar(false)

# memory types of `C` and `D` for input type `T`
function memory_types(T)
    R = MFMA_CDNA._accumulator(T)
    return R == Float32 ? (Float32, Float16, BFloat16) : (R,)
end

@testset "MFMA_CDNA host" begin
    # the (lane, element) holding each coordinate, the inverse direction of the lane maps in
    # AMD's Matrix Instruction Calculator:
    # https://github.com/ROCm/amd_matrix_instruction_calculator/blob/94b1f16bf3a2c7089f0f3ec0b3eb303396a18776/matrix_calculator.py#L5401-L5530
    calc_a(i, k, M, L) = (i + M * (k ÷ L), k % L + 1)    # A[i, k], L elements per lane
    calc_b(k, j, N, L) = (j + N * (k ÷ L), k % L + 1)    # B[k, j]
    function calc_d(i, j, N, rows)    # C[i, j] and D[i, j], in groups of `rows` rows
        groups = 64 ÷ N
        return j + N * (i ÷ rows % groups), i ÷ (rows * groups) * rows + i % rows + 1
    end

    @testset "lane maps $T $M×$N×$K" for (T, _, _, shapes) in MFMA_CDNA.INSTRUCTIONS, (M, N, K) in shapes
        L, rows = M * K ÷ 64, T == Float64 ? 1 : 4
        at(index, (lane, e), dims...) = index(Int32(lane), e, dims...)
        @test all(at(MFMA_CDNA.a_index, calc_a(i, k, M, L), M, L) == (i, k) for i in 0:M-1, k in 0:K-1)
        @test all(at(MFMA_CDNA.b_index, calc_b(k, j, N, L), N, L) == (k, j) for k in 0:K-1, j in 0:N-1)
        @test all(at(MFMA_CDNA.accumulator_index, calc_d(i, j, N, rows), N, rows) == (i, j)
                  for i in 0:M-1, j in 0:N-1)
    end

    # the fragment loads and stores of every lane, on host memory with a padded leading
    # dimension and varying values, so that a transposed or misplaced element shows
    ld = Int32(67)
    memindex(::Type{MFMA_CDNA.ColMajor}, row, col) = col * ld + row + 1
    memindex(::Type{MFMA_CDNA.RowMajor}, row, col) = row * ld + col + 1
    hostptr(x) = reinterpret(Core.LLVMPtr{eltype(x), 0}, pointer(x))
    function load_all(load, buf, layout, shape, calc, m, n, T)
        frags = GC.@preserve buf [load(hostptr(buf), ld, layout, Int32(lane), shape) for lane in 0:63]
        count = m * n ÷ 64
        @test first(frags) isa MFMA_CDNA.Fragment{m, n, T, count}
        got = [frags[lane + 1].data[e].value for e in 1:count, lane in 0:63]
        expected = similar(got)
        for row in 0:m-1, col in 0:n-1
            lane, e = calc(row, col)
            val = buf[memindex(layout, row, col)]
            expected[e, lane + 1] = T == Int16 ? reinterpret(Int16, val) : T(val)
        end
        return got, expected
    end

    @testset "$T $M×$N×$K $layout" for (T, _, _, shapes) in MFMA_CDNA.INSTRUCTIONS,
        (M, N, K) in shapes, layout in (MFMA_CDNA.ColMajor, MFMA_CDNA.RowMajor)
        shape, acc = MFMA_CDNA.Shape{M, N, K}, MFMA_CDNA._accumulator(T)
        L, count, rows = M * K ÷ 64, M * N ÷ 64, acc == Float64 ? 1 : 4
        bits = T == BFloat16 ? Int16 : T
        buf = T.(mod.(1:64ld, 251) .- 125)
        @test ==(load_all(MFMA_CDNA._load_a, buf, layout, shape,
                          (i, j) -> calc_a(i, j, M, L), M, K, bits)...)
        @test ==(load_all(MFMA_CDNA._load_b, buf, layout, shape,
                          (i, j) -> calc_b(i, j, N, L), K, N, bits)...)

        @testset "$R" for R in memory_types(T)
            buf = R.(mod.(1:64ld, 251) .- 125)
            @test ==(load_all(MFMA_CDNA._load_c, buf, layout, shape,
                              (i, j) -> calc_d(i, j, N, rows), M, N, acc)...)

            # each lane stores a fragment encoding (lane, e) into a buffer of -1
            buf = fill(R(-1), 64ld)
            GC.@preserve buf for lane in 0:63
                frag = MFMA_CDNA.Fragment{M, N, acc, count}(
                    ntuple(e -> VecElement(acc(count * lane + e)), count))
                MFMA_CDNA._store_d(hostptr(buf), frag, ld, layout, Int32(lane))
            end
            expected = fill(R(-1), 64ld)
            for row in 0:M-1, col in 0:N-1
                lane, e = calc_d(row, col, N, rows)
                expected[memindex(layout, row, col)] = count * lane + e
            end
            @test buf == expected
        end
    end

    @testset "Int8 and BFloat16 operands" begin
        bytes = ntuple(i -> VecElement(Int8(13i - 100)), 16)
        packed(T, x) = only(reinterpret(T, [b.value for b in x]))
        @test MFMA_CDNA._llvm(bytes[1:4]) === packed(Int32, bytes[1:4])
        @test MFMA_CDNA._llvm(bytes[1:8]) === packed(Int64, bytes[1:8])
        @test MFMA_CDNA._llvm(bytes) === ntuple(i -> VecElement(packed(Int32, bytes[4i-3:4i])), 4)
        @test MFMA_CDNA._llvm(ntuple(i -> VecElement(reinterpret(Int16, BFloat16(i))), 8)) ===
              ntuple(i -> VecElement(BFloat16(i)), 8)
    end

    @testset "_offset $T $stride" for T in (Float16, Float32),
                                      stride in (Int32(19), Int32(1 << 28), typemax(Int32))
        row, col = Int32(3), Int32(14)
        @test MFMA_CDNA._offset(MFMA_CDNA.ColMajor, row, col, stride, T) ===
              (Int64(col) * Int64(stride) + Int64(row)) * sizeof(T)
        @test MFMA_CDNA._offset(MFMA_CDNA.RowMajor, row, col, stride, T) ===
              (Int64(row) * Int64(stride) + Int64(col)) * sizeof(T)
    end
end

_arch_str = first(split(AMDGPU.HIP.gcn_arch(AMDGPU.device()), ':'))
is_cdna = _arch_str in ("gfx908", "gfx90a", "gfx942", "gfx950")
if !is_cdna
    @info "Skipping MFMA_CDNA device tests on $_arch_str (requires CDNA)"
else
    # Tile base pointer + stride by layout, for an R×C matrix and the tile at (r, c).
    _tile(ptr, ::Type{MFMA_CDNA.ColMajor}, r, c, R, C, ::Type{T}) where T =
        ptr + (c * R + r) * Int32(sizeof(T)), R
    _tile(ptr, ::Type{MFMA_CDNA.RowMajor}, r, c, R, C, ::Type{T}) where T =
        ptr + (r * C + c) * Int32(sizeof(T)), C

    # D = A * B + C, one wavefront per tile of D
    function mfma_kernel!(D::AbstractArray{R}, A::AbstractArray{T}, B, C,
                          M::Int32, N::Int32, K::Int32, layout,
                          shape::Type{MFMA_CDNA.Shape{m, n, step}}) where {T, R, m, n, step}
        tile_row = (workgroupIdx().x - Int32(1)) * Int32(m)
        tile_col = (workgroupIdx().y - Int32(1)) * Int32(n)

        c_ptr, c_stride = _tile(pointer(C), layout, tile_row, tile_col, M, N, R)
        c_frag = MFMA_CDNA.load_c(c_ptr, c_stride, layout, shape)
        k = Int32(0)
        while k < K
            a_ptr, a_stride = _tile(pointer(A), layout, tile_row, k, M, K, T)
            b_ptr, b_stride = _tile(pointer(B), layout, k, tile_col, K, N, T)
            a_frag = MFMA_CDNA.load_a(a_ptr, a_stride, layout, shape)
            b_frag = MFMA_CDNA.load_b(b_ptr, b_stride, layout, shape)
            c_frag = MFMA_CDNA.mma(a_frag, b_frag, c_frag)
            k += Int32(step)
        end

        d_ptr, d_stride = _tile(pointer(D), layout, tile_row, tile_col, M, N, R)
        MFMA_CDNA.store_d(d_ptr, c_frag, d_stride, layout)
        return
    end

    # host arrays in the given layout: a RowMajor matrix is stored as its transpose
    _store(::Type{MFMA_CDNA.ColMajor}, x) = x
    _store(::Type{MFMA_CDNA.RowMajor}, x) = permutedims(x)

    @info "Running MFMA_CDNA device tests on $_arch_str"
    @testset "MFMA_CDNA" begin
        instructions = [(T, suffix, shape) for (T, suffix, targets, shapes) in MFMA_CDNA.INSTRUCTIONS
                        if _arch_str in targets for shape in shapes]
        @testset "$layout $M×$N×$K $T $suffix $m×$n×$k -> $R" for (T, suffix, (m, n, k)) in instructions,
            (M, N, K) in ((m, n, k), (2m, 3n, 5k)),
            layout in (MFMA_CDNA.ColMajor, MFMA_CDNA.RowMajor), R in memory_types(T)
            # small integers keep the products, sums and Float16 results exact, and a
            # nonzero C exposes a wrong accumulator mapping. BFloat16 has 8 significant bits:
            # multiples of 128 in C are exact in it, and `store_d` has to round the results
            a = T.(rand(-2:2, M, K))
            b = T.(rand(-2:2, K, N))
            c = R.(rand(-8:8, M, N) .* (R == BFloat16 ? 128 : 1))
            if suffix == "f32" && R == Float32
                # A nonzero low bit that narrowing either operand to FP16 would lose.
                a[1:2, :] .= 0
                a[1, 1], a[2, 2] = 1 + 2f0^-12, 1
                b[:, 1:2] .= 0
                b[1, 1], b[2, 2] = 1, 1 + 2f0^-12
            end
            A, B, C = ROCArray.(_store.(layout, (a, b, c)))
            D = ROCArray(_store(layout, fill(typemax(R), M, N)))

            @roc gridsize=(M ÷ m, N ÷ n) groupsize=64 mfma_kernel!(
                D, A, B, C, Int32(M), Int32(N), Int32(K), layout, MFMA_CDNA.Shape{m, n, k})
            acc = MFMA_CDNA._accumulator(T)
            @test _store(layout, Array(D)) == R.(acc.(a) * acc.(b) + acc.(c))
        end

        @testset "fill_c $M×$N" for (M, N, K) in ((16, 16, 4), (32, 32, 2))
            function fill_kernel!(D, shape)
                MFMA_CDNA.store_d(pointer(D), MFMA_CDNA.fill_c(Float32, 3f0, shape), Int32(size(D, 1)),
                                  MFMA_CDNA.ColMajor)
                return
            end
            D = AMDGPU.zeros(Float32, M, N)
            @roc groupsize=64 fill_kernel!(D, MFMA_CDNA.Shape{M, N, K})
            @test all(==(3f0), Array(D))
        end
    end
end
