/*
* Copyright (c) 2014-2021, NVIDIA CORPORATION. All rights reserved.
*
* Permission is hereby granted, free of charge, to any person obtaining a
* copy of this software and associated documentation files (the "Software"),
* to deal in the Software without restriction, including without limitation
* the rights to use, copy, modify, merge, publish, distribute, sublicense,
* and/or sell copies of the Software, and to permit persons to whom the
* Software is furnished to do so, subject to the following conditions:
*
* The above copyright notice and this permission notice shall be included in
* all copies or substantial portions of the Software.
*
* THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
* IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
* FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.  IN NO EVENT SHALL
* THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
* LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
* FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
* DEALINGS IN THE SOFTWARE.
*/

#pragma once

#include <nvrhi/nvrhi.h>
#include <cmath>
#include <donut/shaders/tonemap_curves.h>
#include <array>
#include <memory>
#include <unordered_map>

namespace donut::engine
{
    class ShaderFactory;
    class CommonRenderPasses;
    class FramebufferFactory;
    class ICompositeView;
}

namespace donut::render
{
    // The tone mapping operators. tonemap_curves.h says what each one is, and has the tone curve of each.
    enum class ToneMapOperator : uint32_t
    {
        Reinhard = TONEMAP_REINHARD,
        UnrealFilmic = TONEMAP_UNREAL_FILMIC,
        AcesHill = TONEMAP_ACES_HILL,
        AcesNarkowicz = TONEMAP_ACES_NARKOWICZ,
        Uncharted2 = TONEMAP_UNCHARTED2,
        Lottes = TONEMAP_LOTTES,
        Uchimura = TONEMAP_UCHIMURA,
        GT7 = TONEMAP_GT7,
        AgX = TONEMAP_AGX,
        KhronosNeutral = TONEMAP_KHRONOS_NEUTRAL,
        Linear = TONEMAP_LINEAR,
        Count = TONEMAP_COUNT
    };

    // An edited tone curve, as the table the shader reads in place of the operator's own curve: the value of the curve
    // (what tonecurves::TmcCurve returns for the operator) at TONE_CURVE_TABLE_SIZE values of x, see tonemap_curves.h
    typedef std::array<float, TONE_CURVE_TABLE_SIZE> ToneCurveTable;

    struct ToneMappingParameters
    {
        float histogramLowPercentile = 0.8f;
        float histogramHighPercentile = 0.95f;
        float eyeAdaptationSpeedUp = 1.f;
        float eyeAdaptationSpeedDown = 0.5f;
        float minAdaptedLuminance = 0.02f;
        float maxAdaptedLuminance = 0.5f;
        float exposureBias = -0.5f;
        float whitePoint = 3.f;
        bool enableColorLUT = true;
        ToneMapOperator toneOperator = ToneMapOperator::Reinhard;   // whitePoint is Reinhard's alone
        // An edited tone curve for toneOperator. Null: the operator's own curve. The table is not changed once it is
        // set here: an edit is a new table.
        std::shared_ptr<const ToneCurveTable> toneCurve;
    };

    class ToneMappingPass
    {
    private:

        nvrhi::DeviceHandle m_Device;
        nvrhi::ShaderHandle m_PixelShader;
        nvrhi::ShaderHandle m_HistogramComputeShader;
        nvrhi::ShaderHandle m_ExposureComputeShader;
        uint32_t m_HistogramBins;
        bool m_MultisampledSource;

        nvrhi::BufferHandle m_ToneMappingCB;
        nvrhi::BufferHandle m_HistogramBuffer;
        nvrhi::BufferHandle m_ExposureBuffer;
        float m_FrameTime = 0.f;

        nvrhi::TextureHandle m_ColorLUT;
        float m_ColorLUTSize = 0.f;

        nvrhi::BufferHandle m_ToneCurveBuffer;                          // the edited tone curve's table
        std::shared_ptr<const ToneCurveTable> m_ToneCurveInBuffer;      // the table it holds

        nvrhi::BindingLayoutHandle m_HistogramBindingLayout;
        nvrhi::ComputePipelineHandle m_HistogramPso;

        nvrhi::BindingLayoutHandle m_ExposureBindingLayout;
        nvrhi::BindingSetHandle m_ExposureBindingSet;
        nvrhi::ComputePipelineHandle m_ExposurePso;

        nvrhi::BindingLayoutHandle m_RenderBindingLayout;
        nvrhi::GraphicsPipelineHandle m_RenderPso;

        std::shared_ptr<engine::CommonRenderPasses> m_CommonPasses;
        std::shared_ptr<engine::FramebufferFactory> m_FramebufferFactory;

        std::unordered_map<nvrhi::ITexture*, nvrhi::BindingSetHandle> m_HistogramBindingSets;
        std::unordered_map<nvrhi::ITexture*, nvrhi::BindingSetHandle> m_RenderBindingSets;

    public:
        struct CreateParameters
        {
            bool isTextureArray = false;
            uint32_t histogramBins = 256;
            uint32_t numConstantBufferVersions = 16;
            nvrhi::IBuffer* exposureBufferOverride = nullptr;
            nvrhi::ITexture* colorLUT = nullptr;
            // With more than one sample (2, 4 or 8), Render() tone maps each sample before averaging.
            // The source is then supersampleFactor (1 or 2) times larger than the output in each direction.
            uint32_t sourceSampleCount = 1;
            uint32_t supersampleFactor = 1;
            // With sourceSampleCount 2 (and supersampleFactor 1): tone map the two samples into the framebuffer's
            // first two targets instead of averaging them, for SMAA S2x
            bool separateSamples = false;
        };

        ToneMappingPass(
            nvrhi::IDevice* device,
            std::shared_ptr<engine::ShaderFactory> shaderFactory,
            std::shared_ptr<engine::CommonRenderPasses> commonPasses,
            std::shared_ptr<engine::FramebufferFactory> framebufferFactory,
            const engine::ICompositeView& compositeView,
            const CreateParameters& params);

        // Only with a multisampled source: each sample becomes sample * sourceScale + addedLight before tone mapping.
        // addedLight is then required, and must be the same texture whenever the same sourceTexture is used.
        void Render(
            nvrhi::ICommandList* commandList,
            const ToneMappingParameters& params,
            const engine::ICompositeView& compositeView,
            nvrhi::ITexture* sourceTexture,
            nvrhi::ITexture* addedLight = nullptr,
            float sourceScale = 1.f);

        void SimpleRender(
            nvrhi::ICommandList* commandList,
            const ToneMappingParameters& params,
            const engine::ICompositeView& compositeView,
            nvrhi::ITexture* sourceTexture);

        nvrhi::BufferHandle GetExposureBuffer();

        // The factor applied to HDR colors ahead of the tone curve
        static float GetExposure(const ToneMappingParameters& params);
        // The part of it that is the operator's: the Unreal Filmic curve is made for less exposure than the others
        static float GetOperatorExposure(ToneMapOperator toneOperator);
        
        void AdvanceFrame(float frameTime);

        void ResetExposure(nvrhi::ICommandList* commandList, float initialExposure = 0.f);
        void ResetHistogram(nvrhi::ICommandList* commandList);
        void AddFrameToHistogram(nvrhi::ICommandList* commandList, const engine::ICompositeView& compositeView, nvrhi::ITexture* sourceTexture);
        void ComputeExposure(nvrhi::ICommandList* commandList, const ToneMappingParameters& params);
    };
}