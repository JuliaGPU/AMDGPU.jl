@inline function retry_reclaim(f, retry_if)
  ret = f()
  if retry_if(ret)
      return alloc_or_retry!(f, retry_if; stream = stream())
  else
    return ret
  end
end

# outlined functionality to avoid GC frame allocation
@noinline function throw_api_error(res)
    if res == HIPTENSOR_STATUS_ALLOC_FAILED
        throw(OutOfGPUMemoryError())
    else
        throw(hipTENSORError(res))
    end
end

@inline function check(f)
    # only an allocation failure is worth retrying after reclaiming memory; the other
    # statuses are permanent and should be reported to the caller as-is
    retry_if(res) = res == HIPTENSOR_STATUS_ALLOC_FAILED
    res = retry_reclaim(f, retry_if)

    if res != HIPTENSOR_STATUS_SUCCESS
        throw_api_error(res)
    end
end
