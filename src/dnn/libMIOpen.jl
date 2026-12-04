using CEnum: CEnum, @cenum

struct miopenHandle
end

const miopenHandle_t = Ptr{miopenHandle}

@cenum miopenStatus_t::UInt32 begin
    miopenStatusSuccess = 0
    miopenStatusNotInitialized = 1
    miopenStatusInvalidValue = 2
    miopenStatusBadParm = 3
    miopenStatusAllocFailed = 4
    miopenStatusInternalError = 5
    miopenStatusNotImplemented = 6
    miopenStatusUnknownError = 7
    miopenStatusUnsupportedOp = 8
    miopenStatusGpuOperationsSkipped = 9
    miopenStatusVersionMismatch = 10
end

@cenum miopenMathType_t::UInt32 begin
    miopenMathDefault = 0
    miopenMathPedantic = 1
end

function miopenGetErrorString(error)
    @check @ccall(libMIOpen.miopenGetErrorString(error::miopenStatus_t)::Ptr{Cchar})
end

# typedef void * ( * miopenAllocatorFunction ) ( void * context , size_t sizeBytes )
const miopenAllocatorFunction = Ptr{Cvoid}

# typedef void ( * miopenDeallocatorFunction ) ( void * context , void * memory )
const miopenDeallocatorFunction = Ptr{Cvoid}

function miopenGetVersion(major, minor, patch)
    @check @ccall(libMIOpen.miopenGetVersion(major::Ptr{Csize_t}, minor::Ptr{Csize_t},
                                             patch::Ptr{Csize_t})::miopenStatus_t)
end

function miopenCreate(handle)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreate(handle::Ptr{miopenHandle_t})::miopenStatus_t)
end

function miopenCreateWithStream(handle, stream)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreateWithStream(handle::Ptr{miopenHandle_t},
                                                   stream::miopenAcceleratorQueue_t)::miopenStatus_t)
end

function miopenDestroy(handle)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenDestroy(handle::miopenHandle_t)::miopenStatus_t)
end

function miopenSetStream(handle, streamID)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetStream(handle::miopenHandle_t,
                                            streamID::miopenAcceleratorQueue_t)::miopenStatus_t)
end

function miopenGetStream(handle, streamID)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetStream(handle::miopenHandle_t,
                                            streamID::Ptr{miopenAcceleratorQueue_t})::miopenStatus_t)
end

function miopenSetAllocator(handle, allocator, deallocator, allocatorContext)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetAllocator(handle::miopenHandle_t,
                                               allocator::miopenAllocatorFunction,
                                               deallocator::miopenDeallocatorFunction,
                                               allocatorContext::Ptr{Cvoid})::miopenStatus_t)
end

function miopenGetKernelTime(handle, time)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetKernelTime(handle::miopenHandle_t,
                                                time::Ptr{Cfloat})::miopenStatus_t)
end

function miopenEnableProfiling(handle, enable)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenEnableProfiling(handle::miopenHandle_t,
                                                  enable::Bool)::miopenStatus_t)
end

struct miopenFusionOpDescriptor
end

const miopenFusionOpDescriptor_t = Ptr{miopenFusionOpDescriptor}

struct miopenTensorDescriptor
end

const miopenTensorDescriptor_t = Ptr{miopenTensorDescriptor}

struct miopenSeqTensorDescriptor
end

const miopenSeqTensorDescriptor_t = Ptr{miopenSeqTensorDescriptor}

struct miopenConvolutionDescriptor
end

const miopenConvolutionDescriptor_t = Ptr{miopenConvolutionDescriptor}

struct miopenPoolingDescriptor
end

const miopenPoolingDescriptor_t = Ptr{miopenPoolingDescriptor}

struct miopenLRNDescriptor
end

const miopenLRNDescriptor_t = Ptr{miopenLRNDescriptor}

struct miopenActivationDescriptor
end

const miopenActivationDescriptor_t = Ptr{miopenActivationDescriptor}

struct miopenRNNDescriptor
end

const miopenRNNDescriptor_t = Ptr{miopenRNNDescriptor}

struct miopenCTCLossDescriptor
end

const miopenCTCLossDescriptor_t = Ptr{miopenCTCLossDescriptor}

struct miopenDropoutDescriptor
end

const miopenDropoutDescriptor_t = Ptr{miopenDropoutDescriptor}

struct miopenReduceTensorDescriptor
end

const miopenReduceTensorDescriptor_t = Ptr{miopenReduceTensorDescriptor}

struct miopenMhaDescriptor
end

const miopenMhaDescriptor_t = Ptr{miopenMhaDescriptor}

struct miopenSoftmaxDescriptor
end

const miopenSoftmaxDescriptor_t = Ptr{miopenSoftmaxDescriptor}

@cenum miopenDataType_t::UInt32 begin
    miopenHalf = 0
    miopenFloat = 1
    miopenInt32 = 2
    miopenInt8 = 3
    miopenBFloat16 = 5
    miopenDouble = 6
    miopenFloat8_fnuz = 7
    miopenBFloat8_fnuz = 8
    miopenInt64 = 9
end

@cenum miopenTensorLayout_t::UInt32 begin
    miopenTensorNCHW = 0
    miopenTensorNHWC = 1
    miopenTensorCHWN = 2
    miopenTensorNCHWc4 = 3
    miopenTensorNCHWc8 = 4
    miopenTensorCHWNc4 = 5
    miopenTensorCHWNc8 = 6
    miopenTensorNCDHW = 7
    miopenTensorNDHWC = 8
end

@cenum miopenIndexType_t::UInt32 begin
    miopenIndexUint8 = 0
    miopenIndexUint16 = 1
    miopenIndexUint32 = 2
    miopenIndexUint64 = 3
end

@cenum miopenTensorOp_t::UInt32 begin
    miopenTensorOpAdd = 0
    miopenTensorOpMul = 1
    miopenTensorOpMin = 2
    miopenTensorOpMax = 3
end

@cenum miopenConvolutionMode_t::UInt32 begin
    miopenConvolution = 0
    miopenTranspose = 1
    miopenGroupConv = 2
    miopenDepthwise = 3
end

@cenum miopenPaddingMode_t::UInt32 begin
    miopenPaddingDefault = 0
    miopenPaddingSame = 1
    miopenPaddingValid = 2
end

@cenum miopenPoolingMode_t::UInt32 begin
    miopenPoolingMax = 0
    miopenPoolingAverage = 1
    miopenPoolingAverageInclusive = 2
end

@cenum miopenPoolingWorkspaceIndexMode_t::UInt32 begin
    miopenPoolingWorkspaceIndexMask = 0
    miopenPoolingWorkspaceIndexImage = 1
end

@cenum miopenLRNMode_t::UInt32 begin
    miopenLRNWithinChannel = 0
    miopenLRNCrossChannel = 1
end

@cenum miopenBatchNormMode_t::UInt32 begin
    miopenBNPerActivation = 0
    miopenBNSpatial = 1
end

@cenum miopenActivationMode_t::UInt32 begin
    miopenActivationPASTHRU = 0
    miopenActivationLOGISTIC = 1
    miopenActivationTANH = 2
    miopenActivationRELU = 3
    miopenActivationSOFTRELU = 4
    miopenActivationABS = 5
    miopenActivationPOWER = 6
    miopenActivationCLIPPEDRELU = 7
    miopenActivationLEAKYRELU = 8
    miopenActivationELU = 9
    miopenActivationCLAMP = 10
end

@cenum miopenSoftmaxAlgorithm_t::UInt32 begin
    MIOPEN_SOFTMAX_FAST = 0
    MIOPEN_SOFTMAX_ACCURATE = 1
    MIOPEN_SOFTMAX_LOG = 2
end

@cenum miopenSoftmaxMode_t::UInt32 begin
    MIOPEN_SOFTMAX_MODE_INSTANCE = 0
    MIOPEN_SOFTMAX_MODE_CHANNEL = 1
end

@cenum miopenReduceTensorOp_t::UInt32 begin
    MIOPEN_REDUCE_TENSOR_ADD = 0
    MIOPEN_REDUCE_TENSOR_MUL = 1
    MIOPEN_REDUCE_TENSOR_MIN = 2
    MIOPEN_REDUCE_TENSOR_MAX = 3
    MIOPEN_REDUCE_TENSOR_AMAX = 4
    MIOPEN_REDUCE_TENSOR_AVG = 5
    MIOPEN_REDUCE_TENSOR_NORM1 = 6
    MIOPEN_REDUCE_TENSOR_NORM2 = 7
end

@cenum miopenNanPropagation_t::UInt32 begin
    MIOPEN_NOT_PROPAGATE_NAN = 0
    MIOPEN_PROPAGATE_NAN = 1
end

@cenum miopenReduceTensorIndices_t::UInt32 begin
    MIOPEN_REDUCE_TENSOR_NO_INDICES = 0
    MIOPEN_REDUCE_TENSOR_FLATTENED_INDICES = 1
end

@cenum miopenIndicesType_t::UInt32 begin
    MIOPEN_32BIT_INDICES = 0
    MIOPEN_64BIT_INDICES = 1
    MIOPEN_16BIT_INDICES = 2
    MIOPEN_8BIT_INDICES = 3
end

@cenum miopenConvolutionAttrib_t::UInt32 begin
    MIOPEN_CONVOLUTION_ATTRIB_FP16_ALT_IMPL = 0
    MIOPEN_CONVOLUTION_ATTRIB_DETERMINISTIC = 1
    MIOPEN_CONVOLUTION_ATTRIB_MATH_TYPE = 3
end

@cenum miopenConvolutionFindMode_t::UInt32 begin
    miopenConvolutionFindModeNormal = 1
    miopenConvolutionFindModeFast = 2
    miopenConvolutionFindModeHybrid = 3
    miopenConvolutionFindModeDynamicHybrid = 5
    miopenConvolutionFindModeTrustVerify = 6
    miopenConvolutionFindModeTrustVerifyFull = 7
    miopenConvolutionFindModeDefault = 5
end

function miopenCreateTensorDescriptor(tensorDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreateTensorDescriptor(tensorDesc::Ptr{miopenTensorDescriptor_t})::miopenStatus_t)
end

function miopenSet4dTensorDescriptor(tensorDesc, dataType, n, c, h, w)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSet4dTensorDescriptor(tensorDesc::miopenTensorDescriptor_t,
                                                        dataType::miopenDataType_t, n::Cint,
                                                        c::Cint, h::Cint,
                                                        w::Cint)::miopenStatus_t)
end

function miopenSetNdTensorDescriptorWithLayout(tensorDesc, dataType, tensorLayout, lens,
                                               num_lens)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetNdTensorDescriptorWithLayout(tensorDesc::miopenTensorDescriptor_t,
                                                                  dataType::miopenDataType_t,
                                                                  tensorLayout::miopenTensorLayout_t,
                                                                  lens::Ptr{Cint},
                                                                  num_lens::Cint)::miopenStatus_t)
end

function miopenSet4dTensorDescriptorEx(tensorDesc, dataType, n, c, h, w, nStride, cStride,
                                       hStride, wStride)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSet4dTensorDescriptorEx(tensorDesc::miopenTensorDescriptor_t,
                                                          dataType::miopenDataType_t,
                                                          n::Cint, c::Cint, h::Cint,
                                                          w::Cint, nStride::Cint,
                                                          cStride::Cint, hStride::Cint,
                                                          wStride::Cint)::miopenStatus_t)
end

function miopenGet4dTensorDescriptor(tensorDesc, dataType, n, c, h, w, nStride, cStride,
                                     hStride, wStride)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGet4dTensorDescriptor(tensorDesc::miopenTensorDescriptor_t,
                                                        dataType::Ptr{miopenDataType_t},
                                                        n::Ptr{Cint}, c::Ptr{Cint},
                                                        h::Ptr{Cint}, w::Ptr{Cint},
                                                        nStride::Ptr{Cint},
                                                        cStride::Ptr{Cint},
                                                        hStride::Ptr{Cint},
                                                        wStride::Ptr{Cint})::miopenStatus_t)
end

function miopenSetTensorDescriptor(tensorDesc, dataType, nbDims, dimsA, stridesA)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetTensorDescriptor(tensorDesc::miopenTensorDescriptor_t,
                                                      dataType::miopenDataType_t,
                                                      nbDims::Cint, dimsA::Ptr{Cint},
                                                      stridesA::Ptr{Cint})::miopenStatus_t)
end

function miopenGetTensorDescriptorSize(tensorDesc, size)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetTensorDescriptorSize(tensorDesc::miopenTensorDescriptor_t,
                                                          size::Ptr{Cint})::miopenStatus_t)
end

function miopenGetTensorDescriptor(tensorDesc, dataType, dimsA, stridesA)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetTensorDescriptor(tensorDesc::miopenTensorDescriptor_t,
                                                      dataType::Ptr{miopenDataType_t},
                                                      dimsA::Ptr{Cint},
                                                      stridesA::Ptr{Cint})::miopenStatus_t)
end

function miopenDestroyTensorDescriptor(tensorDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenDestroyTensorDescriptor(tensorDesc::miopenTensorDescriptor_t)::miopenStatus_t)
end

function miopenCreateSeqTensorDescriptor(tensorDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreateSeqTensorDescriptor(tensorDesc::Ptr{miopenSeqTensorDescriptor_t})::miopenStatus_t)
end

function miopenDestroySeqTensorDescriptor(tensorDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenDestroySeqTensorDescriptor(tensorDesc::miopenSeqTensorDescriptor_t)::miopenStatus_t)
end

function miopenOpTensor(handle, tensorOp, alpha1, aDesc, A, alpha2, bDesc, B, beta, cDesc,
                        C)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenOpTensor(handle::miopenHandle_t,
                                           tensorOp::miopenTensorOp_t, alpha1::Ptr{Cvoid},
                                           aDesc::miopenTensorDescriptor_t,
                                           A::ROCPtr{Cvoid}, alpha2::Ptr{Cvoid},
                                           bDesc::miopenTensorDescriptor_t,
                                           B::ROCPtr{Cvoid}, beta::Ptr{Cvoid},
                                           cDesc::miopenTensorDescriptor_t,
                                           C::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenSetTensor(handle, yDesc, y, alpha)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetTensor(handle::miopenHandle_t,
                                            yDesc::miopenTensorDescriptor_t,
                                            y::ROCPtr{Cvoid},
                                            alpha::Ptr{Cvoid})::miopenStatus_t)
end

function miopenScaleTensor(handle, yDesc, y, alpha)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenScaleTensor(handle::miopenHandle_t,
                                              yDesc::miopenTensorDescriptor_t,
                                              y::ROCPtr{Cvoid},
                                              alpha::Ptr{Cvoid})::miopenStatus_t)
end

function miopenGetTensorNumBytes(tensorDesc, numBytes)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetTensorNumBytes(tensorDesc::miopenTensorDescriptor_t,
                                                    numBytes::Ptr{Csize_t})::miopenStatus_t)
end

function miopenTransformTensor(handle, alpha, xDesc, x, beta, yDesc, y)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenTransformTensor(handle::miopenHandle_t, alpha::Ptr{Cvoid},
                                                  xDesc::miopenTensorDescriptor_t,
                                                  x::ROCPtr{Cvoid}, beta::Ptr{Cvoid},
                                                  yDesc::miopenTensorDescriptor_t,
                                                  y::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenCreateConvolutionDescriptor(convDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreateConvolutionDescriptor(convDesc::Ptr{miopenConvolutionDescriptor_t})::miopenStatus_t)
end

function miopenInitConvolutionDescriptor(convDesc, c_mode, pad_h, pad_w, stride_h, stride_w,
                                         dilation_h, dilation_w)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenInitConvolutionDescriptor(convDesc::miopenConvolutionDescriptor_t,
                                                            c_mode::miopenConvolutionMode_t,
                                                            pad_h::Cint, pad_w::Cint,
                                                            stride_h::Cint, stride_w::Cint,
                                                            dilation_h::Cint,
                                                            dilation_w::Cint)::miopenStatus_t)
end

function miopenInitConvolutionNdDescriptor(convDesc, spatialDim, padA, strideA, dilationA,
                                           c_mode)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenInitConvolutionNdDescriptor(convDesc::miopenConvolutionDescriptor_t,
                                                              spatialDim::Cint,
                                                              padA::Ptr{Cint},
                                                              strideA::Ptr{Cint},
                                                              dilationA::Ptr{Cint},
                                                              c_mode::miopenConvolutionMode_t)::miopenStatus_t)
end

function miopenGetConvolutionSpatialDim(convDesc, spatialDim)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetConvolutionSpatialDim(convDesc::miopenConvolutionDescriptor_t,
                                                           spatialDim::Ptr{Cint})::miopenStatus_t)
end

function miopenGetConvolutionDescriptor(convDesc, c_mode, pad_h, pad_w, stride_h, stride_w,
                                        dilation_h, dilation_w)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetConvolutionDescriptor(convDesc::miopenConvolutionDescriptor_t,
                                                           c_mode::Ptr{miopenConvolutionMode_t},
                                                           pad_h::Ptr{Cint},
                                                           pad_w::Ptr{Cint},
                                                           stride_h::Ptr{Cint},
                                                           stride_w::Ptr{Cint},
                                                           dilation_h::Ptr{Cint},
                                                           dilation_w::Ptr{Cint})::miopenStatus_t)
end

function miopenGetConvolutionNdDescriptor(convDesc, requestedSpatialDim, spatialDim, padA,
                                          strideA, dilationA, c_mode)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetConvolutionNdDescriptor(convDesc::miopenConvolutionDescriptor_t,
                                                             requestedSpatialDim::Cint,
                                                             spatialDim::Ptr{Cint},
                                                             padA::Ptr{Cint},
                                                             strideA::Ptr{Cint},
                                                             dilationA::Ptr{Cint},
                                                             c_mode::Ptr{miopenConvolutionMode_t})::miopenStatus_t)
end

function miopenGetConvolutionGroupCount(convDesc, groupCount)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetConvolutionGroupCount(convDesc::miopenConvolutionDescriptor_t,
                                                           groupCount::Ptr{Cint})::miopenStatus_t)
end

function miopenSetConvolutionGroupCount(convDesc, groupCount)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetConvolutionGroupCount(convDesc::miopenConvolutionDescriptor_t,
                                                           groupCount::Cint)::miopenStatus_t)
end

function miopenSetTransposeConvOutputPadding(convDesc, adj_h, adj_w)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetTransposeConvOutputPadding(convDesc::miopenConvolutionDescriptor_t,
                                                                adj_h::Cint,
                                                                adj_w::Cint)::miopenStatus_t)
end

function miopenSetTransposeConvNdOutputPadding(convDesc, spatialDim, adjA)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetTransposeConvNdOutputPadding(convDesc::miopenConvolutionDescriptor_t,
                                                                  spatialDim::Cint,
                                                                  adjA::Ptr{Cint})::miopenStatus_t)
end

function miopenGetConvolutionForwardOutputDim(convDesc, inputTensorDesc, filterDesc, n, c,
                                              h, w)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetConvolutionForwardOutputDim(convDesc::miopenConvolutionDescriptor_t,
                                                                 inputTensorDesc::miopenTensorDescriptor_t,
                                                                 filterDesc::miopenTensorDescriptor_t,
                                                                 n::Ptr{Cint}, c::Ptr{Cint},
                                                                 h::Ptr{Cint},
                                                                 w::Ptr{Cint})::miopenStatus_t)
end

function miopenGetConvolutionNdForwardOutputDim(convDesc, inputTensorDesc, filterDesc, nDim,
                                                outputTensorDimA)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetConvolutionNdForwardOutputDim(convDesc::miopenConvolutionDescriptor_t,
                                                                   inputTensorDesc::miopenTensorDescriptor_t,
                                                                   filterDesc::miopenTensorDescriptor_t,
                                                                   nDim::Ptr{Cint},
                                                                   outputTensorDimA::Ptr{Cint})::miopenStatus_t)
end

function miopenDestroyConvolutionDescriptor(convDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenDestroyConvolutionDescriptor(convDesc::miopenConvolutionDescriptor_t)::miopenStatus_t)
end

function miopenSetConvolutionAttribute(convDesc, attr, value)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetConvolutionAttribute(convDesc::miopenConvolutionDescriptor_t,
                                                          attr::miopenConvolutionAttrib_t,
                                                          value::Cint)::miopenStatus_t)
end

function miopenGetConvolutionAttribute(convDesc, attr, value)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetConvolutionAttribute(convDesc::miopenConvolutionDescriptor_t,
                                                          attr::miopenConvolutionAttrib_t,
                                                          value::Ptr{Cint})::miopenStatus_t)
end

function miopenSetConvolutionFindMode(convDesc, findMode)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetConvolutionFindMode(convDesc::miopenConvolutionDescriptor_t,
                                                         findMode::miopenConvolutionFindMode_t)::miopenStatus_t)
end

function miopenGetConvolutionFindMode(convDesc, findMode)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetConvolutionFindMode(convDesc::miopenConvolutionDescriptor_t,
                                                         findMode::Ptr{miopenConvolutionFindMode_t})::miopenStatus_t)
end

@cenum miopenConvFwdAlgorithm_t::UInt32 begin
    miopenConvolutionFwdAlgoGEMM = 0
    miopenConvolutionFwdAlgoDirect = 1
    miopenConvolutionFwdAlgoFFT = 2
    miopenConvolutionFwdAlgoWinograd = 3
    miopenConvolutionFwdAlgoImplicitGEMM = 5
end

@cenum miopenConvBwdWeightsAlgorithm_t::UInt32 begin
    miopenConvolutionBwdWeightsAlgoGEMM = 0
    miopenConvolutionBwdWeightsAlgoDirect = 1
    miopenConvolutionBwdWeightsAlgoWinograd = 3
    miopenConvolutionBwdWeightsAlgoImplicitGEMM = 5
end

@cenum miopenConvBwdDataAlgorithm_t::UInt32 begin
    miopenConvolutionBwdDataAlgoGEMM = 0
    miopenConvolutionBwdDataAlgoDirect = 1
    miopenConvolutionBwdDataAlgoFFT = 2
    miopenConvolutionBwdDataAlgoWinograd = 3
    miopenTransposeBwdDataAlgoGEMM = 4
    miopenConvolutionBwdDataAlgoImplicitGEMM = 5
end

@cenum miopenConvAlgorithm_t::UInt32 begin
    miopenConvolutionAlgoGEMM = 0
    miopenConvolutionAlgoDirect = 1
    miopenConvolutionAlgoFFT = 2
    miopenConvolutionAlgoWinograd = 3
    miopenConvolutionAlgoImplicitGEMM = 5
end

struct miopenConvAlgoPerf_t
    data::NTuple{16,UInt8}
end

function Base.getproperty(x::Ptr{miopenConvAlgoPerf_t}, f::Symbol)
    f === :fwd_algo && return Ptr{miopenConvFwdAlgorithm_t}(x + 0)
    f === :bwd_weights_algo && return Ptr{miopenConvBwdWeightsAlgorithm_t}(x + 0)
    f === :bwd_data_algo && return Ptr{miopenConvBwdDataAlgorithm_t}(x + 0)
    f === :time && return Ptr{Cfloat}(x + 4)
    f === :memory && return Ptr{Csize_t}(x + 8)
    return getfield(x, f)
end

function Base.getproperty(x::miopenConvAlgoPerf_t, f::Symbol)
    r = Ref{miopenConvAlgoPerf_t}(x)
    ptr = Base.unsafe_convert(Ptr{miopenConvAlgoPerf_t}, r)
    fptr = getproperty(ptr, f)
    GC.@preserve r unsafe_load(fptr)
end

function Base.setproperty!(x::Ptr{miopenConvAlgoPerf_t}, f::Symbol, v)
    return unsafe_store!(getproperty(x, f), v)
end

function Base.propertynames(x::miopenConvAlgoPerf_t, private::Bool=false)
    return (:fwd_algo, :bwd_weights_algo, :bwd_data_algo, :time, :memory,
            if private
                fieldnames(typeof(x))
            else
                ()
            end...)
end

struct miopenConvSolution_t
    time::Cfloat
    workspace_size::Csize_t
    solution_id::UInt64
    algorithm::miopenConvAlgorithm_t
end

function miopenConvolutionForwardGetSolutionCount(handle, wDesc, xDesc, convDesc, yDesc,
                                                  solutionCount)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenConvolutionForwardGetSolutionCount(handle::miopenHandle_t,
                                                                     wDesc::miopenTensorDescriptor_t,
                                                                     xDesc::miopenTensorDescriptor_t,
                                                                     convDesc::miopenConvolutionDescriptor_t,
                                                                     yDesc::miopenTensorDescriptor_t,
                                                                     solutionCount::Ptr{Csize_t})::miopenStatus_t)
end

function miopenConvolutionForwardGetSolution(handle, wDesc, xDesc, convDesc, yDesc,
                                             maxSolutionCount, solutionCount, solutions)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenConvolutionForwardGetSolution(handle::miopenHandle_t,
                                                                wDesc::miopenTensorDescriptor_t,
                                                                xDesc::miopenTensorDescriptor_t,
                                                                convDesc::miopenConvolutionDescriptor_t,
                                                                yDesc::miopenTensorDescriptor_t,
                                                                maxSolutionCount::Csize_t,
                                                                solutionCount::Ptr{Csize_t},
                                                                solutions::Ptr{miopenConvSolution_t})::miopenStatus_t)
end

function miopenConvolutionForwardGetSolutionWorkspaceSize(handle, wDesc, xDesc, convDesc,
                                                          yDesc, solution_id, workSpaceSize)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenConvolutionForwardGetSolutionWorkspaceSize(handle::miopenHandle_t,
                                                                             wDesc::miopenTensorDescriptor_t,
                                                                             xDesc::miopenTensorDescriptor_t,
                                                                             convDesc::miopenConvolutionDescriptor_t,
                                                                             yDesc::miopenTensorDescriptor_t,
                                                                             solution_id::UInt64,
                                                                             workSpaceSize::Ptr{Csize_t})::miopenStatus_t)
end

function miopenConvolutionForwardCompileSolution(handle, wDesc, xDesc, convDesc, yDesc,
                                                 solution_id)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenConvolutionForwardCompileSolution(handle::miopenHandle_t,
                                                                    wDesc::miopenTensorDescriptor_t,
                                                                    xDesc::miopenTensorDescriptor_t,
                                                                    convDesc::miopenConvolutionDescriptor_t,
                                                                    yDesc::miopenTensorDescriptor_t,
                                                                    solution_id::UInt64)::miopenStatus_t)
end

function miopenConvolutionForwardImmediate(handle, wDesc, w, xDesc, x, convDesc, yDesc, y,
                                           workSpace, workSpaceSize, solution_id)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenConvolutionForwardImmediate(handle::miopenHandle_t,
                                                              wDesc::miopenTensorDescriptor_t,
                                                              w::ROCPtr{Cvoid},
                                                              xDesc::miopenTensorDescriptor_t,
                                                              x::ROCPtr{Cvoid},
                                                              convDesc::miopenConvolutionDescriptor_t,
                                                              yDesc::miopenTensorDescriptor_t,
                                                              y::ROCPtr{Cvoid},
                                                              workSpace::ROCPtr{Cvoid},
                                                              workSpaceSize::Csize_t,
                                                              solution_id::UInt64)::miopenStatus_t)
end

function miopenConvolutionBackwardDataGetSolutionCount(handle, dyDesc, wDesc, convDesc,
                                                       dxDesc, solutionCount)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenConvolutionBackwardDataGetSolutionCount(handle::miopenHandle_t,
                                                                          dyDesc::miopenTensorDescriptor_t,
                                                                          wDesc::miopenTensorDescriptor_t,
                                                                          convDesc::miopenConvolutionDescriptor_t,
                                                                          dxDesc::miopenTensorDescriptor_t,
                                                                          solutionCount::Ptr{Csize_t})::miopenStatus_t)
end

function miopenConvolutionBackwardDataGetSolution(handle, dyDesc, wDesc, convDesc, dxDesc,
                                                  maxSolutionCount, solutionCount,
                                                  solutions)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenConvolutionBackwardDataGetSolution(handle::miopenHandle_t,
                                                                     dyDesc::miopenTensorDescriptor_t,
                                                                     wDesc::miopenTensorDescriptor_t,
                                                                     convDesc::miopenConvolutionDescriptor_t,
                                                                     dxDesc::miopenTensorDescriptor_t,
                                                                     maxSolutionCount::Csize_t,
                                                                     solutionCount::Ptr{Csize_t},
                                                                     solutions::Ptr{miopenConvSolution_t})::miopenStatus_t)
end

function miopenConvolutionBackwardDataGetSolutionWorkspaceSize(handle, dyDesc, wDesc,
                                                               convDesc, dxDesc,
                                                               solution_id, workSpaceSize)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenConvolutionBackwardDataGetSolutionWorkspaceSize(handle::miopenHandle_t,
                                                                                  dyDesc::miopenTensorDescriptor_t,
                                                                                  wDesc::miopenTensorDescriptor_t,
                                                                                  convDesc::miopenConvolutionDescriptor_t,
                                                                                  dxDesc::miopenTensorDescriptor_t,
                                                                                  solution_id::UInt64,
                                                                                  workSpaceSize::Ptr{Csize_t})::miopenStatus_t)
end

function miopenConvolutionBackwardDataCompileSolution(handle, dyDesc, wDesc, convDesc,
                                                      dxDesc, solution_id)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenConvolutionBackwardDataCompileSolution(handle::miopenHandle_t,
                                                                         dyDesc::miopenTensorDescriptor_t,
                                                                         wDesc::miopenTensorDescriptor_t,
                                                                         convDesc::miopenConvolutionDescriptor_t,
                                                                         dxDesc::miopenTensorDescriptor_t,
                                                                         solution_id::UInt64)::miopenStatus_t)
end

function miopenConvolutionBackwardDataImmediate(handle, dyDesc, dy, wDesc, w, convDesc,
                                                dxDesc, dx, workSpace, workSpaceSize,
                                                solution_id)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenConvolutionBackwardDataImmediate(handle::miopenHandle_t,
                                                                   dyDesc::miopenTensorDescriptor_t,
                                                                   dy::ROCPtr{Cvoid},
                                                                   wDesc::miopenTensorDescriptor_t,
                                                                   w::ROCPtr{Cvoid},
                                                                   convDesc::miopenConvolutionDescriptor_t,
                                                                   dxDesc::miopenTensorDescriptor_t,
                                                                   dx::ROCPtr{Cvoid},
                                                                   workSpace::ROCPtr{Cvoid},
                                                                   workSpaceSize::Csize_t,
                                                                   solution_id::UInt64)::miopenStatus_t)
end

function miopenConvolutionBackwardWeightsGetSolutionCount(handle, dyDesc, xDesc, convDesc,
                                                          dwDesc, solutionCount)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenConvolutionBackwardWeightsGetSolutionCount(handle::miopenHandle_t,
                                                                             dyDesc::miopenTensorDescriptor_t,
                                                                             xDesc::miopenTensorDescriptor_t,
                                                                             convDesc::miopenConvolutionDescriptor_t,
                                                                             dwDesc::miopenTensorDescriptor_t,
                                                                             solutionCount::Ptr{Csize_t})::miopenStatus_t)
end

function miopenConvolutionBackwardWeightsGetSolution(handle, dyDesc, xDesc, convDesc,
                                                     dwDesc, maxSolutionCount,
                                                     solutionCount, solutions)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenConvolutionBackwardWeightsGetSolution(handle::miopenHandle_t,
                                                                        dyDesc::miopenTensorDescriptor_t,
                                                                        xDesc::miopenTensorDescriptor_t,
                                                                        convDesc::miopenConvolutionDescriptor_t,
                                                                        dwDesc::miopenTensorDescriptor_t,
                                                                        maxSolutionCount::Csize_t,
                                                                        solutionCount::Ptr{Csize_t},
                                                                        solutions::Ptr{miopenConvSolution_t})::miopenStatus_t)
end

function miopenConvolutionBackwardWeightsGetSolutionWorkspaceSize(handle, dyDesc, xDesc,
                                                                  convDesc, dwDesc,
                                                                  solution_id,
                                                                  workSpaceSize)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenConvolutionBackwardWeightsGetSolutionWorkspaceSize(handle::miopenHandle_t,
                                                                                     dyDesc::miopenTensorDescriptor_t,
                                                                                     xDesc::miopenTensorDescriptor_t,
                                                                                     convDesc::miopenConvolutionDescriptor_t,
                                                                                     dwDesc::miopenTensorDescriptor_t,
                                                                                     solution_id::UInt64,
                                                                                     workSpaceSize::Ptr{Csize_t})::miopenStatus_t)
end

function miopenConvolutionBackwardWeightsCompileSolution(handle, dyDesc, xDesc, convDesc,
                                                         dwDesc, solution_id)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenConvolutionBackwardWeightsCompileSolution(handle::miopenHandle_t,
                                                                            dyDesc::miopenTensorDescriptor_t,
                                                                            xDesc::miopenTensorDescriptor_t,
                                                                            convDesc::miopenConvolutionDescriptor_t,
                                                                            dwDesc::miopenTensorDescriptor_t,
                                                                            solution_id::UInt64)::miopenStatus_t)
end

function miopenConvolutionBackwardWeightsImmediate(handle, dyDesc, dy, xDesc, x, convDesc,
                                                   dwDesc, dw, workSpace, workSpaceSize,
                                                   solution_id)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenConvolutionBackwardWeightsImmediate(handle::miopenHandle_t,
                                                                      dyDesc::miopenTensorDescriptor_t,
                                                                      dy::ROCPtr{Cvoid},
                                                                      xDesc::miopenTensorDescriptor_t,
                                                                      x::ROCPtr{Cvoid},
                                                                      convDesc::miopenConvolutionDescriptor_t,
                                                                      dwDesc::miopenTensorDescriptor_t,
                                                                      dw::ROCPtr{Cvoid},
                                                                      workSpace::ROCPtr{Cvoid},
                                                                      workSpaceSize::Csize_t,
                                                                      solution_id::UInt64)::miopenStatus_t)
end

function miopenConvolutionForwardGetWorkSpaceSize(handle, wDesc, xDesc, convDesc, yDesc,
                                                  workSpaceSize)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenConvolutionForwardGetWorkSpaceSize(handle::miopenHandle_t,
                                                                     wDesc::miopenTensorDescriptor_t,
                                                                     xDesc::miopenTensorDescriptor_t,
                                                                     convDesc::miopenConvolutionDescriptor_t,
                                                                     yDesc::miopenTensorDescriptor_t,
                                                                     workSpaceSize::Ptr{Csize_t})::miopenStatus_t)
end

function miopenFindConvolutionForwardAlgorithm(handle, xDesc, x, wDesc, w, convDesc, yDesc,
                                               y, requestAlgoCount, returnedAlgoCount,
                                               perfResults, workSpace, workSpaceSize,
                                               exhaustiveSearch)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenFindConvolutionForwardAlgorithm(handle::miopenHandle_t,
                                                                  xDesc::miopenTensorDescriptor_t,
                                                                  x::ROCPtr{Cvoid},
                                                                  wDesc::miopenTensorDescriptor_t,
                                                                  w::ROCPtr{Cvoid},
                                                                  convDesc::miopenConvolutionDescriptor_t,
                                                                  yDesc::miopenTensorDescriptor_t,
                                                                  y::ROCPtr{Cvoid},
                                                                  requestAlgoCount::Cint,
                                                                  returnedAlgoCount::Ptr{Cint},
                                                                  perfResults::Ptr{miopenConvAlgoPerf_t},
                                                                  workSpace::ROCPtr{Cvoid},
                                                                  workSpaceSize::Csize_t,
                                                                  exhaustiveSearch::Bool)::miopenStatus_t)
end

function miopenConvolutionForward(handle, alpha, xDesc, x, wDesc, w, convDesc, algo, beta,
                                  yDesc, y, workSpace, workSpaceSize)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenConvolutionForward(handle::miopenHandle_t,
                                                     alpha::Ptr{Cvoid},
                                                     xDesc::miopenTensorDescriptor_t,
                                                     x::ROCPtr{Cvoid},
                                                     wDesc::miopenTensorDescriptor_t,
                                                     w::ROCPtr{Cvoid},
                                                     convDesc::miopenConvolutionDescriptor_t,
                                                     algo::miopenConvFwdAlgorithm_t,
                                                     beta::Ptr{Cvoid},
                                                     yDesc::miopenTensorDescriptor_t,
                                                     y::ROCPtr{Cvoid},
                                                     workSpace::ROCPtr{Cvoid},
                                                     workSpaceSize::Csize_t)::miopenStatus_t)
end

function miopenConvolutionForwardBias(handle, alpha, bDesc, b, beta, yDesc, y)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenConvolutionForwardBias(handle::miopenHandle_t,
                                                         alpha::Ptr{Cvoid},
                                                         bDesc::miopenTensorDescriptor_t,
                                                         b::ROCPtr{Cvoid}, beta::Ptr{Cvoid},
                                                         yDesc::miopenTensorDescriptor_t,
                                                         y::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenConvolutionBackwardDataGetWorkSpaceSize(handle, dyDesc, wDesc, convDesc,
                                                       dxDesc, workSpaceSize)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenConvolutionBackwardDataGetWorkSpaceSize(handle::miopenHandle_t,
                                                                          dyDesc::miopenTensorDescriptor_t,
                                                                          wDesc::miopenTensorDescriptor_t,
                                                                          convDesc::miopenConvolutionDescriptor_t,
                                                                          dxDesc::miopenTensorDescriptor_t,
                                                                          workSpaceSize::Ptr{Csize_t})::miopenStatus_t)
end

function miopenFindConvolutionBackwardDataAlgorithm(handle, dyDesc, dy, wDesc, w, convDesc,
                                                    dxDesc, dx, requestAlgoCount,
                                                    returnedAlgoCount, perfResults,
                                                    workSpace, workSpaceSize,
                                                    exhaustiveSearch)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenFindConvolutionBackwardDataAlgorithm(handle::miopenHandle_t,
                                                                       dyDesc::miopenTensorDescriptor_t,
                                                                       dy::ROCPtr{Cvoid},
                                                                       wDesc::miopenTensorDescriptor_t,
                                                                       w::ROCPtr{Cvoid},
                                                                       convDesc::miopenConvolutionDescriptor_t,
                                                                       dxDesc::miopenTensorDescriptor_t,
                                                                       dx::ROCPtr{Cvoid},
                                                                       requestAlgoCount::Cint,
                                                                       returnedAlgoCount::Ptr{Cint},
                                                                       perfResults::Ptr{miopenConvAlgoPerf_t},
                                                                       workSpace::ROCPtr{Cvoid},
                                                                       workSpaceSize::Csize_t,
                                                                       exhaustiveSearch::Bool)::miopenStatus_t)
end

function miopenConvolutionBackwardData(handle, alpha, dyDesc, dy, wDesc, w, convDesc, algo,
                                       beta, dxDesc, dx, workSpace, workSpaceSize)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenConvolutionBackwardData(handle::miopenHandle_t,
                                                          alpha::Ptr{Cvoid},
                                                          dyDesc::miopenTensorDescriptor_t,
                                                          dy::ROCPtr{Cvoid},
                                                          wDesc::miopenTensorDescriptor_t,
                                                          w::ROCPtr{Cvoid},
                                                          convDesc::miopenConvolutionDescriptor_t,
                                                          algo::miopenConvBwdDataAlgorithm_t,
                                                          beta::Ptr{Cvoid},
                                                          dxDesc::miopenTensorDescriptor_t,
                                                          dx::ROCPtr{Cvoid},
                                                          workSpace::ROCPtr{Cvoid},
                                                          workSpaceSize::Csize_t)::miopenStatus_t)
end

function miopenConvolutionBackwardWeightsGetWorkSpaceSize(handle, dyDesc, xDesc, convDesc,
                                                          dwDesc, workSpaceSize)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenConvolutionBackwardWeightsGetWorkSpaceSize(handle::miopenHandle_t,
                                                                             dyDesc::miopenTensorDescriptor_t,
                                                                             xDesc::miopenTensorDescriptor_t,
                                                                             convDesc::miopenConvolutionDescriptor_t,
                                                                             dwDesc::miopenTensorDescriptor_t,
                                                                             workSpaceSize::Ptr{Csize_t})::miopenStatus_t)
end

function miopenFindConvolutionBackwardWeightsAlgorithm(handle, dyDesc, dy, xDesc, x,
                                                       convDesc, dwDesc, dw,
                                                       requestAlgoCount, returnedAlgoCount,
                                                       perfResults, workSpace,
                                                       workSpaceSize, exhaustiveSearch)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenFindConvolutionBackwardWeightsAlgorithm(handle::miopenHandle_t,
                                                                          dyDesc::miopenTensorDescriptor_t,
                                                                          dy::ROCPtr{Cvoid},
                                                                          xDesc::miopenTensorDescriptor_t,
                                                                          x::ROCPtr{Cvoid},
                                                                          convDesc::miopenConvolutionDescriptor_t,
                                                                          dwDesc::miopenTensorDescriptor_t,
                                                                          dw::ROCPtr{Cvoid},
                                                                          requestAlgoCount::Cint,
                                                                          returnedAlgoCount::Ptr{Cint},
                                                                          perfResults::Ptr{miopenConvAlgoPerf_t},
                                                                          workSpace::ROCPtr{Cvoid},
                                                                          workSpaceSize::Csize_t,
                                                                          exhaustiveSearch::Bool)::miopenStatus_t)
end

function miopenConvolutionBackwardWeights(handle, alpha, dyDesc, dy, xDesc, x, convDesc,
                                          algo, beta, dwDesc, dw, workSpace, workSpaceSize)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenConvolutionBackwardWeights(handle::miopenHandle_t,
                                                             alpha::Ptr{Cvoid},
                                                             dyDesc::miopenTensorDescriptor_t,
                                                             dy::ROCPtr{Cvoid},
                                                             xDesc::miopenTensorDescriptor_t,
                                                             x::ROCPtr{Cvoid},
                                                             convDesc::miopenConvolutionDescriptor_t,
                                                             algo::miopenConvBwdWeightsAlgorithm_t,
                                                             beta::Ptr{Cvoid},
                                                             dwDesc::miopenTensorDescriptor_t,
                                                             dw::ROCPtr{Cvoid},
                                                             workSpace::ROCPtr{Cvoid},
                                                             workSpaceSize::Csize_t)::miopenStatus_t)
end

function miopenConvolutionBackwardBias(handle, alpha, dyDesc, dy, beta, dbDesc, db)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenConvolutionBackwardBias(handle::miopenHandle_t,
                                                          alpha::Ptr{Cvoid},
                                                          dyDesc::miopenTensorDescriptor_t,
                                                          dy::ROCPtr{Cvoid},
                                                          beta::Ptr{Cvoid},
                                                          dbDesc::miopenTensorDescriptor_t,
                                                          db::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenCreatePoolingDescriptor(poolDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreatePoolingDescriptor(poolDesc::Ptr{miopenPoolingDescriptor_t})::miopenStatus_t)
end

function miopenSetPoolingIndexType(poolDesc, index_type)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetPoolingIndexType(poolDesc::miopenPoolingDescriptor_t,
                                                      index_type::miopenIndexType_t)::miopenStatus_t)
end

function miopenGetPoolingIndexType(poolDesc, index_type)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetPoolingIndexType(poolDesc::miopenPoolingDescriptor_t,
                                                      index_type::Ptr{miopenIndexType_t})::miopenStatus_t)
end

function miopenSetPoolingWorkSpaceIndexMode(poolDesc, workspace_index)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetPoolingWorkSpaceIndexMode(poolDesc::miopenPoolingDescriptor_t,
                                                               workspace_index::miopenPoolingWorkspaceIndexMode_t)::miopenStatus_t)
end

function miopenGetPoolingWorkSpaceIndexMode(poolDesc, workspace_index)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetPoolingWorkSpaceIndexMode(poolDesc::miopenPoolingDescriptor_t,
                                                               workspace_index::Ptr{miopenPoolingWorkspaceIndexMode_t})::miopenStatus_t)
end

function miopenSet2dPoolingDescriptor(poolDesc, mode, windowHeight, windowWidth, pad_h,
                                      pad_w, stride_h, stride_w)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSet2dPoolingDescriptor(poolDesc::miopenPoolingDescriptor_t,
                                                         mode::miopenPoolingMode_t,
                                                         windowHeight::Cint,
                                                         windowWidth::Cint, pad_h::Cint,
                                                         pad_w::Cint, stride_h::Cint,
                                                         stride_w::Cint)::miopenStatus_t)
end

function miopenGet2dPoolingDescriptor(poolDesc, mode, windowHeight, windowWidth, pad_h,
                                      pad_w, stride_h, stride_w)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGet2dPoolingDescriptor(poolDesc::miopenPoolingDescriptor_t,
                                                         mode::Ptr{miopenPoolingMode_t},
                                                         windowHeight::Ptr{Cint},
                                                         windowWidth::Ptr{Cint},
                                                         pad_h::Ptr{Cint}, pad_w::Ptr{Cint},
                                                         stride_h::Ptr{Cint},
                                                         stride_w::Ptr{Cint})::miopenStatus_t)
end

function miopenGetPoolingForwardOutputDim(poolDesc, tensorDesc, n, c, h, w)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetPoolingForwardOutputDim(poolDesc::miopenPoolingDescriptor_t,
                                                             tensorDesc::miopenTensorDescriptor_t,
                                                             n::Ptr{Cint}, c::Ptr{Cint},
                                                             h::Ptr{Cint},
                                                             w::Ptr{Cint})::miopenStatus_t)
end

function miopenSetNdPoolingDescriptor(poolDesc, mode, nbDims, windowDimA, padA, stridesA)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetNdPoolingDescriptor(poolDesc::miopenPoolingDescriptor_t,
                                                         mode::miopenPoolingMode_t,
                                                         nbDims::Cint,
                                                         windowDimA::Ptr{Cint},
                                                         padA::Ptr{Cint},
                                                         stridesA::Ptr{Cint})::miopenStatus_t)
end

function miopenGetNdPoolingDescriptor(poolDesc, nbDimsRequested, mode, nbDims, windowDimA,
                                      padA, stridesA)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetNdPoolingDescriptor(poolDesc::miopenPoolingDescriptor_t,
                                                         nbDimsRequested::Cint,
                                                         mode::Ptr{miopenPoolingMode_t},
                                                         nbDims::Ptr{Cint},
                                                         windowDimA::Ptr{Cint},
                                                         padA::Ptr{Cint},
                                                         stridesA::Ptr{Cint})::miopenStatus_t)
end

function miopenGetPoolingNdForwardOutputDim(poolDesc, tensorDesc, dims, tensorDimArr)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetPoolingNdForwardOutputDim(poolDesc::miopenPoolingDescriptor_t,
                                                               tensorDesc::miopenTensorDescriptor_t,
                                                               dims::Cint,
                                                               tensorDimArr::Ptr{Cint})::miopenStatus_t)
end

function miopenPoolingGetWorkSpaceSize(yDesc, workSpaceSize)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenPoolingGetWorkSpaceSize(yDesc::miopenTensorDescriptor_t,
                                                          workSpaceSize::Ptr{Csize_t})::miopenStatus_t)
end

function miopenPoolingGetWorkSpaceSizeV2(poolDesc, yDesc, workSpaceSize)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenPoolingGetWorkSpaceSizeV2(poolDesc::miopenPoolingDescriptor_t,
                                                            yDesc::miopenTensorDescriptor_t,
                                                            workSpaceSize::Ptr{Csize_t})::miopenStatus_t)
end

function miopenPoolingForward(handle, poolDesc, alpha, xDesc, x, beta, yDesc, y,
                              do_backward, workSpace, workSpaceSize)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenPoolingForward(handle::miopenHandle_t,
                                                 poolDesc::miopenPoolingDescriptor_t,
                                                 alpha::Ptr{Cvoid},
                                                 xDesc::miopenTensorDescriptor_t,
                                                 x::ROCPtr{Cvoid}, beta::Ptr{Cvoid},
                                                 yDesc::miopenTensorDescriptor_t,
                                                 y::ROCPtr{Cvoid}, do_backward::Bool,
                                                 workSpace::ROCPtr{Cvoid},
                                                 workSpaceSize::Csize_t)::miopenStatus_t)
end

function miopenPoolingBackward(handle, poolDesc, alpha, yDesc, y, dyDesc, dy, xDesc, x,
                               beta, dxDesc, dx, workSpace)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenPoolingBackward(handle::miopenHandle_t,
                                                  poolDesc::miopenPoolingDescriptor_t,
                                                  alpha::Ptr{Cvoid},
                                                  yDesc::miopenTensorDescriptor_t,
                                                  y::ROCPtr{Cvoid},
                                                  dyDesc::miopenTensorDescriptor_t,
                                                  dy::ROCPtr{Cvoid},
                                                  xDesc::miopenTensorDescriptor_t,
                                                  x::ROCPtr{Cvoid}, beta::Ptr{Cvoid},
                                                  dxDesc::miopenTensorDescriptor_t,
                                                  dx::ROCPtr{Cvoid},
                                                  workSpace::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenDestroyPoolingDescriptor(poolDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenDestroyPoolingDescriptor(poolDesc::miopenPoolingDescriptor_t)::miopenStatus_t)
end

function miopenCreateLRNDescriptor(lrnDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreateLRNDescriptor(lrnDesc::Ptr{miopenLRNDescriptor_t})::miopenStatus_t)
end

function miopenSetLRNDescriptor(lrnDesc, mode, lrnN, lrnAlpha, lrnBeta, lrnK)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetLRNDescriptor(lrnDesc::miopenLRNDescriptor_t,
                                                   mode::miopenLRNMode_t, lrnN::Cuint,
                                                   lrnAlpha::Cdouble, lrnBeta::Cdouble,
                                                   lrnK::Cdouble)::miopenStatus_t)
end

function miopenGetLRNDescriptor(lrnDesc, mode, lrnN, lrnAlpha, lrnBeta, lrnK)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetLRNDescriptor(lrnDesc::miopenLRNDescriptor_t,
                                                   mode::Ptr{miopenLRNMode_t},
                                                   lrnN::Ptr{Cuint}, lrnAlpha::Ptr{Cdouble},
                                                   lrnBeta::Ptr{Cdouble},
                                                   lrnK::Ptr{Cdouble})::miopenStatus_t)
end

function miopenLRNGetWorkSpaceSize(yDesc, workSpaceSize)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenLRNGetWorkSpaceSize(yDesc::miopenTensorDescriptor_t,
                                                      workSpaceSize::Ptr{Csize_t})::miopenStatus_t)
end

function miopenLRNForward(handle, lrnDesc, alpha, xDesc, x, beta, yDesc, y, do_backward,
                          workSpace)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenLRNForward(handle::miopenHandle_t,
                                             lrnDesc::miopenLRNDescriptor_t,
                                             alpha::Ptr{Cvoid},
                                             xDesc::miopenTensorDescriptor_t,
                                             x::ROCPtr{Cvoid}, beta::Ptr{Cvoid},
                                             yDesc::miopenTensorDescriptor_t,
                                             y::ROCPtr{Cvoid}, do_backward::Bool,
                                             workSpace::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenLRNBackward(handle, lrnDesc, alpha, yDesc, y, dyDesc, dy, xDesc, x, beta,
                           dxDesc, dx, workSpace)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenLRNBackward(handle::miopenHandle_t,
                                              lrnDesc::miopenLRNDescriptor_t,
                                              alpha::Ptr{Cvoid},
                                              yDesc::miopenTensorDescriptor_t,
                                              y::ROCPtr{Cvoid},
                                              dyDesc::miopenTensorDescriptor_t,
                                              dy::ROCPtr{Cvoid},
                                              xDesc::miopenTensorDescriptor_t,
                                              x::ROCPtr{Cvoid}, beta::Ptr{Cvoid},
                                              dxDesc::miopenTensorDescriptor_t,
                                              dx::ROCPtr{Cvoid},
                                              workSpace::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenDestroyLRNDescriptor(lrnDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenDestroyLRNDescriptor(lrnDesc::miopenLRNDescriptor_t)::miopenStatus_t)
end

function miopenDeriveBNTensorDescriptor(derivedBnDesc, xDesc, bn_mode)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenDeriveBNTensorDescriptor(derivedBnDesc::miopenTensorDescriptor_t,
                                                           xDesc::miopenTensorDescriptor_t,
                                                           bn_mode::miopenBatchNormMode_t)::miopenStatus_t)
end

function miopenBatchNormalizationForwardTraining(handle, bn_mode, alpha, beta, xDesc, x,
                                                 yDesc, y, bnScaleBiasMeanVarDesc, bnScale,
                                                 bnBias, expAvgFactor, resultRunningMean,
                                                 resultRunningVariance, epsilon,
                                                 resultSaveMean, resultSaveInvVariance)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenBatchNormalizationForwardTraining(handle::miopenHandle_t,
                                                                    bn_mode::miopenBatchNormMode_t,
                                                                    alpha::Ptr{Cvoid},
                                                                    beta::Ptr{Cvoid},
                                                                    xDesc::miopenTensorDescriptor_t,
                                                                    x::ROCPtr{Cvoid},
                                                                    yDesc::miopenTensorDescriptor_t,
                                                                    y::ROCPtr{Cvoid},
                                                                    bnScaleBiasMeanVarDesc::miopenTensorDescriptor_t,
                                                                    bnScale::ROCPtr{Cvoid},
                                                                    bnBias::ROCPtr{Cvoid},
                                                                    expAvgFactor::Cdouble,
                                                                    resultRunningMean::ROCPtr{Cvoid},
                                                                    resultRunningVariance::ROCPtr{Cvoid},
                                                                    epsilon::Cdouble,
                                                                    resultSaveMean::ROCPtr{Cvoid},
                                                                    resultSaveInvVariance::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenBatchNormalizationForwardTraining_V2(handle, bn_mode, alpha, beta, xDesc, x,
                                                    yDesc, y, scaleDesc, biasVarDesc,
                                                    savedMeanDesc, savedVarDesc, bnScale,
                                                    bnBias, expAvgFactor, resultRunningMean,
                                                    resultRunningVariance, epsilon,
                                                    resultSaveMean, resultSaveInvVariance)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenBatchNormalizationForwardTraining_V2(handle::miopenHandle_t,
                                                                       bn_mode::miopenBatchNormMode_t,
                                                                       alpha::Ptr{Cvoid},
                                                                       beta::Ptr{Cvoid},
                                                                       xDesc::miopenTensorDescriptor_t,
                                                                       x::ROCPtr{Cvoid},
                                                                       yDesc::miopenTensorDescriptor_t,
                                                                       y::ROCPtr{Cvoid},
                                                                       scaleDesc::miopenTensorDescriptor_t,
                                                                       biasVarDesc::miopenTensorDescriptor_t,
                                                                       savedMeanDesc::miopenTensorDescriptor_t,
                                                                       savedVarDesc::miopenTensorDescriptor_t,
                                                                       bnScale::ROCPtr{Cvoid},
                                                                       bnBias::ROCPtr{Cvoid},
                                                                       expAvgFactor::Cdouble,
                                                                       resultRunningMean::ROCPtr{Cvoid},
                                                                       resultRunningVariance::ROCPtr{Cvoid},
                                                                       epsilon::Cdouble,
                                                                       resultSaveMean::ROCPtr{Cvoid},
                                                                       resultSaveInvVariance::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenBatchNormalizationForwardTraining_V3(handle, bn_mode, alpha, beta, xDesc, x,
                                                    yDesc, y, scaleDesc, biasVarDesc,
                                                    savedMeanDesc, savedVarDesc, bnScale,
                                                    bnBias, expAvgFactor,
                                                    prevResultRunningMean,
                                                    prevResultRunningVariance,
                                                    nextResultRunningMean,
                                                    nextResultRunningVariance, epsilon,
                                                    resultSaveMean, resultSaveInvVariance)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenBatchNormalizationForwardTraining_V3(handle::miopenHandle_t,
                                                                       bn_mode::miopenBatchNormMode_t,
                                                                       alpha::Ptr{Cvoid},
                                                                       beta::Ptr{Cvoid},
                                                                       xDesc::miopenTensorDescriptor_t,
                                                                       x::ROCPtr{Cvoid},
                                                                       yDesc::miopenTensorDescriptor_t,
                                                                       y::ROCPtr{Cvoid},
                                                                       scaleDesc::miopenTensorDescriptor_t,
                                                                       biasVarDesc::miopenTensorDescriptor_t,
                                                                       savedMeanDesc::miopenTensorDescriptor_t,
                                                                       savedVarDesc::miopenTensorDescriptor_t,
                                                                       bnScale::ROCPtr{Cvoid},
                                                                       bnBias::ROCPtr{Cvoid},
                                                                       expAvgFactor::Cdouble,
                                                                       prevResultRunningMean::ROCPtr{Cvoid},
                                                                       prevResultRunningVariance::ROCPtr{Cvoid},
                                                                       nextResultRunningMean::ROCPtr{Cvoid},
                                                                       nextResultRunningVariance::ROCPtr{Cvoid},
                                                                       epsilon::Cdouble,
                                                                       resultSaveMean::ROCPtr{Cvoid},
                                                                       resultSaveInvVariance::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenBatchNormForwardTrainingActivation(handle, bn_mode, alpha, beta, xDesc, x,
                                                  yDesc, y, scaleDesc, biasVarDesc,
                                                  savedMeanDesc, savedVarDesc, bnScale,
                                                  bnBias, expAvgFactor, resultRunningMean,
                                                  resultRunningVariance, epsilon,
                                                  resultSaveMean, resultSaveInvVariance,
                                                  activDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenBatchNormForwardTrainingActivation(handle::miopenHandle_t,
                                                                     bn_mode::miopenBatchNormMode_t,
                                                                     alpha::Ptr{Cvoid},
                                                                     beta::Ptr{Cvoid},
                                                                     xDesc::miopenTensorDescriptor_t,
                                                                     x::ROCPtr{Cvoid},
                                                                     yDesc::miopenTensorDescriptor_t,
                                                                     y::ROCPtr{Cvoid},
                                                                     scaleDesc::miopenTensorDescriptor_t,
                                                                     biasVarDesc::miopenTensorDescriptor_t,
                                                                     savedMeanDesc::miopenTensorDescriptor_t,
                                                                     savedVarDesc::miopenTensorDescriptor_t,
                                                                     bnScale::ROCPtr{Cvoid},
                                                                     bnBias::ROCPtr{Cvoid},
                                                                     expAvgFactor::Cdouble,
                                                                     resultRunningMean::ROCPtr{Cvoid},
                                                                     resultRunningVariance::ROCPtr{Cvoid},
                                                                     epsilon::Cdouble,
                                                                     resultSaveMean::ROCPtr{Cvoid},
                                                                     resultSaveInvVariance::ROCPtr{Cvoid},
                                                                     activDesc::miopenActivationDescriptor_t)::miopenStatus_t)
end

function miopenBatchNormForwardTrainingActivation_V2(handle, bn_mode, alpha, beta, xDesc, x,
                                                     yDesc, y, scaleDesc, biasVarDesc,
                                                     savedMeanDesc, savedVarDesc, bnScale,
                                                     bnBias, expAvgFactor,
                                                     prevResultRunningMean,
                                                     prevResultRunningVariance,
                                                     nextResultRunningMean,
                                                     nextResultRunningVariance, epsilon,
                                                     resultSaveMean, resultSaveInvVariance,
                                                     activDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenBatchNormForwardTrainingActivation_V2(handle::miopenHandle_t,
                                                                        bn_mode::miopenBatchNormMode_t,
                                                                        alpha::Ptr{Cvoid},
                                                                        beta::Ptr{Cvoid},
                                                                        xDesc::miopenTensorDescriptor_t,
                                                                        x::ROCPtr{Cvoid},
                                                                        yDesc::miopenTensorDescriptor_t,
                                                                        y::ROCPtr{Cvoid},
                                                                        scaleDesc::miopenTensorDescriptor_t,
                                                                        biasVarDesc::miopenTensorDescriptor_t,
                                                                        savedMeanDesc::miopenTensorDescriptor_t,
                                                                        savedVarDesc::miopenTensorDescriptor_t,
                                                                        bnScale::ROCPtr{Cvoid},
                                                                        bnBias::ROCPtr{Cvoid},
                                                                        expAvgFactor::Cdouble,
                                                                        prevResultRunningMean::ROCPtr{Cvoid},
                                                                        prevResultRunningVariance::ROCPtr{Cvoid},
                                                                        nextResultRunningMean::ROCPtr{Cvoid},
                                                                        nextResultRunningVariance::ROCPtr{Cvoid},
                                                                        epsilon::Cdouble,
                                                                        resultSaveMean::ROCPtr{Cvoid},
                                                                        resultSaveInvVariance::ROCPtr{Cvoid},
                                                                        activDesc::miopenActivationDescriptor_t)::miopenStatus_t)
end

function miopenBatchNormalizationForwardInference(handle, bn_mode, alpha, beta, xDesc, x,
                                                  yDesc, y, bnScaleBiasMeanVarDesc, bnScale,
                                                  bnBias, estimatedMean, estimatedVariance,
                                                  epsilon)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenBatchNormalizationForwardInference(handle::miopenHandle_t,
                                                                     bn_mode::miopenBatchNormMode_t,
                                                                     alpha::Ptr{Cvoid},
                                                                     beta::Ptr{Cvoid},
                                                                     xDesc::miopenTensorDescriptor_t,
                                                                     x::ROCPtr{Cvoid},
                                                                     yDesc::miopenTensorDescriptor_t,
                                                                     y::ROCPtr{Cvoid},
                                                                     bnScaleBiasMeanVarDesc::miopenTensorDescriptor_t,
                                                                     bnScale::ROCPtr{Cvoid},
                                                                     bnBias::ROCPtr{Cvoid},
                                                                     estimatedMean::ROCPtr{Cvoid},
                                                                     estimatedVariance::ROCPtr{Cvoid},
                                                                     epsilon::Cdouble)::miopenStatus_t)
end

function miopenBatchNormalizationForwardInference_V2(handle, bn_mode, alpha, beta, xDesc, x,
                                                     yDesc, y, scaleDesc, biasDesc,
                                                     estMeanDesc, estVarianceDesc, bnScale,
                                                     bnBias, estimatedMean,
                                                     estimatedVariance, epsilon)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenBatchNormalizationForwardInference_V2(handle::miopenHandle_t,
                                                                        bn_mode::miopenBatchNormMode_t,
                                                                        alpha::Ptr{Cvoid},
                                                                        beta::Ptr{Cvoid},
                                                                        xDesc::miopenTensorDescriptor_t,
                                                                        x::ROCPtr{Cvoid},
                                                                        yDesc::miopenTensorDescriptor_t,
                                                                        y::ROCPtr{Cvoid},
                                                                        scaleDesc::miopenTensorDescriptor_t,
                                                                        biasDesc::miopenTensorDescriptor_t,
                                                                        estMeanDesc::miopenTensorDescriptor_t,
                                                                        estVarianceDesc::miopenTensorDescriptor_t,
                                                                        bnScale::ROCPtr{Cvoid},
                                                                        bnBias::ROCPtr{Cvoid},
                                                                        estimatedMean::ROCPtr{Cvoid},
                                                                        estimatedVariance::ROCPtr{Cvoid},
                                                                        epsilon::Cdouble)::miopenStatus_t)
end

function miopenBatchNormalizationForwardInferenceInvVariance(handle, bn_mode, alpha, beta,
                                                             xDesc, x, yDesc, y, scaleDesc,
                                                             biasDesc, estMeanDesc,
                                                             estInvVarianceDesc, bnScale,
                                                             bnBias, estimatedMean,
                                                             estimatedInvVariance)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenBatchNormalizationForwardInferenceInvVariance(handle::miopenHandle_t,
                                                                                bn_mode::miopenBatchNormMode_t,
                                                                                alpha::Ptr{Cvoid},
                                                                                beta::Ptr{Cvoid},
                                                                                xDesc::miopenTensorDescriptor_t,
                                                                                x::ROCPtr{Cvoid},
                                                                                yDesc::miopenTensorDescriptor_t,
                                                                                y::ROCPtr{Cvoid},
                                                                                scaleDesc::miopenTensorDescriptor_t,
                                                                                biasDesc::miopenTensorDescriptor_t,
                                                                                estMeanDesc::miopenTensorDescriptor_t,
                                                                                estInvVarianceDesc::miopenTensorDescriptor_t,
                                                                                bnScale::ROCPtr{Cvoid},
                                                                                bnBias::ROCPtr{Cvoid},
                                                                                estimatedMean::ROCPtr{Cvoid},
                                                                                estimatedInvVariance::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenBatchNormForwardInferenceActivationInvVariance(handle, bn_mode, alpha, beta,
                                                              xDesc, x, yDesc, y, scaleDesc,
                                                              biasDesc, estMeanDesc,
                                                              estInvVarianceDesc, bnScale,
                                                              bnBias, estimatedMean,
                                                              estimatedInvVariance,
                                                              activDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenBatchNormForwardInferenceActivationInvVariance(handle::miopenHandle_t,
                                                                                 bn_mode::miopenBatchNormMode_t,
                                                                                 alpha::Ptr{Cvoid},
                                                                                 beta::Ptr{Cvoid},
                                                                                 xDesc::miopenTensorDescriptor_t,
                                                                                 x::ROCPtr{Cvoid},
                                                                                 yDesc::miopenTensorDescriptor_t,
                                                                                 y::ROCPtr{Cvoid},
                                                                                 scaleDesc::miopenTensorDescriptor_t,
                                                                                 biasDesc::miopenTensorDescriptor_t,
                                                                                 estMeanDesc::miopenTensorDescriptor_t,
                                                                                 estInvVarianceDesc::miopenTensorDescriptor_t,
                                                                                 bnScale::ROCPtr{Cvoid},
                                                                                 bnBias::ROCPtr{Cvoid},
                                                                                 estimatedMean::ROCPtr{Cvoid},
                                                                                 estimatedInvVariance::ROCPtr{Cvoid},
                                                                                 activDesc::miopenActivationDescriptor_t)::miopenStatus_t)
end

function miopenBatchNormForwardInferenceActivation(handle, bn_mode, alpha, beta, xDesc, x,
                                                   yDesc, y, scaleDesc, biasDesc,
                                                   estMeanDesc, estVarianceDesc, bnScale,
                                                   bnBias, estimatedMean, estimatedVariance,
                                                   epsilon, activDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenBatchNormForwardInferenceActivation(handle::miopenHandle_t,
                                                                      bn_mode::miopenBatchNormMode_t,
                                                                      alpha::Ptr{Cvoid},
                                                                      beta::Ptr{Cvoid},
                                                                      xDesc::miopenTensorDescriptor_t,
                                                                      x::ROCPtr{Cvoid},
                                                                      yDesc::miopenTensorDescriptor_t,
                                                                      y::ROCPtr{Cvoid},
                                                                      scaleDesc::miopenTensorDescriptor_t,
                                                                      biasDesc::miopenTensorDescriptor_t,
                                                                      estMeanDesc::miopenTensorDescriptor_t,
                                                                      estVarianceDesc::miopenTensorDescriptor_t,
                                                                      bnScale::ROCPtr{Cvoid},
                                                                      bnBias::ROCPtr{Cvoid},
                                                                      estimatedMean::ROCPtr{Cvoid},
                                                                      estimatedVariance::ROCPtr{Cvoid},
                                                                      epsilon::Cdouble,
                                                                      activDesc::miopenActivationDescriptor_t)::miopenStatus_t)
end

function miopenBatchNormalizationBackward(handle, bn_mode, alphaDataDiff, betaDataDiff,
                                          alphaParamDiff, betaParamDiff, xDesc, x, dyDesc,
                                          dy, dxDesc, dx, bnScaleBiasDiffDesc, bnScale,
                                          resultBnScaleDiff, resultBnBiasDiff, epsilon,
                                          savedMean, savedInvVariance)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenBatchNormalizationBackward(handle::miopenHandle_t,
                                                             bn_mode::miopenBatchNormMode_t,
                                                             alphaDataDiff::Ptr{Cvoid},
                                                             betaDataDiff::Ptr{Cvoid},
                                                             alphaParamDiff::Ptr{Cvoid},
                                                             betaParamDiff::Ptr{Cvoid},
                                                             xDesc::miopenTensorDescriptor_t,
                                                             x::ROCPtr{Cvoid},
                                                             dyDesc::miopenTensorDescriptor_t,
                                                             dy::ROCPtr{Cvoid},
                                                             dxDesc::miopenTensorDescriptor_t,
                                                             dx::ROCPtr{Cvoid},
                                                             bnScaleBiasDiffDesc::miopenTensorDescriptor_t,
                                                             bnScale::ROCPtr{Cvoid},
                                                             resultBnScaleDiff::ROCPtr{Cvoid},
                                                             resultBnBiasDiff::ROCPtr{Cvoid},
                                                             epsilon::Cdouble,
                                                             savedMean::ROCPtr{Cvoid},
                                                             savedInvVariance::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenBatchNormalizationBackward_V2(handle, bn_mode, alphaDataDiff, betaDataDiff,
                                             alphaParamDiff, betaParamDiff, xDesc, x,
                                             dyDesc, dy, dxDesc, dx, scaleDesc, biasDesc,
                                             savedMeanDesc, savedVarDesc, bnScale,
                                             resultBnScaleDiff, resultBnBiasDiff, epsilon,
                                             savedMean, savedInvVariance)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenBatchNormalizationBackward_V2(handle::miopenHandle_t,
                                                                bn_mode::miopenBatchNormMode_t,
                                                                alphaDataDiff::Ptr{Cvoid},
                                                                betaDataDiff::Ptr{Cvoid},
                                                                alphaParamDiff::Ptr{Cvoid},
                                                                betaParamDiff::Ptr{Cvoid},
                                                                xDesc::miopenTensorDescriptor_t,
                                                                x::ROCPtr{Cvoid},
                                                                dyDesc::miopenTensorDescriptor_t,
                                                                dy::ROCPtr{Cvoid},
                                                                dxDesc::miopenTensorDescriptor_t,
                                                                dx::ROCPtr{Cvoid},
                                                                scaleDesc::miopenTensorDescriptor_t,
                                                                biasDesc::miopenTensorDescriptor_t,
                                                                savedMeanDesc::miopenTensorDescriptor_t,
                                                                savedVarDesc::miopenTensorDescriptor_t,
                                                                bnScale::ROCPtr{Cvoid},
                                                                resultBnScaleDiff::ROCPtr{Cvoid},
                                                                resultBnBiasDiff::ROCPtr{Cvoid},
                                                                epsilon::Cdouble,
                                                                savedMean::ROCPtr{Cvoid},
                                                                savedInvVariance::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenBatchNormBackwardActivation(handle, bn_mode, alphaDataDiff, betaDataDiff,
                                           alphaParamDiff, betaParamDiff, xDesc, x, dyDesc,
                                           dy, dxDesc, dx, scaleDesc, biasDesc,
                                           savedMeanDesc, savedVarianceDesc, bnScale,
                                           bnBias, resultBnScaleDiff, resultBnBiasDiff,
                                           epsilon, savedMean, savedInvVariance, activDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenBatchNormBackwardActivation(handle::miopenHandle_t,
                                                              bn_mode::miopenBatchNormMode_t,
                                                              alphaDataDiff::Ptr{Cvoid},
                                                              betaDataDiff::Ptr{Cvoid},
                                                              alphaParamDiff::Ptr{Cvoid},
                                                              betaParamDiff::Ptr{Cvoid},
                                                              xDesc::miopenTensorDescriptor_t,
                                                              x::ROCPtr{Cvoid},
                                                              dyDesc::miopenTensorDescriptor_t,
                                                              dy::ROCPtr{Cvoid},
                                                              dxDesc::miopenTensorDescriptor_t,
                                                              dx::ROCPtr{Cvoid},
                                                              scaleDesc::miopenTensorDescriptor_t,
                                                              biasDesc::miopenTensorDescriptor_t,
                                                              savedMeanDesc::miopenTensorDescriptor_t,
                                                              savedVarianceDesc::miopenTensorDescriptor_t,
                                                              bnScale::ROCPtr{Cvoid},
                                                              bnBias::ROCPtr{Cvoid},
                                                              resultBnScaleDiff::ROCPtr{Cvoid},
                                                              resultBnBiasDiff::ROCPtr{Cvoid},
                                                              epsilon::Cdouble,
                                                              savedMean::ROCPtr{Cvoid},
                                                              savedInvVariance::ROCPtr{Cvoid},
                                                              activDesc::miopenActivationDescriptor_t)::miopenStatus_t)
end

function miopenCreateActivationDescriptor(activDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreateActivationDescriptor(activDesc::Ptr{miopenActivationDescriptor_t})::miopenStatus_t)
end

function miopenSetActivationDescriptor(activDesc, mode, activAlpha, activBeta, activGamma)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetActivationDescriptor(activDesc::miopenActivationDescriptor_t,
                                                          mode::miopenActivationMode_t,
                                                          activAlpha::Cdouble,
                                                          activBeta::Cdouble,
                                                          activGamma::Cdouble)::miopenStatus_t)
end

function miopenGetActivationDescriptor(activDesc, mode, activAlpha, activBeta, activGamma)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetActivationDescriptor(activDesc::miopenActivationDescriptor_t,
                                                          mode::Ptr{miopenActivationMode_t},
                                                          activAlpha::Ptr{Cdouble},
                                                          activBeta::Ptr{Cdouble},
                                                          activGamma::Ptr{Cdouble})::miopenStatus_t)
end

function miopenActivationForward(handle, activDesc, alpha, xDesc, x, beta, yDesc, y)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenActivationForward(handle::miopenHandle_t,
                                                    activDesc::miopenActivationDescriptor_t,
                                                    alpha::Ptr{Cvoid},
                                                    xDesc::miopenTensorDescriptor_t,
                                                    x::ROCPtr{Cvoid}, beta::Ptr{Cvoid},
                                                    yDesc::miopenTensorDescriptor_t,
                                                    y::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenActivationBackward(handle, activDesc, alpha, yDesc, y, dyDesc, dy, xDesc, x,
                                  beta, dxDesc, dx)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenActivationBackward(handle::miopenHandle_t,
                                                     activDesc::miopenActivationDescriptor_t,
                                                     alpha::Ptr{Cvoid},
                                                     yDesc::miopenTensorDescriptor_t,
                                                     y::ROCPtr{Cvoid},
                                                     dyDesc::miopenTensorDescriptor_t,
                                                     dy::ROCPtr{Cvoid},
                                                     xDesc::miopenTensorDescriptor_t,
                                                     x::ROCPtr{Cvoid}, beta::Ptr{Cvoid},
                                                     dxDesc::miopenTensorDescriptor_t,
                                                     dx::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenDestroyActivationDescriptor(activDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenDestroyActivationDescriptor(activDesc::miopenActivationDescriptor_t)::miopenStatus_t)
end

function miopenSoftmaxForward(handle, alpha, xDesc, x, beta, yDesc, y)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSoftmaxForward(handle::miopenHandle_t, alpha::Ptr{Cvoid},
                                                 xDesc::miopenTensorDescriptor_t,
                                                 x::ROCPtr{Cvoid}, beta::Ptr{Cvoid},
                                                 yDesc::miopenTensorDescriptor_t,
                                                 y::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenSoftmaxBackward(handle, alpha, yDesc, y, dyDesc, dy, beta, dxDesc, dx)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSoftmaxBackward(handle::miopenHandle_t, alpha::Ptr{Cvoid},
                                                  yDesc::miopenTensorDescriptor_t,
                                                  y::ROCPtr{Cvoid},
                                                  dyDesc::miopenTensorDescriptor_t,
                                                  dy::ROCPtr{Cvoid}, beta::Ptr{Cvoid},
                                                  dxDesc::miopenTensorDescriptor_t,
                                                  dx::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenSoftmaxForward_V2(handle, alpha, xDesc, x, beta, yDesc, y, algorithm, mode)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSoftmaxForward_V2(handle::miopenHandle_t,
                                                    alpha::Ptr{Cvoid},
                                                    xDesc::miopenTensorDescriptor_t,
                                                    x::ROCPtr{Cvoid}, beta::Ptr{Cvoid},
                                                    yDesc::miopenTensorDescriptor_t,
                                                    y::ROCPtr{Cvoid},
                                                    algorithm::miopenSoftmaxAlgorithm_t,
                                                    mode::miopenSoftmaxMode_t)::miopenStatus_t)
end

function miopenSoftmaxBackward_V2(handle, alpha, yDesc, y, dyDesc, dy, beta, dxDesc, dx,
                                  algorithm, mode)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSoftmaxBackward_V2(handle::miopenHandle_t,
                                                     alpha::Ptr{Cvoid},
                                                     yDesc::miopenTensorDescriptor_t,
                                                     y::ROCPtr{Cvoid},
                                                     dyDesc::miopenTensorDescriptor_t,
                                                     dy::ROCPtr{Cvoid}, beta::Ptr{Cvoid},
                                                     dxDesc::miopenTensorDescriptor_t,
                                                     dx::ROCPtr{Cvoid},
                                                     algorithm::miopenSoftmaxAlgorithm_t,
                                                     mode::miopenSoftmaxMode_t)::miopenStatus_t)
end

struct miopenFusionPlanDescriptor
end

const miopenFusionPlanDescriptor_t = Ptr{miopenFusionPlanDescriptor}

struct miopenOperatorDescriptor
end

const miopenOperatorDescriptor_t = Ptr{miopenOperatorDescriptor}

struct miopenOperatorArgs
end

const miopenOperatorArgs_t = Ptr{miopenOperatorArgs}

@cenum miopenFusionDirection_t::UInt32 begin
    miopenVerticalFusion = 0
    miopenHorizontalFusion = 1
end

function miopenCreateFusionPlan(fusePlanDesc, fuseDirection, inputDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreateFusionPlan(fusePlanDesc::Ptr{miopenFusionPlanDescriptor_t},
                                                   fuseDirection::miopenFusionDirection_t,
                                                   inputDesc::miopenTensorDescriptor_t)::miopenStatus_t)
end

function miopenDestroyFusionPlan(fusePlanDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenDestroyFusionPlan(fusePlanDesc::miopenFusionPlanDescriptor_t)::miopenStatus_t)
end

function miopenCompileFusionPlan(handle, fusePlanDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCompileFusionPlan(handle::miopenHandle_t,
                                                    fusePlanDesc::miopenFusionPlanDescriptor_t)::miopenStatus_t)
end

function miopenFusionPlanGetOp(fusePlanDesc, op_idx, op)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenFusionPlanGetOp(fusePlanDesc::miopenFusionPlanDescriptor_t,
                                                  op_idx::Cint,
                                                  op::Ptr{miopenFusionOpDescriptor_t})::miopenStatus_t)
end

function miopenFusionPlanGetWorkSpaceSize(handle, fusePlanDesc, workSpaceSize, algo)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenFusionPlanGetWorkSpaceSize(handle::miopenHandle_t,
                                                             fusePlanDesc::miopenFusionPlanDescriptor_t,
                                                             workSpaceSize::Ptr{Csize_t},
                                                             algo::miopenConvFwdAlgorithm_t)::miopenStatus_t)
end

function miopenFusionPlanConvolutionGetAlgo(fusePlanDesc, requestAlgoCount,
                                            returnedAlgoCount, returnedAlgos)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenFusionPlanConvolutionGetAlgo(fusePlanDesc::miopenFusionPlanDescriptor_t,
                                                               requestAlgoCount::Cint,
                                                               returnedAlgoCount::Ptr{Cint},
                                                               returnedAlgos::Ptr{miopenConvFwdAlgorithm_t})::miopenStatus_t)
end

function miopenFusionPlanConvolutionSetAlgo(fusePlanDesc, algo)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenFusionPlanConvolutionSetAlgo(fusePlanDesc::miopenFusionPlanDescriptor_t,
                                                               algo::miopenConvFwdAlgorithm_t)::miopenStatus_t)
end

function miopenCreateOpConvForward(fusePlanDesc, convOp, convDesc, wDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreateOpConvForward(fusePlanDesc::miopenFusionPlanDescriptor_t,
                                                      convOp::Ptr{miopenFusionOpDescriptor_t},
                                                      convDesc::miopenConvolutionDescriptor_t,
                                                      wDesc::miopenTensorDescriptor_t)::miopenStatus_t)
end

function miopenCreateOpActivationForward(fusePlanDesc, activFwdOp, mode)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreateOpActivationForward(fusePlanDesc::miopenFusionPlanDescriptor_t,
                                                            activFwdOp::Ptr{miopenFusionOpDescriptor_t},
                                                            mode::miopenActivationMode_t)::miopenStatus_t)
end

function miopenCreateOpActivationBackward(fusePlanDesc, activBwdOp, mode)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreateOpActivationBackward(fusePlanDesc::miopenFusionPlanDescriptor_t,
                                                             activBwdOp::Ptr{miopenFusionOpDescriptor_t},
                                                             mode::miopenActivationMode_t)::miopenStatus_t)
end

function miopenCreateOpBiasForward(fusePlanDesc, biasOp, bDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreateOpBiasForward(fusePlanDesc::miopenFusionPlanDescriptor_t,
                                                      biasOp::Ptr{miopenFusionOpDescriptor_t},
                                                      bDesc::miopenTensorDescriptor_t)::miopenStatus_t)
end

function miopenCreateOpBatchNormInference(fusePlanDesc, bnOp, bn_mode,
                                          bnScaleBiasMeanVarDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreateOpBatchNormInference(fusePlanDesc::miopenFusionPlanDescriptor_t,
                                                             bnOp::Ptr{miopenFusionOpDescriptor_t},
                                                             bn_mode::miopenBatchNormMode_t,
                                                             bnScaleBiasMeanVarDesc::miopenTensorDescriptor_t)::miopenStatus_t)
end

function miopenCreateOpBatchNormForward(fusePlanDesc, bnFwdOp, bn_mode, runningMeanVariance)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreateOpBatchNormForward(fusePlanDesc::miopenFusionPlanDescriptor_t,
                                                           bnFwdOp::Ptr{miopenFusionOpDescriptor_t},
                                                           bn_mode::miopenBatchNormMode_t,
                                                           runningMeanVariance::Bool)::miopenStatus_t)
end

function miopenCreateOpBatchNormBackward(fusePlanDesc, bnBwdOp, bn_mode)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreateOpBatchNormBackward(fusePlanDesc::miopenFusionPlanDescriptor_t,
                                                            bnBwdOp::Ptr{miopenFusionOpDescriptor_t},
                                                            bn_mode::miopenBatchNormMode_t)::miopenStatus_t)
end

function miopenCreateOperatorArgs(args)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreateOperatorArgs(args::Ptr{miopenOperatorArgs_t})::miopenStatus_t)
end

function miopenDestroyOperatorArgs(args)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenDestroyOperatorArgs(args::miopenOperatorArgs_t)::miopenStatus_t)
end

function miopenSetOpArgsConvForward(args, convOp, alpha, beta, w)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetOpArgsConvForward(args::miopenOperatorArgs_t,
                                                       convOp::miopenFusionOpDescriptor_t,
                                                       alpha::Ptr{Cvoid}, beta::Ptr{Cvoid},
                                                       w::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenSetOpArgsActivForward(args, activFwdOp, alpha, beta, activAlpha, activBeta,
                                     activGamma)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetOpArgsActivForward(args::miopenOperatorArgs_t,
                                                        activFwdOp::miopenFusionOpDescriptor_t,
                                                        alpha::Ptr{Cvoid}, beta::Ptr{Cvoid},
                                                        activAlpha::Cdouble,
                                                        activBeta::Cdouble,
                                                        activGamma::Cdouble)::miopenStatus_t)
end

function miopenSetOpArgsActivBackward(args, activBwdOp, alpha, beta, y, reserved,
                                      activAlpha, activBeta, activGamma)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetOpArgsActivBackward(args::miopenOperatorArgs_t,
                                                         activBwdOp::miopenFusionOpDescriptor_t,
                                                         alpha::Ptr{Cvoid},
                                                         beta::Ptr{Cvoid}, y::ROCPtr{Cvoid},
                                                         reserved::Ptr{Cvoid},
                                                         activAlpha::Cdouble,
                                                         activBeta::Cdouble,
                                                         activGamma::Cdouble)::miopenStatus_t)
end

function miopenSetOpArgsBatchNormInference(args, bnOp, alpha, beta, bnScale, bnBias,
                                           estimatedMean, estimatedVariance, epsilon)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetOpArgsBatchNormInference(args::miopenOperatorArgs_t,
                                                              bnOp::miopenFusionOpDescriptor_t,
                                                              alpha::Ptr{Cvoid},
                                                              beta::Ptr{Cvoid},
                                                              bnScale::ROCPtr{Cvoid},
                                                              bnBias::ROCPtr{Cvoid},
                                                              estimatedMean::ROCPtr{Cvoid},
                                                              estimatedVariance::ROCPtr{Cvoid},
                                                              epsilon::Cdouble)::miopenStatus_t)
end

function miopenSetOpArgsBatchNormForward(args, bnOp, alpha, beta, bnScale, bnBias,
                                         savedMean, savedInvVariance, runningMean,
                                         runningVariance, expAvgFactor, epsilon)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetOpArgsBatchNormForward(args::miopenOperatorArgs_t,
                                                            bnOp::miopenFusionOpDescriptor_t,
                                                            alpha::Ptr{Cvoid},
                                                            beta::Ptr{Cvoid},
                                                            bnScale::ROCPtr{Cvoid},
                                                            bnBias::ROCPtr{Cvoid},
                                                            savedMean::ROCPtr{Cvoid},
                                                            savedInvVariance::ROCPtr{Cvoid},
                                                            runningMean::ROCPtr{Cvoid},
                                                            runningVariance::ROCPtr{Cvoid},
                                                            expAvgFactor::Cdouble,
                                                            epsilon::Cdouble)::miopenStatus_t)
end

function miopenSetOpArgsBatchNormBackward(args, bnOp, alpha, beta, x, bnScale, bnBias,
                                          resultBnScaleDiff, resultBnBiasDiff, savedMean,
                                          savedInvVariance)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetOpArgsBatchNormBackward(args::miopenOperatorArgs_t,
                                                             bnOp::miopenFusionOpDescriptor_t,
                                                             alpha::Ptr{Cvoid},
                                                             beta::Ptr{Cvoid},
                                                             x::ROCPtr{Cvoid},
                                                             bnScale::ROCPtr{Cvoid},
                                                             bnBias::ROCPtr{Cvoid},
                                                             resultBnScaleDiff::ROCPtr{Cvoid},
                                                             resultBnBiasDiff::ROCPtr{Cvoid},
                                                             savedMean::ROCPtr{Cvoid},
                                                             savedInvVariance::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenSetOpArgsBiasForward(args, biasOp, alpha, beta, bias)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetOpArgsBiasForward(args::miopenOperatorArgs_t,
                                                       biasOp::miopenFusionOpDescriptor_t,
                                                       alpha::Ptr{Cvoid}, beta::Ptr{Cvoid},
                                                       bias::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenExecuteFusionPlan(handle, fusePlanDesc, inputDesc, input, outputDesc, output,
                                 args)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenExecuteFusionPlan(handle::miopenHandle_t,
                                                    fusePlanDesc::miopenFusionPlanDescriptor_t,
                                                    inputDesc::miopenTensorDescriptor_t,
                                                    input::ROCPtr{Cvoid},
                                                    outputDesc::miopenTensorDescriptor_t,
                                                    output::ROCPtr{Cvoid},
                                                    args::miopenOperatorArgs_t)::miopenStatus_t)
end

function miopenExecuteFusionPlan_v2(handle, fusePlanDesc, inputDesc, input, outputDesc,
                                    output, args, workspace, workspaceSize)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenExecuteFusionPlan_v2(handle::miopenHandle_t,
                                                       fusePlanDesc::miopenFusionPlanDescriptor_t,
                                                       inputDesc::miopenTensorDescriptor_t,
                                                       input::ROCPtr{Cvoid},
                                                       outputDesc::miopenTensorDescriptor_t,
                                                       output::ROCPtr{Cvoid},
                                                       args::miopenOperatorArgs_t,
                                                       workspace::ROCPtr{Cvoid},
                                                       workspaceSize::Csize_t)::miopenStatus_t)
end

function miopenConvolutionBiasActivationForward(handle, alpha1, xDesc, x, wDesc, w,
                                                convDesc, algo, workspace,
                                                workspaceSizeInBytes, alpha2, zDesc, z,
                                                biasDesc, bias, activationDesc, yDesc, y)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenConvolutionBiasActivationForward(handle::miopenHandle_t,
                                                                   alpha1::Ptr{Cvoid},
                                                                   xDesc::miopenTensorDescriptor_t,
                                                                   x::ROCPtr{Cvoid},
                                                                   wDesc::miopenTensorDescriptor_t,
                                                                   w::ROCPtr{Cvoid},
                                                                   convDesc::miopenConvolutionDescriptor_t,
                                                                   algo::miopenConvFwdAlgorithm_t,
                                                                   workspace::ROCPtr{Cvoid},
                                                                   workspaceSizeInBytes::Csize_t,
                                                                   alpha2::Ptr{Cvoid},
                                                                   zDesc::miopenTensorDescriptor_t,
                                                                   z::ROCPtr{Cvoid},
                                                                   biasDesc::miopenTensorDescriptor_t,
                                                                   bias::ROCPtr{Cvoid},
                                                                   activationDesc::miopenActivationDescriptor_t,
                                                                   yDesc::miopenTensorDescriptor_t,
                                                                   y::ROCPtr{Cvoid})::miopenStatus_t)
end

@cenum miopenRNNMode_t::UInt32 begin
    miopenRNNRELU = 0
    miopenRNNTANH = 1
    miopenLSTM = 2
    miopenGRU = 3
end

@cenum miopenRNNInputMode_t::UInt32 begin
    miopenRNNlinear = 0
    miopenRNNskip = 1
end

@cenum miopenRNNAlgo_t::UInt32 begin
    miopenRNNdefault = 0
    miopenRNNfundamental = 1
    miopenRNNroundedDynamic = 2
end

@cenum miopenRNNDirectionMode_t::UInt32 begin
    miopenRNNunidirection = 0
    miopenRNNbidirection = 1
end

@cenum miopenRNNBiasMode_t::UInt32 begin
    miopenRNNNoBias = 0
    miopenRNNwithBias = 1
end

@cenum miopenRNNGEMMalgoMode_t::UInt32 begin
    miopenRNNAlgoGEMM = 0
end

@cenum miopenRNNPaddingMode_t::UInt32 begin
    miopenRNNIONotPadded = 0
    miopenRNNIOWithPadding = 1
end

@cenum miopenRNNFWDMode_t::UInt32 begin
    miopenRNNTraining = 0
    miopenRNNInference = 1
end

@cenum miopenRNNBaseLayout_t::UInt32 begin
    miopenRNNDataUnknownLayout = 0
    miopenRNNDataSeqMajorNotPadded = 1
    miopenRNNDataSeqMajorPadded = 2
    miopenRNNDataBatchMajorPadded = 3
end

function miopenCreateRNNDescriptor(rnnDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreateRNNDescriptor(rnnDesc::Ptr{miopenRNNDescriptor_t})::miopenStatus_t)
end

function miopenGetRNNDescriptor(rnnDesc, rnnMode, algoMode, inputMode, dirMode, biasMode,
                                hiddenSize, layer)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetRNNDescriptor(rnnDesc::miopenRNNDescriptor_t,
                                                   rnnMode::Ptr{miopenRNNMode_t},
                                                   algoMode::Ptr{miopenRNNAlgo_t},
                                                   inputMode::Ptr{miopenRNNInputMode_t},
                                                   dirMode::Ptr{miopenRNNDirectionMode_t},
                                                   biasMode::Ptr{miopenRNNBiasMode_t},
                                                   hiddenSize::Ptr{Cint},
                                                   layer::Ptr{Cint})::miopenStatus_t)
end

function miopenGetRNNDescriptor_V2(rnnDesc, hiddenSize, layer, dropoutDesc, inputMode,
                                   dirMode, rnnMode, biasMode, algoMode, dataType)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetRNNDescriptor_V2(rnnDesc::miopenRNNDescriptor_t,
                                                      hiddenSize::Ptr{Cint},
                                                      layer::Ptr{Cint},
                                                      dropoutDesc::Ptr{miopenDropoutDescriptor_t},
                                                      inputMode::Ptr{miopenRNNInputMode_t},
                                                      dirMode::Ptr{miopenRNNDirectionMode_t},
                                                      rnnMode::Ptr{miopenRNNMode_t},
                                                      biasMode::Ptr{miopenRNNBiasMode_t},
                                                      algoMode::Ptr{miopenRNNAlgo_t},
                                                      dataType::Ptr{miopenDataType_t})::miopenStatus_t)
end

function miopenDestroyRNNDescriptor(rnnDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenDestroyRNNDescriptor(rnnDesc::miopenRNNDescriptor_t)::miopenStatus_t)
end

function miopenSetRNNDescriptor(rnnDesc, hsize, nlayers, inMode, direction, rnnMode,
                                biasMode, algo, dataType)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetRNNDescriptor(rnnDesc::miopenRNNDescriptor_t,
                                                   hsize::Cint, nlayers::Cint,
                                                   inMode::miopenRNNInputMode_t,
                                                   direction::miopenRNNDirectionMode_t,
                                                   rnnMode::miopenRNNMode_t,
                                                   biasMode::miopenRNNBiasMode_t,
                                                   algo::miopenRNNAlgo_t,
                                                   dataType::miopenDataType_t)::miopenStatus_t)
end

function miopenSetRNNDescriptor_V2(rnnDesc, hsize, nlayers, dropoutDesc, inMode, direction,
                                   rnnMode, biasMode, algo, dataType)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetRNNDescriptor_V2(rnnDesc::miopenRNNDescriptor_t,
                                                      hsize::Cint, nlayers::Cint,
                                                      dropoutDesc::miopenDropoutDescriptor_t,
                                                      inMode::miopenRNNInputMode_t,
                                                      direction::miopenRNNDirectionMode_t,
                                                      rnnMode::miopenRNNMode_t,
                                                      biasMode::miopenRNNBiasMode_t,
                                                      algo::miopenRNNAlgo_t,
                                                      dataType::miopenDataType_t)::miopenStatus_t)
end

function miopenSetRNNDataSeqTensorDescriptor(seqTensorDesc, dataType, layout,
                                             maxSequenceLen, batchSize, vectorSize,
                                             sequenceLenArray, paddingMarker)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetRNNDataSeqTensorDescriptor(seqTensorDesc::miopenSeqTensorDescriptor_t,
                                                                dataType::miopenDataType_t,
                                                                layout::miopenRNNBaseLayout_t,
                                                                maxSequenceLen::Cint,
                                                                batchSize::Cint,
                                                                vectorSize::Cint,
                                                                sequenceLenArray::Ptr{Cint},
                                                                paddingMarker::Ptr{Cvoid})::miopenStatus_t)
end

function miopenGetRNNDataSeqTensorDescriptor(seqTensorDesc, dataType, layout,
                                             maxSequenceLen, batchSize, vectorSize,
                                             sequenceLenArrayLimit, sequenceLenArray,
                                             paddingMarker)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetRNNDataSeqTensorDescriptor(seqTensorDesc::miopenSeqTensorDescriptor_t,
                                                                dataType::Ptr{miopenDataType_t},
                                                                layout::Ptr{miopenRNNBaseLayout_t},
                                                                maxSequenceLen::Ptr{Cint},
                                                                batchSize::Ptr{Cint},
                                                                vectorSize::Ptr{Cint},
                                                                sequenceLenArrayLimit::Cint,
                                                                sequenceLenArray::Ptr{Cint},
                                                                paddingMarker::Ptr{Cvoid})::miopenStatus_t)
end

function miopenGetRNNWorkspaceSize(handle, rnnDesc, sequenceLen, xDesc, numBytes)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetRNNWorkspaceSize(handle::miopenHandle_t,
                                                      rnnDesc::miopenRNNDescriptor_t,
                                                      sequenceLen::Cint,
                                                      xDesc::Ptr{miopenTensorDescriptor_t},
                                                      numBytes::Ptr{Csize_t})::miopenStatus_t)
end

function miopenGetRNNTrainingReserveSize(handle, rnnDesc, sequenceLen, xDesc, numBytes)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetRNNTrainingReserveSize(handle::miopenHandle_t,
                                                            rnnDesc::miopenRNNDescriptor_t,
                                                            sequenceLen::Cint,
                                                            xDesc::Ptr{miopenTensorDescriptor_t},
                                                            numBytes::Ptr{Csize_t})::miopenStatus_t)
end

function miopenGetRNNTempSpaceSizes(handle, rnnDesc, xDesc, fwdMode, workSpaceSize,
                                    reserveSpaceSize)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetRNNTempSpaceSizes(handle::miopenHandle_t,
                                                       rnnDesc::miopenRNNDescriptor_t,
                                                       xDesc::miopenSeqTensorDescriptor_t,
                                                       fwdMode::miopenRNNFWDMode_t,
                                                       workSpaceSize::Ptr{Csize_t},
                                                       reserveSpaceSize::Ptr{Csize_t})::miopenStatus_t)
end

function miopenGetRNNParamsSize(handle, rnnDesc, xDesc, numBytes, dtype)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetRNNParamsSize(handle::miopenHandle_t,
                                                   rnnDesc::miopenRNNDescriptor_t,
                                                   xDesc::miopenTensorDescriptor_t,
                                                   numBytes::Ptr{Csize_t},
                                                   dtype::miopenDataType_t)::miopenStatus_t)
end

function miopenGetRNNParamsDescriptor(handle, rnnDesc, xDesc, wDesc, dtype)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetRNNParamsDescriptor(handle::miopenHandle_t,
                                                         rnnDesc::miopenRNNDescriptor_t,
                                                         xDesc::miopenTensorDescriptor_t,
                                                         wDesc::miopenTensorDescriptor_t,
                                                         dtype::miopenDataType_t)::miopenStatus_t)
end

function miopenGetRNNInputTensorSize(handle, rnnDesc, seqLen, xDesc, numBytes)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetRNNInputTensorSize(handle::miopenHandle_t,
                                                        rnnDesc::miopenRNNDescriptor_t,
                                                        seqLen::Cint,
                                                        xDesc::Ptr{miopenTensorDescriptor_t},
                                                        numBytes::Ptr{Csize_t})::miopenStatus_t)
end

function miopenGetRNNHiddenTensorSize(handle, rnnDesc, seqLen, xDesc, numBytes)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetRNNHiddenTensorSize(handle::miopenHandle_t,
                                                         rnnDesc::miopenRNNDescriptor_t,
                                                         seqLen::Cint,
                                                         xDesc::Ptr{miopenTensorDescriptor_t},
                                                         numBytes::Ptr{Csize_t})::miopenStatus_t)
end

function miopenGetRNNLayerParamSize(handle, rnnDesc, layer, xDesc, paramID, numBytes)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetRNNLayerParamSize(handle::miopenHandle_t,
                                                       rnnDesc::miopenRNNDescriptor_t,
                                                       layer::Cint,
                                                       xDesc::miopenTensorDescriptor_t,
                                                       paramID::Cint,
                                                       numBytes::Ptr{Csize_t})::miopenStatus_t)
end

function miopenGetRNNLayerBiasSize(handle, rnnDesc, layer, biasID, numBytes)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetRNNLayerBiasSize(handle::miopenHandle_t,
                                                      rnnDesc::miopenRNNDescriptor_t,
                                                      layer::Cint, biasID::Cint,
                                                      numBytes::Ptr{Csize_t})::miopenStatus_t)
end

function miopenGetRNNLayerParam(handle, rnnDesc, layer, xDesc, wDesc, w, paramID, paramDesc,
                                layerParam)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetRNNLayerParam(handle::miopenHandle_t,
                                                   rnnDesc::miopenRNNDescriptor_t,
                                                   layer::Cint,
                                                   xDesc::miopenTensorDescriptor_t,
                                                   wDesc::miopenTensorDescriptor_t,
                                                   w::ROCPtr{Cvoid}, paramID::Cint,
                                                   paramDesc::miopenTensorDescriptor_t,
                                                   layerParam::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenGetRNNLayerBias(handle, rnnDesc, layer, xDesc, wDesc, w, biasID, biasDesc,
                               layerBias)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetRNNLayerBias(handle::miopenHandle_t,
                                                  rnnDesc::miopenRNNDescriptor_t,
                                                  layer::Cint,
                                                  xDesc::miopenTensorDescriptor_t,
                                                  wDesc::miopenTensorDescriptor_t,
                                                  w::ROCPtr{Cvoid}, biasID::Cint,
                                                  biasDesc::miopenTensorDescriptor_t,
                                                  layerBias::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenGetRNNLayerParamOffset(rnnDesc, layer, xDesc, paramID, paramDesc,
                                      layerParamOffset)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetRNNLayerParamOffset(rnnDesc::miopenRNNDescriptor_t,
                                                         layer::Cint,
                                                         xDesc::miopenTensorDescriptor_t,
                                                         paramID::Cint,
                                                         paramDesc::miopenTensorDescriptor_t,
                                                         layerParamOffset::Ptr{Csize_t})::miopenStatus_t)
end

function miopenGetRNNLayerBiasOffset(rnnDesc, layer, xDesc, biasID, biasDesc,
                                     layerBiasOffset)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetRNNLayerBiasOffset(rnnDesc::miopenRNNDescriptor_t,
                                                        layer::Cint,
                                                        xDesc::miopenTensorDescriptor_t,
                                                        biasID::Cint,
                                                        biasDesc::miopenTensorDescriptor_t,
                                                        layerBiasOffset::Ptr{Csize_t})::miopenStatus_t)
end

function miopenSetRNNLayerParam(handle, rnnDesc, layer, xDesc, wDesc, w, paramID, paramDesc,
                                layerParam)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetRNNLayerParam(handle::miopenHandle_t,
                                                   rnnDesc::miopenRNNDescriptor_t,
                                                   layer::Cint,
                                                   xDesc::miopenTensorDescriptor_t,
                                                   wDesc::miopenTensorDescriptor_t,
                                                   w::ROCPtr{Cvoid}, paramID::Cint,
                                                   paramDesc::miopenTensorDescriptor_t,
                                                   layerParam::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenSetRNNLayerBias(handle, rnnDesc, layer, xDesc, wDesc, w, biasID, biasDesc,
                               layerBias)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetRNNLayerBias(handle::miopenHandle_t,
                                                  rnnDesc::miopenRNNDescriptor_t,
                                                  layer::Cint,
                                                  xDesc::miopenTensorDescriptor_t,
                                                  wDesc::miopenTensorDescriptor_t,
                                                  w::ROCPtr{Cvoid}, biasID::Cint,
                                                  biasDesc::miopenTensorDescriptor_t,
                                                  layerBias::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenSetRNNPaddingMode(rnnDesc, paddingMode)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetRNNPaddingMode(rnnDesc::miopenRNNDescriptor_t,
                                                    paddingMode::miopenRNNPaddingMode_t)::miopenStatus_t)
end

function miopenGetRNNPaddingMode(rnnDesc, paddingMode)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetRNNPaddingMode(rnnDesc::miopenRNNDescriptor_t,
                                                    paddingMode::Ptr{miopenRNNPaddingMode_t})::miopenStatus_t)
end

function miopenRNNForward(handle, rnnDesc, fwdMode, xDesc, x, hDesc, hx, hy, cDesc, cx, cy,
                          yDesc, y, w, weightSpaceSize, workSpace, workSpaceNumBytes,
                          reserveSpace, reserveSpaceNumBytes)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenRNNForward(handle::miopenHandle_t,
                                             rnnDesc::miopenRNNDescriptor_t,
                                             fwdMode::miopenRNNFWDMode_t,
                                             xDesc::miopenSeqTensorDescriptor_t,
                                             x::ROCPtr{Cvoid},
                                             hDesc::miopenTensorDescriptor_t,
                                             hx::ROCPtr{Cvoid}, hy::ROCPtr{Cvoid},
                                             cDesc::miopenTensorDescriptor_t,
                                             cx::ROCPtr{Cvoid}, cy::ROCPtr{Cvoid},
                                             yDesc::miopenSeqTensorDescriptor_t,
                                             y::ROCPtr{Cvoid}, w::ROCPtr{Cvoid},
                                             weightSpaceSize::Csize_t,
                                             workSpace::ROCPtr{Cvoid},
                                             workSpaceNumBytes::Csize_t,
                                             reserveSpace::ROCPtr{Cvoid},
                                             reserveSpaceNumBytes::Csize_t)::miopenStatus_t)
end

function miopenRNNBackwardSeqData(handle, rnnDesc, yDesc, y, dy, hDesc, hx, dhy, dhx, cDesc,
                                  cx, dcy, dcx, xDesc, dx, w, weightSpaceSize, workSpace,
                                  workSpaceNumBytes, reserveSpace, reserveSpaceNumBytes)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenRNNBackwardSeqData(handle::miopenHandle_t,
                                                     rnnDesc::miopenRNNDescriptor_t,
                                                     yDesc::miopenSeqTensorDescriptor_t,
                                                     y::ROCPtr{Cvoid}, dy::ROCPtr{Cvoid},
                                                     hDesc::miopenTensorDescriptor_t,
                                                     hx::ROCPtr{Cvoid}, dhy::ROCPtr{Cvoid},
                                                     dhx::ROCPtr{Cvoid},
                                                     cDesc::miopenTensorDescriptor_t,
                                                     cx::ROCPtr{Cvoid}, dcy::ROCPtr{Cvoid},
                                                     dcx::ROCPtr{Cvoid},
                                                     xDesc::miopenSeqTensorDescriptor_t,
                                                     dx::ROCPtr{Cvoid}, w::ROCPtr{Cvoid},
                                                     weightSpaceSize::Csize_t,
                                                     workSpace::ROCPtr{Cvoid},
                                                     workSpaceNumBytes::Csize_t,
                                                     reserveSpace::ROCPtr{Cvoid},
                                                     reserveSpaceNumBytes::Csize_t)::miopenStatus_t)
end

function miopenRNNBackwardWeightsSeqTensor(handle, rnnDesc, xDesc, x, hDesc, hx, yDesc, y,
                                           dw, weightSpaceSize, workSpace,
                                           workSpaceNumBytes, reserveSpace,
                                           reserveSpaceNumBytes)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenRNNBackwardWeightsSeqTensor(handle::miopenHandle_t,
                                                              rnnDesc::miopenRNNDescriptor_t,
                                                              xDesc::miopenSeqTensorDescriptor_t,
                                                              x::ROCPtr{Cvoid},
                                                              hDesc::miopenTensorDescriptor_t,
                                                              hx::ROCPtr{Cvoid},
                                                              yDesc::miopenSeqTensorDescriptor_t,
                                                              y::ROCPtr{Cvoid},
                                                              dw::ROCPtr{Cvoid},
                                                              weightSpaceSize::Csize_t,
                                                              workSpace::ROCPtr{Cvoid},
                                                              workSpaceNumBytes::Csize_t,
                                                              reserveSpace::ROCPtr{Cvoid},
                                                              reserveSpaceNumBytes::Csize_t)::miopenStatus_t)
end

function miopenRNNForwardTraining(handle, rnnDesc, sequenceLen, xDesc, x, hxDesc, hx,
                                  cxDesc, cx, wDesc, w, yDesc, y, hyDesc, hy, cyDesc, cy,
                                  workSpace, workSpaceNumBytes, reserveSpace,
                                  reserveSpaceNumBytes)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenRNNForwardTraining(handle::miopenHandle_t,
                                                     rnnDesc::miopenRNNDescriptor_t,
                                                     sequenceLen::Cint,
                                                     xDesc::Ptr{miopenTensorDescriptor_t},
                                                     x::ROCPtr{Cvoid},
                                                     hxDesc::miopenTensorDescriptor_t,
                                                     hx::ROCPtr{Cvoid},
                                                     cxDesc::miopenTensorDescriptor_t,
                                                     cx::ROCPtr{Cvoid},
                                                     wDesc::miopenTensorDescriptor_t,
                                                     w::ROCPtr{Cvoid},
                                                     yDesc::Ptr{miopenTensorDescriptor_t},
                                                     y::ROCPtr{Cvoid},
                                                     hyDesc::miopenTensorDescriptor_t,
                                                     hy::ROCPtr{Cvoid},
                                                     cyDesc::miopenTensorDescriptor_t,
                                                     cy::ROCPtr{Cvoid},
                                                     workSpace::ROCPtr{Cvoid},
                                                     workSpaceNumBytes::Csize_t,
                                                     reserveSpace::ROCPtr{Cvoid},
                                                     reserveSpaceNumBytes::Csize_t)::miopenStatus_t)
end

function miopenRNNBackwardData(handle, rnnDesc, sequenceLen, yDesc, y, dyDesc, dy, dhyDesc,
                               dhy, dcyDesc, dcy, wDesc, w, hxDesc, hx, cxDesc, cx, dxDesc,
                               dx, dhxDesc, dhx, dcxDesc, dcx, workSpace, workSpaceNumBytes,
                               reserveSpace, reserveSpaceNumBytes)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenRNNBackwardData(handle::miopenHandle_t,
                                                  rnnDesc::miopenRNNDescriptor_t,
                                                  sequenceLen::Cint,
                                                  yDesc::Ptr{miopenTensorDescriptor_t},
                                                  y::ROCPtr{Cvoid},
                                                  dyDesc::Ptr{miopenTensorDescriptor_t},
                                                  dy::ROCPtr{Cvoid},
                                                  dhyDesc::miopenTensorDescriptor_t,
                                                  dhy::ROCPtr{Cvoid},
                                                  dcyDesc::miopenTensorDescriptor_t,
                                                  dcy::ROCPtr{Cvoid},
                                                  wDesc::miopenTensorDescriptor_t,
                                                  w::ROCPtr{Cvoid},
                                                  hxDesc::miopenTensorDescriptor_t,
                                                  hx::ROCPtr{Cvoid},
                                                  cxDesc::miopenTensorDescriptor_t,
                                                  cx::ROCPtr{Cvoid},
                                                  dxDesc::Ptr{miopenTensorDescriptor_t},
                                                  dx::ROCPtr{Cvoid},
                                                  dhxDesc::miopenTensorDescriptor_t,
                                                  dhx::ROCPtr{Cvoid},
                                                  dcxDesc::miopenTensorDescriptor_t,
                                                  dcx::ROCPtr{Cvoid},
                                                  workSpace::ROCPtr{Cvoid},
                                                  workSpaceNumBytes::Csize_t,
                                                  reserveSpace::ROCPtr{Cvoid},
                                                  reserveSpaceNumBytes::Csize_t)::miopenStatus_t)
end

function miopenRNNBackwardWeights(handle, rnnDesc, sequenceLen, xDesc, x, hxDesc, hx, yDesc,
                                  y, dwDesc, dw, workSpace, workSpaceNumBytes, reserveSpace,
                                  reserveSpaceNumBytes)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenRNNBackwardWeights(handle::miopenHandle_t,
                                                     rnnDesc::miopenRNNDescriptor_t,
                                                     sequenceLen::Cint,
                                                     xDesc::Ptr{miopenTensorDescriptor_t},
                                                     x::ROCPtr{Cvoid},
                                                     hxDesc::miopenTensorDescriptor_t,
                                                     hx::ROCPtr{Cvoid},
                                                     yDesc::Ptr{miopenTensorDescriptor_t},
                                                     y::ROCPtr{Cvoid},
                                                     dwDesc::miopenTensorDescriptor_t,
                                                     dw::ROCPtr{Cvoid},
                                                     workSpace::ROCPtr{Cvoid},
                                                     workSpaceNumBytes::Csize_t,
                                                     reserveSpace::ROCPtr{Cvoid},
                                                     reserveSpaceNumBytes::Csize_t)::miopenStatus_t)
end

function miopenRNNForwardInference(handle, rnnDesc, sequenceLen, xDesc, x, hxDesc, hx,
                                   cxDesc, cx, wDesc, w, yDesc, y, hyDesc, hy, cyDesc, cy,
                                   workSpace, workSpaceNumBytes)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenRNNForwardInference(handle::miopenHandle_t,
                                                      rnnDesc::miopenRNNDescriptor_t,
                                                      sequenceLen::Cint,
                                                      xDesc::Ptr{miopenTensorDescriptor_t},
                                                      x::ROCPtr{Cvoid},
                                                      hxDesc::miopenTensorDescriptor_t,
                                                      hx::ROCPtr{Cvoid},
                                                      cxDesc::miopenTensorDescriptor_t,
                                                      cx::ROCPtr{Cvoid},
                                                      wDesc::miopenTensorDescriptor_t,
                                                      w::ROCPtr{Cvoid},
                                                      yDesc::Ptr{miopenTensorDescriptor_t},
                                                      y::ROCPtr{Cvoid},
                                                      hyDesc::miopenTensorDescriptor_t,
                                                      hy::ROCPtr{Cvoid},
                                                      cyDesc::miopenTensorDescriptor_t,
                                                      cy::ROCPtr{Cvoid},
                                                      workSpace::ROCPtr{Cvoid},
                                                      workSpaceNumBytes::Csize_t)::miopenStatus_t)
end

@cenum miopenCTCLossAlgo_t::UInt32 begin
    MIOPEN_CTC_LOSS_ALGO_DETERMINISTIC = 0
end

function miopenCreateCTCLossDescriptor(ctcLossDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreateCTCLossDescriptor(ctcLossDesc::Ptr{miopenCTCLossDescriptor_t})::miopenStatus_t)
end

function miopenGetCTCLossDescriptor(ctcLossDesc, dataType, blank_label_id,
                                    apply_softmax_layer)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetCTCLossDescriptor(ctcLossDesc::miopenCTCLossDescriptor_t,
                                                       dataType::Ptr{miopenDataType_t},
                                                       blank_label_id::Ptr{Cint},
                                                       apply_softmax_layer::Ptr{Bool})::miopenStatus_t)
end

function miopenDestroyCTCLossDescriptor(ctcLossDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenDestroyCTCLossDescriptor(ctcLossDesc::miopenCTCLossDescriptor_t)::miopenStatus_t)
end

function miopenSetCTCLossDescriptor(ctcLossDesc, dataType, blank_label_id,
                                    apply_softmax_layer)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetCTCLossDescriptor(ctcLossDesc::miopenCTCLossDescriptor_t,
                                                       dataType::miopenDataType_t,
                                                       blank_label_id::Cint,
                                                       apply_softmax_layer::Bool)::miopenStatus_t)
end

function miopenGetCTCLossWorkspaceSize(handle, probsDesc, gradientsDesc, labels,
                                       labelLengths, inputLengths, algo, ctcLossDesc,
                                       workSpaceSize)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetCTCLossWorkspaceSize(handle::miopenHandle_t,
                                                          probsDesc::miopenTensorDescriptor_t,
                                                          gradientsDesc::miopenTensorDescriptor_t,
                                                          labels::Ptr{Cint},
                                                          labelLengths::Ptr{Cint},
                                                          inputLengths::Ptr{Cint},
                                                          algo::miopenCTCLossAlgo_t,
                                                          ctcLossDesc::miopenCTCLossDescriptor_t,
                                                          workSpaceSize::Ptr{Csize_t})::miopenStatus_t)
end

function miopenCTCLoss(handle, probsDesc, probs, labels, labelLengths, inputLengths, losses,
                       gradientsDesc, gradients, algo, ctcLossDesc, workSpace,
                       workSpaceSize)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCTCLoss(handle::miopenHandle_t,
                                          probsDesc::miopenTensorDescriptor_t,
                                          probs::ROCPtr{Cvoid}, labels::Ptr{Cint},
                                          labelLengths::Ptr{Cint}, inputLengths::Ptr{Cint},
                                          losses::ROCPtr{Cvoid},
                                          gradientsDesc::miopenTensorDescriptor_t,
                                          gradients::ROCPtr{Cvoid},
                                          algo::miopenCTCLossAlgo_t,
                                          ctcLossDesc::miopenCTCLossDescriptor_t,
                                          workSpace::ROCPtr{Cvoid},
                                          workSpaceSize::Csize_t)::miopenStatus_t)
end

@cenum miopenRNGType_t::UInt32 begin
    MIOPEN_RNG_PSEUDO_XORWOW = 0
end

function miopenCreateDropoutDescriptor(dropoutDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreateDropoutDescriptor(dropoutDesc::Ptr{miopenDropoutDescriptor_t})::miopenStatus_t)
end

function miopenDestroyDropoutDescriptor(dropoutDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenDestroyDropoutDescriptor(dropoutDesc::miopenDropoutDescriptor_t)::miopenStatus_t)
end

function miopenDropoutGetReserveSpaceSize(xDesc, reserveSpaceSizeInBytes)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenDropoutGetReserveSpaceSize(xDesc::miopenTensorDescriptor_t,
                                                             reserveSpaceSizeInBytes::Ptr{Csize_t})::miopenStatus_t)
end

function miopenDropoutGetStatesSize(handle, stateSizeInBytes)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenDropoutGetStatesSize(handle::miopenHandle_t,
                                                       stateSizeInBytes::Ptr{Csize_t})::miopenStatus_t)
end

function miopenGetDropoutDescriptor(dropoutDesc, handle, dropout, states, seed, use_mask,
                                    state_evo, rng_mode)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetDropoutDescriptor(dropoutDesc::miopenDropoutDescriptor_t,
                                                       handle::miopenHandle_t,
                                                       dropout::Ptr{Cfloat},
                                                       states::Ptr{ROCPtr{Cvoid}},
                                                       seed::Ptr{Culonglong},
                                                       use_mask::Ptr{Bool},
                                                       state_evo::Ptr{Bool},
                                                       rng_mode::Ptr{miopenRNGType_t})::miopenStatus_t)
end

function miopenRestoreDropoutDescriptor(dropoutDesc, handle, dropout, states,
                                        stateSizeInBytes, seed, use_mask, state_evo,
                                        rng_mode)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenRestoreDropoutDescriptor(dropoutDesc::miopenDropoutDescriptor_t,
                                                           handle::miopenHandle_t,
                                                           dropout::Cfloat,
                                                           states::ROCPtr{Cvoid},
                                                           stateSizeInBytes::Csize_t,
                                                           seed::Culonglong, use_mask::Bool,
                                                           state_evo::Bool,
                                                           rng_mode::miopenRNGType_t)::miopenStatus_t)
end

function miopenSetDropoutDescriptor(dropoutDesc, handle, dropout, states, stateSizeInBytes,
                                    seed, use_mask, state_evo, rng_mode)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetDropoutDescriptor(dropoutDesc::miopenDropoutDescriptor_t,
                                                       handle::miopenHandle_t,
                                                       dropout::Cfloat,
                                                       states::ROCPtr{Cvoid},
                                                       stateSizeInBytes::Csize_t,
                                                       seed::Culonglong, use_mask::Bool,
                                                       state_evo::Bool,
                                                       rng_mode::miopenRNGType_t)::miopenStatus_t)
end

function miopenDropoutForward(handle, dropoutDesc, noise_shape, xDesc, x, yDesc, y,
                              reserveSpace, reserveSpaceSizeInBytes)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenDropoutForward(handle::miopenHandle_t,
                                                 dropoutDesc::miopenDropoutDescriptor_t,
                                                 noise_shape::miopenTensorDescriptor_t,
                                                 xDesc::miopenTensorDescriptor_t,
                                                 x::ROCPtr{Cvoid},
                                                 yDesc::miopenTensorDescriptor_t,
                                                 y::ROCPtr{Cvoid},
                                                 reserveSpace::ROCPtr{Cvoid},
                                                 reserveSpaceSizeInBytes::Csize_t)::miopenStatus_t)
end

function miopenDropoutBackward(handle, dropoutDesc, noise_shape, dyDesc, dy, dxDesc, dx,
                               reserveSpace, reserveSpaceSizeInBytes)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenDropoutBackward(handle::miopenHandle_t,
                                                  dropoutDesc::miopenDropoutDescriptor_t,
                                                  noise_shape::miopenTensorDescriptor_t,
                                                  dyDesc::miopenTensorDescriptor_t,
                                                  dy::ROCPtr{Cvoid},
                                                  dxDesc::miopenTensorDescriptor_t,
                                                  dx::ROCPtr{Cvoid},
                                                  reserveSpace::ROCPtr{Cvoid},
                                                  reserveSpaceSizeInBytes::Csize_t)::miopenStatus_t)
end

function miopenCreateReduceTensorDescriptor(reduceTensorDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreateReduceTensorDescriptor(reduceTensorDesc::Ptr{miopenReduceTensorDescriptor_t})::miopenStatus_t)
end

function miopenDestroyReduceTensorDescriptor(reduceTensorDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenDestroyReduceTensorDescriptor(reduceTensorDesc::miopenReduceTensorDescriptor_t)::miopenStatus_t)
end

function miopenSetReduceTensorDescriptor(reduceTensorDesc, reduceTensorOp,
                                         reduceTensorCompType, reduceTensorNanOpt,
                                         reduceTensorIndices, reduceTensorIndicesType)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetReduceTensorDescriptor(reduceTensorDesc::miopenReduceTensorDescriptor_t,
                                                            reduceTensorOp::miopenReduceTensorOp_t,
                                                            reduceTensorCompType::miopenDataType_t,
                                                            reduceTensorNanOpt::miopenNanPropagation_t,
                                                            reduceTensorIndices::miopenReduceTensorIndices_t,
                                                            reduceTensorIndicesType::miopenIndicesType_t)::miopenStatus_t)
end

function miopenGetReduceTensorDescriptor(reduceTensorDesc, reduceTensorOp,
                                         reduceTensorCompType, reduceTensorNanOpt,
                                         reduceTensorIndices, reduceTensorIndicesType)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetReduceTensorDescriptor(reduceTensorDesc::miopenReduceTensorDescriptor_t,
                                                            reduceTensorOp::Ptr{miopenReduceTensorOp_t},
                                                            reduceTensorCompType::Ptr{miopenDataType_t},
                                                            reduceTensorNanOpt::Ptr{miopenNanPropagation_t},
                                                            reduceTensorIndices::Ptr{miopenReduceTensorIndices_t},
                                                            reduceTensorIndicesType::Ptr{miopenIndicesType_t})::miopenStatus_t)
end

function miopenGetReductionIndicesSize(handle, reduceTensorDesc, aDesc, cDesc, sizeInBytes)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetReductionIndicesSize(handle::miopenHandle_t,
                                                          reduceTensorDesc::miopenReduceTensorDescriptor_t,
                                                          aDesc::miopenTensorDescriptor_t,
                                                          cDesc::miopenTensorDescriptor_t,
                                                          sizeInBytes::Ptr{Csize_t})::miopenStatus_t)
end

function miopenGetReductionWorkspaceSize(handle, reduceTensorDesc, aDesc, cDesc,
                                         sizeInBytes)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetReductionWorkspaceSize(handle::miopenHandle_t,
                                                            reduceTensorDesc::miopenReduceTensorDescriptor_t,
                                                            aDesc::miopenTensorDescriptor_t,
                                                            cDesc::miopenTensorDescriptor_t,
                                                            sizeInBytes::Ptr{Csize_t})::miopenStatus_t)
end

function miopenReduceTensor(handle, reduceTensorDesc, indices, indicesSizeInBytes,
                            workspace, workspaceSizeInBytes, alpha, aDesc, A, beta, cDesc,
                            C)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenReduceTensor(handle::miopenHandle_t,
                                               reduceTensorDesc::miopenReduceTensorDescriptor_t,
                                               indices::ROCPtr{Cvoid},
                                               indicesSizeInBytes::Csize_t,
                                               workspace::ROCPtr{Cvoid},
                                               workspaceSizeInBytes::Csize_t,
                                               alpha::Ptr{Cvoid},
                                               aDesc::miopenTensorDescriptor_t,
                                               A::ROCPtr{Cvoid}, beta::Ptr{Cvoid},
                                               cDesc::miopenTensorDescriptor_t,
                                               C::ROCPtr{Cvoid})::miopenStatus_t)
end

struct miopenProblem
end

const miopenProblem_t = Ptr{miopenProblem}

@cenum miopenProblemDirection_t::UInt32 begin
    miopenProblemDirectionForward = 0
    miopenProblemDirectionBackward = 1
    miopenProblemDirectionBackwardWeights = 2
end

@cenum miopenTensorArgumentId_t::UInt32 begin
    miopenTensorArgumentIdInvalid = 0x0000000000000000
    miopenTensorConvolutionX = 0x0000000000000001
    miopenTensorConvolutionW = 0x0000000000000002
    miopenTensorConvolutionY = 0x0000000000000003
    miopenTensorMhaK = 0x0000000000000004
    miopenTensorMhaQ = 0x0000000000000005
    miopenTensorMhaV = 0x0000000000000006
    miopenTensorMhaDescaleK = 0x0000000000000007
    miopenTensorMhaDescaleQ = 0x0000000000000008
    miopenTensorMhaDescaleV = 0x0000000000000009
    miopenTensorMhaDescaleS = 0x000000000000000a
    miopenTensorMhaScaleS = 0x000000000000000b
    miopenTensorMhaScaleO = 0x000000000000000c
    miopenTensorMhaDropoutProbability = 0x000000000000000d
    miopenTensorMhaDropoutSeed = 0x000000000000000e
    miopenTensorMhaDropoutOffset = 0x000000000000000f
    miopenTensorMhaO = 0x0000000000000010
    miopenTensorMhaAmaxO = 0x0000000000000011
    miopenTensorMhaAmaxS = 0x0000000000000012
    miopenTensorMhaM = 0x0000000000000013
    miopenTensorMhaZInv = 0x0000000000000014
    miopenTensorMhaDO = 0x0000000000000015
    miopenTensorMhaDescaleO = 0x0000000000000016
    miopenTensorMhaDescaleDO = 0x0000000000000017
    miopenTensorMhaDescaleDS = 0x0000000000000018
    miopenTensorMhaScaleDS = 0x0000000000000019
    miopenTensorMhaScaleDQ = 0x000000000000001a
    miopenTensorMhaScaleDK = 0x000000000000001b
    miopenTensorMhaScaleDV = 0x000000000000001c
    miopenTensorMhaDQ = 0x000000000000001d
    miopenTensorMhaDK = 0x000000000000001e
    miopenTensorMhaDV = 0x000000000000001f
    miopenTensorMhaAmaxDQ = 0x0000000000000020
    miopenTensorMhaAmaxDK = 0x0000000000000021
    miopenTensorMhaAmaxDV = 0x0000000000000022
    miopenTensorMhaAmaxDS = 0x0000000000000023
    miopenTensorMhaBias = 0x0000000000000024
    miopenTensorArgumentIsScalar = 0x0000000080000000
    miopenTensorMhaMask = 0x0000000080000001
end

@cenum miopenFindResultsOrder_t::UInt32 begin
    miopenFindResultsOrderByTime = 0
    miopenFindResultsOrderByWorkspaceSize = 1
end

function miopenCreateConvProblem(problem, operatorDesc, direction)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreateConvProblem(problem::Ptr{miopenProblem_t},
                                                    operatorDesc::miopenConvolutionDescriptor_t,
                                                    direction::miopenProblemDirection_t)::miopenStatus_t)
end

@cenum miopenMhaMask_t::UInt32 begin
    miopenMhaMaskNone = 0
    miopenMhaMaskCausal = 1
end

function miopenCreateMhaProblem(problem, operatorDesc, direction)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreateMhaProblem(problem::Ptr{miopenProblem_t},
                                                   operatorDesc::miopenMhaDescriptor_t,
                                                   direction::miopenProblemDirection_t)::miopenStatus_t)
end

function miopenCreateMhaDescriptor(mhaDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreateMhaDescriptor(mhaDesc::Ptr{miopenMhaDescriptor_t})::miopenStatus_t)
end

function miopenSetMhaDescriptor(mhaDesc, scale)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetMhaDescriptor(mhaDesc::miopenMhaDescriptor_t,
                                                   scale::Cfloat)::miopenStatus_t)
end

function miopenGetMhaDescriptor(mhaDesc, scale)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetMhaDescriptor(mhaDesc::miopenMhaDescriptor_t,
                                                   scale::Ptr{Cfloat})::miopenStatus_t)
end

function miopenCreateSoftmaxDescriptor(softmaxDesc)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreateSoftmaxDescriptor(softmaxDesc::Ptr{miopenSoftmaxDescriptor_t})::miopenStatus_t)
end

function miopenSetSoftmaxDescriptor(softmaxDesc, alpha, beta, algorithm, mode)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetSoftmaxDescriptor(softmaxDesc::miopenSoftmaxDescriptor_t,
                                                       alpha::Cfloat, beta::Cfloat,
                                                       algorithm::miopenSoftmaxAlgorithm_t,
                                                       mode::miopenSoftmaxMode_t)::miopenStatus_t)
end

function miopenGetSoftmaxDescriptor(softmaxDesc, alpha, beta, algorithm, mode)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetSoftmaxDescriptor(softmaxDesc::miopenSoftmaxDescriptor_t,
                                                       alpha::Ptr{Cfloat},
                                                       beta::Ptr{Cfloat},
                                                       algorithm::Ptr{miopenSoftmaxAlgorithm_t},
                                                       mode::Ptr{miopenSoftmaxMode_t})::miopenStatus_t)
end

function miopenDestroyProblem(problem)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenDestroyProblem(problem::miopenProblem_t)::miopenStatus_t)
end

function miopenSetProblemTensorDescriptor(problem, id, descriptor)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetProblemTensorDescriptor(problem::miopenProblem_t,
                                                             id::miopenTensorArgumentId_t,
                                                             descriptor::miopenTensorDescriptor_t)::miopenStatus_t)
end

struct miopenFindOptions
end

const miopenFindOptions_t = Ptr{miopenFindOptions}

function miopenCreateFindOptions(options)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenCreateFindOptions(options::Ptr{miopenFindOptions_t})::miopenStatus_t)
end

function miopenDestroyFindOptions(options)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenDestroyFindOptions(options::miopenFindOptions_t)::miopenStatus_t)
end

function miopenSetFindOptionTuning(options, value)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetFindOptionTuning(options::miopenFindOptions_t,
                                                      value::Cint)::miopenStatus_t)
end

function miopenSetFindOptionResultsOrder(options, value)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetFindOptionResultsOrder(options::miopenFindOptions_t,
                                                            value::miopenFindResultsOrder_t)::miopenStatus_t)
end

function miopenSetFindOptionWorkspaceLimit(options, value)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetFindOptionWorkspaceLimit(options::miopenFindOptions_t,
                                                              value::Csize_t)::miopenStatus_t)
end

function miopenSetFindOptionPreallocatedWorkspace(options, buffer, size)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetFindOptionPreallocatedWorkspace(options::miopenFindOptions_t,
                                                                     buffer::ROCPtr{Cvoid},
                                                                     size::Csize_t)::miopenStatus_t)
end

function miopenSetFindOptionPreallocatedTensor(options, id, buffer)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetFindOptionPreallocatedTensor(options::miopenFindOptions_t,
                                                                  id::miopenTensorArgumentId_t,
                                                                  buffer::ROCPtr{Cvoid})::miopenStatus_t)
end

function miopenSetFindOptionAttachBinaries(options, attach)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetFindOptionAttachBinaries(options::miopenFindOptions_t,
                                                              attach::Cuint)::miopenStatus_t)
end

struct miopenSolution
end

const miopenSolution_t = Ptr{miopenSolution}

function miopenFindSolutions(handle, problem, options, solutions, numSolutions,
                             maxSolutions)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenFindSolutions(handle::miopenHandle_t,
                                                problem::miopenProblem_t,
                                                options::miopenFindOptions_t,
                                                solutions::Ptr{miopenSolution_t},
                                                numSolutions::Ptr{Csize_t},
                                                maxSolutions::Csize_t)::miopenStatus_t)
end

struct miopenTensorArgument_t
    id::miopenTensorArgumentId_t
    descriptor::Ptr{miopenTensorDescriptor_t}
    buffer::Ptr{Cvoid}
end

function miopenRunSolution(handle, solution, nInputs, tensors, workspace, workspaceSize)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenRunSolution(handle::miopenHandle_t,
                                              solution::miopenSolution_t, nInputs::Csize_t,
                                              tensors::Ptr{miopenTensorArgument_t},
                                              workspace::ROCPtr{Cvoid},
                                              workspaceSize::Csize_t)::miopenStatus_t)
end

function miopenDestroySolution(solution)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenDestroySolution(solution::miopenSolution_t)::miopenStatus_t)
end

function miopenLoadSolution(solution, data, size)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenLoadSolution(solution::Ptr{miopenSolution_t},
                                               data::Ptr{Cchar},
                                               size::Csize_t)::miopenStatus_t)
end

function miopenSaveSolution(solution, data)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSaveSolution(solution::miopenSolution_t,
                                               data::Ptr{Cchar})::miopenStatus_t)
end

function miopenGetSolutionSize(solution, size)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetSolutionSize(solution::miopenSolution_t,
                                                  size::Ptr{Csize_t})::miopenStatus_t)
end

function miopenGetSolutionWorkspaceSize(solution, workspaceSize)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetSolutionWorkspaceSize(solution::miopenSolution_t,
                                                           workspaceSize::Ptr{Csize_t})::miopenStatus_t)
end

function miopenGetSolutionTime(solution, time)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetSolutionTime(solution::miopenSolution_t,
                                                  time::Ptr{Cfloat})::miopenStatus_t)
end

function miopenGetSolutionSolverId(solution, solverId)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetSolutionSolverId(solution::miopenSolution_t,
                                                      solverId::Ptr{UInt64})::miopenStatus_t)
end

function miopenGetSolverIdConvAlgorithm(solverId, result)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetSolverIdConvAlgorithm(solverId::UInt64,
                                                           result::Ptr{miopenConvAlgorithm_t})::miopenStatus_t)
end

@cenum miopenAlphaBetaCase_t::UInt32 begin
    DEFAULT = 0
    SCALE = 1
    BILINEAR = 2
    ERROR_STATE = 3
end

@cenum miopenTuningPolicy_t::UInt32 begin
    miopenTuningPolicyNone = 1
    miopenTuningPolicyDbUpdate = 2
    miopenTuningPolicySearch = 3
    miopenTuningPolicySearchDbUpdate = 4
    miopenTuningPolicyDbClean = 5
end

function miopenSetTuningPolicy(handle, newValue)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenSetTuningPolicy(handle::miopenHandle_t,
                                                  newValue::miopenTuningPolicy_t)::miopenStatus_t)
end

function miopenGetTuningPolicy(handle, value)
    AMDGPU.prepare_state()
    @check @ccall(libMIOpen.miopenGetTuningPolicy(handle::miopenHandle_t,
                                                  value::Ptr{miopenTuningPolicy_t})::miopenStatus_t)
end

const MIOPEN_BACKEND_HIP = 1

const MIOPEN_MODE_NOGPU = 0

const MIOPEN_USE_ROCBLAS = 1

const MIOPEN_USE_HIPBLASLT = 1

const MIOPEN_USE_ROCTRACER = 1

const MIOPEN_BUILD_DEV = 0

const MIOPEN_GPU_SYNC = 0

const MIOPEN_ENABLE_SQLITE = 1

const MIOPEN_ENABLE_SQLITE_KERN_CACHE = 1

const MIOPEN_DEBUG_FIND_DB_CACHING = 1

const MIOPEN_USE_COMGR = 1

const MIOPEN_USE_HIPRTC = 1

const MIOPEN_USE_HIP_KERNELS = 1

const MIOPEN_DISABLE_USERDB = 0

const MIOPEN_EMBED_DB = 0

const BUILD_SHARED_LIBS = 1

const MIOPEN_DISABLE_SYSDB = 0

const MIOPEN_LOG_FUNC_TIME_ENABLE = 0

const MIOPEN_ENABLE_SQLITE_BACKOFF = 1

const MIOPEN_USE_MLIR = 0

const MIOPEN_USE_COMPOSABLEKERNEL = 1

const MIOPEN_BUILD_DRIVER = 1

const MIOPEN_ENABLE_AI_IMMED_MODE_FALLBACK = 1

const MIOPEN_ENABLE_AI_KERNEL_TUNING = 1

const MIOPEN_HIP_COMPILER_HAS_OPTION_OFFLOAD_UNIFORM_BLOCK = 1

const MIOPEN_ENABLE_FIN_INTERFACE = 0

const HIP_PACKAGE_VERSION_MAJOR = 7

const HIP_PACKAGE_VERSION_MINOR = 17

const HIP_PACKAGE_VERSION_PATCH = 26434

const MIOPEN_AMD_COMGR_VERSION_MAJOR = 3

const MIOPEN_AMD_COMGR_VERSION_MINOR = 5

const MIOPEN_AMD_COMGR_VERSION_PATCH = 0

const MIOPEN_USE_RNE_BFLOAT16 = 1

const MIOPEN_FP8_IEEE_EXPONENT_BIAS = 0

const MIOPEN_FP8_CLIPPING = 1

const MIOPEN_OFFLINE_COMPILER_PATHS_V2 = 0

const MIOPEN_AMDGCN_ASSEMBLER = "/__w/rockrel/rockrel/build/compiler/amd-llvm/dist/lib/llvm/bin/clang"

const MIOPEN_HIP_COMPILER = "/__w/rockrel/rockrel/build/core/clr/dist/lib/llvm/bin/clang++"

const MIOPEN_OFFLOADBUNDLER_BIN = "/__w/rockrel/rockrel/build/compiler/amd-llvm/dist/lib/llvm/bin/clang-offload-bundler"

const MIOPEN_CACHE_DIR = "~/.cache/miopen/"

const MIOPEN_USE_SQLITE_PERFDB = 0

const MIOPEN_NDEBUG = 0

const MIOPEN_ALLOC_BUFFERS = 0

const HIP_PACKAGE_VERSION_FLAT = (HIP_PACKAGE_VERSION_MAJOR * Culonglong(1000) +
                                  HIP_PACKAGE_VERSION_MINOR) * 1000000 +
                                 HIP_PACKAGE_VERSION_PATCH

const MIOPEN_ROCBLAS_VERSION_MAJOR = 5

const MIOPEN_ROCBLAS_VERSION_MINOR = 8

const MIOPEN_ROCBLAS_VERSION_PATCH = 0

const MIOPEN_ROCBLAS_VERSION_FLAT = (MIOPEN_ROCBLAS_VERSION_MAJOR * 1000 +
                                     MIOPEN_ROCBLAS_VERSION_MINOR) * 1000 +
                                    MIOPEN_ROCBLAS_VERSION_PATCH

const MIOPEN_HIPBLASLT_VERSION_MAJOR = 1

const MIOPEN_HIPBLASLT_VERSION_MINOR = 5

const MIOPEN_HIPBLASLT_VERSION_PATCH = 0

const MIOPEN_HIPBLASLT_VERSION_FLAT = (MIOPEN_HIPBLASLT_VERSION_MAJOR * 1000 +
                                       MIOPEN_HIPBLASLT_VERSION_MINOR) * 1000 +
                                      MIOPEN_HIPBLASLT_VERSION_PATCH

const MIOPEN_GOLDEN_DB_VERSION = 21

# Skipping MacroDefinition: MIOPEN_EXPORT __attribute__ ( ( visibility ( "default" ) ) )

# Skipping MacroDefinition: MIOPEN_NO_EXPORT __attribute__ ( ( visibility ( "hidden" ) ) )

# Skipping MacroDefinition: MIOPEN_DEPRECATED __attribute__ ( ( __deprecated__ ) )

# Skipping MacroDefinition: MIOPEN_INTERNALS_EXPORT __attribute__ ( ( visibility ( "default" ) ) )

# Skipping MacroDefinition: MIOPEN_INTERNALS_NO_EXPORT __attribute__ ( ( visibility ( "hidden" ) ) )

# Skipping MacroDefinition: MIOPEN_INTERNALS_DEPRECATED __attribute__ ( ( __deprecated__ ) )

const MIOPEN_API_VERSION_REDUCE_TENSOR = 1

const MIOPEN_VERSION_MAJOR = 3

const MIOPEN_VERSION_MINOR = 6

const MIOPEN_VERSION_PATCH = 2
