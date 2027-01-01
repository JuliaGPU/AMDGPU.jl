function alloc_or_retry!(f::F, isfailed::P; stream::HIP.HIPStream) where {F,P}
    res = f()
    isfailed(res) || return res

    phase = 1
    while true
        if phase == 1
            HIP.synchronize(stream)
        elseif phase == 2
            HIP.device_synchronize()
        elseif phase == 3
            GC.gc(false)
            AMDGPU.drain_retired()
            HIP.device_synchronize()
        elseif phase == 4
            GC.gc(true)
            AMDGPU.drain_retired()
            HIP.device_synchronize()
        elseif phase == 5
            HIP.trim(HIP.memory_pool(stream.device))
        elseif phase == 6
            AMDGPU.purge_reclaimables!()
            # what was purged may have been returned to the pool, or freed on a stream
            AMDGPU.drain_retired()
            HIP.device_synchronize()
            HIP.trim(HIP.memory_pool(stream.device))
        else
            break
        end
        phase += 1

        res = f()
        isfailed(res) || break
    end

    if isfailed(res)
        pool = HIP.memory_pool(stream.device)
        hard_limit = AMDGPU.hard_memory_limit()
        limit_str = hard_limit == typemax(UInt64) ?
            "none" : Base.format_bytes(hard_limit)

        error("""
        Failed to successfully execute function and free resources for it.
        Reporting current memory usage:
        - HIP pool used: $(Base.format_bytes(HIP.used_memory(pool))).
        - HIP pool reserved: $(Base.format_bytes(HIP.reserved_memory(pool))).
        - Hard memory limit: $limit_str.
        """)
    end
    return res
end
