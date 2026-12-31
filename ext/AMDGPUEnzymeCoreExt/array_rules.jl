# Rules for the ROCArray constructors, ported from CUDA.jl's EnzymeCoreExt.
#
# Without these, Enzyme differentiates through `pool_alloc`, whose allocation
# statistics use `Base.@atomic` on a global (`julia.atomicmodify`, a variadic
# intrinsic), and aborts with "number of arg operands != function parameters"
# in `CreateAugmentedPrimal`. Allocation is inactive: the shadow is a fresh,
# zeroed array of the same shape.

using GPUArrays: DataRef, unsafe_free!

function EnzymeRules.forward(config, ofn::Const{<:Type{CT}},
        ::Type{RT}, uval::EnzymeCore.Annotation{UndefInitializer}, args...) where {CT <: ROCArray, RT}
    primargs = ntuple(Val(length(args))) do i
        Base.@_inline_meta
        args[i].val
    end

    if EnzymeRules.needs_primal(config) && EnzymeRules.needs_shadow(config)
        if EnzymeRules.width(config) == 1
            shadow = ofn.val(uval.val, primargs...)::CT
            fill!(shadow, zero(eltype(shadow)))
            Duplicated(ofn.val(uval.val, primargs...), shadow)
        else
            tup = ntuple(Val(EnzymeRules.width(config))) do i
                Base.@_inline_meta
                local shadow = ofn.val(uval.val, primargs...)::CT
                fill!(shadow, zero(eltype(shadow)))
                shadow::CT
            end
            BatchDuplicated(ofn.val(uval.val, primargs...), tup)
        end
    elseif EnzymeRules.needs_shadow(config)
        if EnzymeRules.width(config) == 1
            shadow = ofn.val(uval.val, primargs...)::CT
            fill!(shadow, zero(eltype(shadow)))
            shadow::EnzymeRules.shadow_type(config, RT)
        else
            tup = ntuple(Val(EnzymeRules.width(config))) do i
                Base.@_inline_meta
                local shadow = ofn.val(uval.val, primargs...)::CT
                fill!(shadow, zero(eltype(shadow)))
                shadow::CT
            end
            tup::EnzymeRules.shadow_type(config, RT)
        end
    elseif EnzymeRules.needs_primal(config)
        ofn.val(uval.val, primargs...)
    else
        nothing
    end
end

@inline function _roc_check_const_dataref(config, uval::Const)
    if EnzymeRules.needs_shadow(config) && !EnzymeRules.runtime_activity(config)
        throw(ArgumentError("Cannot create an active `ROCArray` shadow from a constant `DataRef` without runtime activity"))
    end
    return nothing
end
@inline _roc_check_const_dataref(config, uval) = nothing

@inline function _roc_dataref_shadow_lane(config, uval::Const, i)
    return (EnzymeRules.needs_primal(config) || i > 1) ? copy(uval.val) : uval.val
end
@inline function _roc_dataref_shadow_lane(config, uval::Union{Duplicated, DuplicatedNoNeed}, i)
    need_p = EnzymeRules.needs_primal(config) && !(uval isa DuplicatedNoNeed)
    return (need_p && uval.dval === uval.val) ? copy(uval.dval) : uval.dval
end
@inline function _roc_dataref_shadow_lane(config, uval::Union{BatchDuplicated, BatchDuplicatedNoNeed}, i)
    dref = uval.dval[i]
    need_p = EnzymeRules.needs_primal(config) && !(uval isa BatchDuplicatedNoNeed)
    if need_p && dref === uval.val
        return copy(dref)
    end
    for j in 1:(i - 1)
        if uval.dval[j] === dref
            return copy(dref)
        end
    end
    return dref
end

@inline function _roc_dataref_in_shadows(config, uval::Const, ref)
    return EnzymeRules.needs_shadow(config) && uval.val === ref
end
@inline function _roc_dataref_in_shadows(config, uval::Union{Duplicated, DuplicatedNoNeed}, ref)
    return EnzymeRules.needs_shadow(config) && uval.dval === ref
end
@inline function _roc_dataref_in_shadows(config, uval::Union{BatchDuplicated, BatchDuplicatedNoNeed}, ref)
    return EnzymeRules.needs_shadow(config) && any(d -> d === ref, uval.dval)
end

@inline function _roc_release_unwrapped_datarefs!(config, uval)
    has_primal_ref = !(uval isa DuplicatedNoNeed || uval isa BatchDuplicatedNoNeed)
    need_p = EnzymeRules.needs_primal(config) && has_primal_ref
    if !EnzymeRules.needs_primal(config) && has_primal_ref &&
       !_roc_dataref_in_shadows(config, uval, uval.val)
        unsafe_free!(uval.val)
    end
    if !EnzymeRules.needs_shadow(config)
        if uval isa Duplicated || uval isa DuplicatedNoNeed
            (need_p && uval.dval === uval.val) ||
                unsafe_free!(uval.dval)
        elseif uval isa BatchDuplicated || uval isa BatchDuplicatedNoNeed
            for dref in uval.dval
                (need_p && dref === uval.val) ||
                    unsafe_free!(dref)
            end
        end
    end
    return nothing
end

function EnzymeRules.forward(config, ofn::Const{<:Type{CT}},
        ::Type{RT}, uval::EnzymeCore.Annotation{DR}, args...; kwargs...) where {CT <: ROCArray, DR <: DataRef, RT}
    _roc_check_const_dataref(config, uval)
    primargs = ntuple(Val(length(args))) do i
        Base.@_inline_meta
        args[i].val
    end

    res = if EnzymeRules.needs_primal(config) && EnzymeRules.needs_shadow(config)
        if EnzymeRules.width(config) == 1
            shadow = ofn.val(_roc_dataref_shadow_lane(config, uval, 1), primargs...; kwargs...)
            Duplicated(ofn.val(uval.val, primargs...; kwargs...), shadow)
        else
            tup = ntuple(Val(EnzymeRules.width(config))) do i
                Base.@_inline_meta
                ofn.val(_roc_dataref_shadow_lane(config, uval, i), primargs...; kwargs...)
            end
            BatchDuplicated(ofn.val(uval.val, primargs...; kwargs...), tup)
        end
    elseif EnzymeRules.needs_shadow(config)
        if EnzymeRules.width(config) == 1
            ofn.val(_roc_dataref_shadow_lane(config, uval, 1), primargs...; kwargs...)
        else
            ntuple(Val(EnzymeRules.width(config))) do i
                Base.@_inline_meta
                ofn.val(_roc_dataref_shadow_lane(config, uval, i), primargs...; kwargs...)
            end
        end
    elseif EnzymeRules.needs_primal(config)
        ofn.val(uval.val, primargs...; kwargs...)
    else
        nothing
    end
    _roc_release_unwrapped_datarefs!(config, uval)
    return res
end

function EnzymeRules.augmented_primal(config, ofn::Const{<:Type{CT}}, ::Type{RT},
        uval::EnzymeCore.Annotation{UndefInitializer}, args...) where {CT <: ROCArray, RT}
    primargs = ntuple(Val(length(args))) do i
        Base.@_inline_meta
        args[i].val
    end

    primal = if EnzymeRules.needs_primal(config)
        ofn.val(uval.val, primargs...)::CT
    else
        nothing
    end

    shadow = if EnzymeRules.needs_shadow(config)
        if EnzymeRules.width(config) == 1
            subshadow = ofn.val(uval.val, primargs...)::CT
            fill!(subshadow, zero(eltype(subshadow)))
            subshadow
        else
            ntuple(Val(EnzymeRules.width(config))) do i
                Base.@_inline_meta
                local subshadow = ofn.val(uval.val, primargs...)::CT
                fill!(subshadow, zero(eltype(subshadow)))
                subshadow
            end
        end
    else
        nothing
    end
    return EnzymeRules.AugmentedReturn{EnzymeRules.primal_type(config, RT), EnzymeRules.shadow_type(config, RT), Nothing}(primal, shadow, nothing)
end

function EnzymeRules.reverse(config, ofn::Const{<:Type{CT}}, ::Type{RT}, tape,
        A::EnzymeCore.Annotation{UndefInitializer}, args::Vararg{EnzymeCore.Annotation, N}) where {CT <: ROCArray, RT, N}
    ntuple(Val(N+1)) do i
        Base.@_inline_meta
        nothing
    end
end

function EnzymeRules.augmented_primal(config, ofn::Const{<:Type{CT}}, ::Type{RT},
        uval::EnzymeCore.Annotation{DR}, args...; kwargs...) where {CT <: ROCArray, DR <: DataRef, RT}
    _roc_check_const_dataref(config, uval)
    primargs = ntuple(Val(length(args))) do i
        Base.@_inline_meta
        args[i].val
    end

    primal = if EnzymeRules.needs_primal(config)
        ofn.val(uval.val, primargs...; kwargs...)
    else
        nothing
    end

    shadow = if EnzymeRules.needs_shadow(config)
        if EnzymeRules.width(config) == 1
            ofn.val(_roc_dataref_shadow_lane(config, uval, 1), primargs...; kwargs...)
        else
            ntuple(Val(EnzymeRules.width(config))) do i
                Base.@_inline_meta
                ofn.val(_roc_dataref_shadow_lane(config, uval, i), primargs...; kwargs...)
            end
        end
    else
        nothing
    end
    _roc_release_unwrapped_datarefs!(config, uval)
    return EnzymeRules.AugmentedReturn{EnzymeRules.primal_type(config, RT), EnzymeRules.shadow_type(config, RT), Nothing}(primal, shadow, nothing)
end

function EnzymeRules.reverse(config, ofn::Const{<:Type{CT}}, ::Type{RT}, tape,
        A::EnzymeCore.Annotation{DR}, args::Vararg{EnzymeCore.Annotation, N}; kwargs...) where {CT <: ROCArray, DR <: DataRef, RT, N}
    ntuple(Val(N+1)) do i
        Base.@_inline_meta
        nothing
    end
end

function EnzymeRules.noalias(::Type{CT}, ::UndefInitializer, args...) where {CT <: ROCArray}
    return nothing
end
