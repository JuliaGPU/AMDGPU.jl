using Test
using AMDGPU
using AMDGPU: BFloat16, ROCArray, @roc
using AMDGPU.Device: MFMA_CDNA, workgroupIdx

AMDGPU.allowscalar(false)

@testset "MFMA_CDNA host" begin
    # the (lane, element) holding each coordinate, the inverse direction of the lane maps in
    # AMD's Matrix Instruction Calculator:
    # https://github.com/ROCm/amd_matrix_instruction_calculator/blob/94b1f16bf3a2c7089f0f3ec0b3eb303396a18776/matrix_calculator.py#L5401-L5530
    calc_a(i, k, n) = (i + 16 * (k ÷ n), k % n + 1)    # A[i, k]
    calc_b(k, j, n) = (j + 16 * (k ÷ n), k % n + 1)    # B[k, j]
    calc_d(i, j) = (j + 16 * (i ÷ 4), i % 4 + 1)    # C[i, j] and D[i, j]

    @testset "lane maps" begin
        for n in (1, 4), x in 0:15, k in 0:4n-1
            lane, e = calc_a(x, k, n)
            @test MFMA_CDNA.a_index(Int32(lane), e, n) == (x, k)
            lane, e = calc_b(k, x, n)
            @test MFMA_CDNA.b_index(Int32(lane), e, n) == (k, x)
        end
        for x in 0:15, y in 0:15
            lane, e = calc_d(x, y)
            @test MFMA_CDNA.accumulator_index(Int32(lane), e) == (x, y)
        end
    end

    # the fragment loads and stores of every lane, on host memory with a padded leading
    # dimension and distinct values, so that a transposed or misplaced element shows
    ld = Int32(19)
    memindex(::Type{MFMA_CDNA.ColMajor}, row, col) = col * ld + row + 1
    memindex(::Type{MFMA_CDNA.RowMajor}, row, col) = row * ld + col + 1
    hostptr(x) = reinterpret(Core.LLVMPtr{eltype(x), 0}, pointer(x))
    function load_all(load, buf, layout, calc, m, n, T)
        frags = GC.@preserve buf [load(hostptr(buf), ld, layout, Int32(lane)) for lane in 0:63]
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

    @testset "$layout" for layout in (MFMA_CDNA.ColMajor, MFMA_CDNA.RowMajor)
        @testset "$T" for (T, bits, k) in ((Float16, Float16, 16), (BFloat16, Int16, 16),
                                          (Float32, Float32, 4))
            @test MFMA_CDNA.K(T) == k
            buf = T.((1:16ld) .- 151)
            @test ==(load_all(MFMA_CDNA._load_a, buf, layout,
                              (i, j) -> calc_a(i, j, k ÷ 4), 16, k, bits)...)
            @test ==(load_all(MFMA_CDNA._load_b, buf, layout,
                              (i, j) -> calc_b(i, j, k ÷ 4), k, 16, bits)...)
        end

        @testset "$R" for R in (Float16, Float32)
            buf = R.(1:16ld)
            @test ==(load_all(MFMA_CDNA._load_c, buf, layout, calc_d, 16, 16, Float32)...)

            # each lane stores a fragment encoding (lane, e) into a NaN-filled buffer
            buf = fill(R(NaN), 16ld)
            GC.@preserve buf for lane in 0:63
                frag = MFMA_CDNA.FragmentC_F32(ntuple(e -> VecElement(Float32(4lane + e)), 4))
                MFMA_CDNA._store_d(hostptr(buf), frag, ld, layout, Int32(lane))
            end
            expected = fill(R(NaN), 16ld)
            for row in 0:15, col in 0:15
                lane, e = calc_d(row, col)
                expected[memindex(layout, row, col)] = 4lane + e
            end
            @test isequal(buf, expected)
        end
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

    # D = A * B + C, one wavefront per 16×16 tile of D
    function mfma_kernel!(D::AbstractArray{R}, A::AbstractArray{T}, B, C,
                          M::Int32, N::Int32, K::Int32, layout) where {T, R}
        tile_row = (workgroupIdx().x - Int32(1)) * Int32(MFMA_CDNA.M)
        tile_col = (workgroupIdx().y - Int32(1)) * Int32(MFMA_CDNA.N)

        c_ptr, c_stride = _tile(pointer(C), layout, tile_row, tile_col, M, N, R)
        c_frag = MFMA_CDNA.load_c(c_ptr, c_stride, layout)
        k = Int32(0)
        while k < K
            a_ptr, a_stride = _tile(pointer(A), layout, tile_row, k, M, K, T)
            b_ptr, b_stride = _tile(pointer(B), layout, k, tile_col, K, N, T)
            a_frag = MFMA_CDNA.load_a(a_ptr, a_stride, layout)
            b_frag = MFMA_CDNA.load_b(b_ptr, b_stride, layout)
            c_frag = MFMA_CDNA.mma(a_frag, b_frag, c_frag)
            k += Int32(MFMA_CDNA.K(T))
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
        inputs = _arch_str == "gfx908" ? (Float16, Float32) : (Float16, BFloat16, Float32)
        @testset "$layout $M×$N×$K $T -> $R" for T in inputs,
            (M, N, K) in ((16, 16, MFMA_CDNA.K(T)), (32, 48, 80)),
            layout in (MFMA_CDNA.ColMajor, MFMA_CDNA.RowMajor), R in (Float32, Float16)
            # small integers keep the products, sums and Float16 results exact, and a
            # nonzero C exposes a wrong accumulator mapping
            a = T.(rand(-2:2, M, K))
            b = T.(rand(-2:2, K, N))
            c = R.(rand(-8:8, M, N))
            if T == Float32 && R == Float32
                # A nonzero low bit that narrowing either operand to FP16 would lose.
                a[1:2, :] .= 0
                a[1, 1], a[2, 2] = 1 + 2f0^-12, 1
                b[:, 1:2] .= 0
                b[1, 1], b[2, 2] = 1, 1 + 2f0^-12
            end
            A, B, C = ROCArray.(_store.(layout, (a, b, c)))
            D = ROCArray(_store(layout, fill(R(NaN), M, N)))

            @roc gridsize=(M ÷ 16, N ÷ 16) groupsize=64 mfma_kernel!(
                D, A, B, C, Int32(M), Int32(N), Int32(K), layout)
            @test _store(layout, Array(D)) == R.(Float32.(a) * Float32.(b) + Float32.(c))
        end

        @testset "fill_c" begin
            function fill_kernel!(D)
                MFMA_CDNA.store_d(pointer(D), MFMA_CDNA.fill_c(Float32, 3f0), Int32(16),
                                  MFMA_CDNA.ColMajor)
                return
            end
            D = AMDGPU.zeros(Float32, 16, 16)
            @roc groupsize=64 fill_kernel!(D)
            @test all(==(3f0), Array(D))
        end
    end
end
