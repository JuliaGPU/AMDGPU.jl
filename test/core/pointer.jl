import AMDGPU.Mem: HIPBuffer, HostBuffer, UnifiedBuffer

# constructors
voidptr_a = ROCPtr{Cvoid}(Int(0xDEADBEEF))
@test reinterpret(Ptr{Cvoid}, voidptr_a) == Ptr{Cvoid}(Int(0xDEADBEEF))
@test ROC_NULL === ROCPtr{Cvoid}(0)

# getters
@test eltype(voidptr_a) == Cvoid

# comparisons
voidptr_b = ROCPtr{Cvoid}(Int(0xCAFEBABE))
@test voidptr_a != voidptr_b

@test sprint(show, ROCPtr{Int}(Int(0xDEADBEEF))) == "$(ROCPtr{Int}) @0x00000000deadbeef"

@testset "conversions" begin
    # between regular and GPU pointers
    @test_throws ArgumentError convert(Ptr{Cvoid}, voidptr_a)

    # between GPU pointers
    intptr_a = ROCPtr{Int}(Int(0xDEADBEEF))
    @test convert(typeof(intptr_a), voidptr_a) == intptr_a

    # convert back and forth from UInt
    intptr_b = ROCPtr{Int}(Int(0xDEADBEEF))
    @test convert(UInt, intptr_b) == 0xDEADBEEF
    @test convert(ROCPtr{Int}, Int(0xDEADBEEF)) == intptr_b
    @test Int(intptr_b) == Int(0xDEADBEEF)

    # pointer arithmetic
    intptr_c = ROCPtr{Int}(Int(0xDEADBEEF))
    intptr_d = 2 + intptr_c
    @test isless(intptr_c, intptr_d)
    @test intptr_d - intptr_c == 2
    @test intptr_d - 2 == intptr_c
end

@testset "GPU or CPU integration" begin
    # the conversion that a `ccall` does for an argument of type `P`
    pass(P, x) = Base.unsafe_convert(P, Base.cconvert(P, x))

    a = [1]
    @test pass(Ptr{Int}, a) isa Ptr{Int}
    @test_throws Exception pass(ROCPtr{Int}, a)
    @test pass(PtrOrROCPtr{Int}, a) isa PtrOrROCPtr{Int}
    @test reinterpret(Ptr{Int}, pass(PtrOrROCPtr{Int}, a)) == pointer(a)

    b = ROCArray{Int, 1, HIPBuffer}(a)
    @test pass(ROCPtr{Int}, b) isa ROCPtr{Int}
    @test_throws ArgumentError pass(Ptr{Int}, b)
    @test pass(PtrOrROCPtr{Int}, b) isa PtrOrROCPtr{Int}
    @test reinterpret(ROCPtr{Int}, pass(PtrOrROCPtr{Int}, b)) == pointer(b)

    @test_throws ArgumentError pass(PtrOrROCPtr{Int}, 1)
end

@testset "array pointers ($B)" for B in (HIPBuffer, UnifiedBuffer, HostBuffer)
    a = ROCArray{Int, 1, B}([1, 2, 3])
    @test pointer(a) isa ROCPtr{Int}
    @test pointer(a, 2) == pointer(a) + sizeof(Int)
    @test pointer(a; type=HIPBuffer) === pointer(a)
    @test Base.unsafe_convert(ROCPtr{Int}, a) === pointer(a)
    @test Base.unsafe_convert(ROCPtr{UInt}, a) === ROCPtr{UInt}(pointer(a))
    @test pointer(view(a, 2:3)) === pointer(a, 2)
    @test Base.unsafe_convert(ROCPtr{Int}, view(a, 2:3)) === pointer(a, 2)

    # arguments that take either kind of pointer get the GPU address
    por = Base.unsafe_convert(PtrOrROCPtr{Int}, Base.cconvert(PtrOrROCPtr{Int}, a))
    @test reinterpret(ROCPtr{Int}, por) === pointer(a)

    if B == HIPBuffer
        @test_throws ArgumentError pointer(a; type=HostBuffer)
        @test_throws ArgumentError Base.unsafe_convert(Ptr{Int}, a)
    else
        @test pointer(a; type=HostBuffer) isa Ptr{Int}
        @test Base.unsafe_convert(Ptr{Int}, a) === pointer(a; type=HostBuffer)
        @test unsafe_load(pointer(a, 3; type=HostBuffer)) == 3
        B == UnifiedBuffer && @test UInt(pointer(a)) == UInt(pointer(a; type=HostBuffer))
    end

    # wrapping the GPU pointer gives an array of the same memory
    w = unsafe_wrap(ROCArray, pointer(a), 3)
    @test w isa ROCArray{Int, 1, B}
    @test pointer(w) === pointer(a)
    @test Array(w) == [1, 2, 3]
    if B == HIPBuffer
        @test_throws ArgumentError unsafe_wrap(Array, pointer(a), 3)
        # device memory is not known by a CPU address
        @test_throws ArgumentError unsafe_wrap(ROCArray, reinterpret(Ptr{Int}, pointer(a)), 3)
    else
        h = unsafe_wrap(Array, pointer(a), 3)
        @test h == [1, 2, 3]
        @test pointer(h) === pointer(a; type=HostBuffer)
        # as does wrapping the CPU pointer
        w = unsafe_wrap(ROCArray, pointer(a; type=HostBuffer), 3)
        @test w isa ROCArray{Int, 1, B}
        @test pointer(w) === pointer(a)
    end
    # memory that HIP doesn't know has no GPU address
    @test_throws ArgumentError unsafe_wrap(ROCArray, reinterpret(ROCPtr{Int}, pointer([1, 2, 3])), 3)
end

@testset "reference values" begin
    ref = ROCRef(1)
    @test Base.unsafe_convert(ROCPtr{Int}, ref) isa ROCPtr{Int}
    @test Base.unsafe_convert(ROCPtr{Cvoid}, ref) isa ROCPtr{Cvoid}
    @test Base.unsafe_convert(PtrOrROCPtr{Int}, Base.cconvert(PtrOrROCPtr{Int}, ref)) isa PtrOrROCPtr{Int}
    @test ref[] == 1

    # host references are passed by their CPU address
    href = Ref(1)
    GC.@preserve href begin
        ptr = Base.unsafe_convert(PtrOrROCPtr{Int}, Base.cconvert(PtrOrROCPtr{Int}, href))
        @test reinterpret(Ptr{Int}, ptr) == Base.unsafe_convert(Ptr{Int}, href)
    end
end

@testset "copies" begin
    a = ROCArray{Int, 1, HIPBuffer}([1, 2, 3])
    b = ROCArray{Int, 1, HIPBuffer}(undef, 3)
    h = zeros(Int, 3)
    GC.@preserve a b h begin
        @test unsafe_copyto!(pointer(b), pointer(a), 3) === pointer(b)
        unsafe_copyto!(pointer(h), pointer(b), 3)
        AMDGPU.synchronize()
        @test h == [1, 2, 3]
        unsafe_copyto!(pointer(a, 2), pointer(h), 2)
    end
    @test Array(a) == [1, 1, 2]
end
