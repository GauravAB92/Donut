/*
* Copyright (c) 2014-2024, NVIDIA CORPORATION. All rights reserved.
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

#include <donut/engine/View.h>
#include <donut/engine/SceneTypes.h>
#include <donut/render/GeometryPasses.h>
#include <memory>
#include <mutex>
#include <unordered_map>
#include <donut/render/ForwardShadingPass.h>

namespace donut::engine
{
    class ShaderFactory;
    class Light;
    class CommonRenderPasses;
    class FramebufferFactory;
    class MaterialBindingCache;
    struct Material;
    struct LightProbe;
}

namespace donut::render
{
    struct ERAAPassPipelineKey
    {
        engine::MaterialDomain domain  = engine::MaterialDomain::Opaque;
        nvrhi::RasterCullMode cullMode = nvrhi::RasterCullMode::Back;
        
        bool frontCounterClockwise = false;
        bool reverseDepth = false;
        nvrhi::VariableRateShadingState shadingRateState{};

        bool operator==(const ERAAPassPipelineKey& other) const
        {
            return domain == other.domain &&
                cullMode == other.cullMode &&
                frontCounterClockwise == other.frontCounterClockwise &&
                reverseDepth == other.reverseDepth &&
                shadingRateState == other.shadingRateState;
        }

        bool operator!=(const ERAAPassPipelineKey& other) const
        {
            return !(*this == other);
        }
    };
}

namespace std
{
  

    template<> struct hash<donut::render::ERAAPassPipelineKey>
    {
        std::size_t operator()(donut::render::ERAAPassPipelineKey const& key) const noexcept
        {
            size_t hash = 0;
            nvrhi::hash_combine(hash, key.domain);
            nvrhi::hash_combine(hash, key.cullMode);
            nvrhi::hash_combine(hash, key.frontCounterClockwise);
            nvrhi::hash_combine(hash, key.reverseDepth);
            nvrhi::hash_combine(hash, key.shadingRateState);
            return hash;
        }
    };
}

namespace donut::render
{
    class ERAAPass : public IGeometryPass
    {
    public:

        class Context : public GeometryPassContext
        {
        public:
            nvrhi::BindingSetHandle shadingBindingSet;
            nvrhi::BindingSetHandle inputBindingSet;
            ERAAPassPipelineKey keyTemplate;

            uint32_t positionOffset = 0;
            uint32_t texCoordOffset = 0;
            uint32_t normalOffset = 0;
            uint32_t tangentOffset = 0;
        };

        struct CreateParameters
        {
            bool gsAdjacencyMode = false;
            bool trackLiveness = true;

            // Switches between loading vertex data through the Input Assembler (true) or buffer SRVs (false).
            // Using Buffer SRVs is often faster.
            bool useInputAssembler = false;
            bool showEdgeData      = false;

            uint32_t numConstantBufferVersions = 16;
        };

        struct ResolveParams
        {
            nvrhi::IFramebuffer* targetFramebuffer = nullptr;
            nvrhi::Viewport targetViewport;
            dm::box2 targetBox = dm::box2(0.f, 1.f);
            dm::box2 sourceBox = dm::box2(0.f, 1.f);
            uint32_t sourceArraySlice = 0;
            uint32_t sourceMip = 0;
            nvrhi::Format unResolvedTextureFormat       = nvrhi::Format::UNKNOWN;
            nvrhi::Format eraaOffsetsTextureFormat      = nvrhi::Format::RGBA32_FLOAT;
            
            //Input textures
            nvrhi::ITexture* unResolvedTexture = nullptr;
            nvrhi::ITexture* eraaOffsetsTexture = nullptr;

            // For HDR input: > 0 blends with a reversible tone mapper applied to color * exposure, see reversible_tonemap.hlsli
            float reversibleExposure = 0.f;
        };

    protected:
        nvrhi::DeviceHandle m_Device;
        nvrhi::InputLayoutHandle m_InputLayout;
        nvrhi::ShaderHandle m_VertexShader;
        nvrhi::ShaderHandle m_PixelShader;
        nvrhi::ShaderHandle m_PixelShaderTransmissive;
        nvrhi::ShaderHandle m_GeometryShader;
        nvrhi::ShaderHandle m_RectVS;
		nvrhi::ShaderHandle m_EraaResolvePS;
        nvrhi::SamplerHandle m_ShadowSampler;
        nvrhi::BindingLayoutHandle m_ViewBindingLayout;
        nvrhi::BindingSetHandle m_ViewBindingSet;
        nvrhi::BindingLayoutHandle m_ShadingBindingLayout;
        nvrhi::BindingLayoutHandle m_InputBindingLayout;
        nvrhi::BindingLayoutHandle m_ResolveBindingLayout;

        engine::ViewType::Enum m_SupportedViewTypes = engine::ViewType::PLANAR;
        nvrhi::BufferHandle m_ForwardViewCB;
        nvrhi::BufferHandle m_ForwardLightCB;
        nvrhi::BindingSetHandle m_ShaderBindingSet;

		nvrhi::GraphicsPipelineHandle m_ResolvePipeline;
		nvrhi::FramebufferInfo m_ResolveFramebufferInfo;

		bool m_UseGSAdjacency = false;
        bool m_TrackLiveness = true;
        bool m_IsDX11 = false;
        bool m_UseInputAssembler = false;
        std::mutex m_Mutex;

        std::unordered_map<ERAAPassPipelineKey, nvrhi::GraphicsPipelineHandle>  m_Pipelines;
        std::unordered_map<const engine::BufferGroup*, nvrhi::BindingSetHandle> m_InputBindingSets;

        std::shared_ptr<engine::CommonRenderPasses> m_CommonPasses;
     
        virtual nvrhi::ShaderHandle CreateVertexShader(engine::ShaderFactory& shaderFactory, const CreateParameters& params);
        virtual nvrhi::ShaderHandle CreateGeometryShader(engine::ShaderFactory& shaderFactory, const CreateParameters& params);
        virtual nvrhi::ShaderHandle CreatePixelShader(engine::ShaderFactory& shaderFactory, const CreateParameters& params, bool transmissiveMaterial);
        virtual nvrhi::InputLayoutHandle CreateInputLayout(nvrhi::IShader* vertexShader, const CreateParameters& params);
        virtual nvrhi::BindingLayoutHandle CreateViewBindingLayout();
        virtual nvrhi::BindingSetHandle CreateViewBindingSet();
        virtual nvrhi::BindingLayoutHandle CreateShadingBindingLayout();
        virtual nvrhi::BindingLayoutHandle CreateInputBindingLayout();
        virtual nvrhi::BindingSetHandle CreateInputBindingSet(const engine::BufferGroup* bufferGroup);
        virtual nvrhi::GraphicsPipelineHandle CreateGraphicsPipeline(ERAAPassPipelineKey const& key, nvrhi::FramebufferInfo const& framebufferInfo);
        nvrhi::BindingSetHandle GetOrCreateInputBindingSet(const engine::BufferGroup* bufferGroup);

    public:
        ERAAPass(
            nvrhi::IDevice* device,
            std::shared_ptr<engine::CommonRenderPasses> commonPasses);

            void Init(
            engine::ShaderFactory& shaderFactory,
            const CreateParameters& params);

        void ResetBindingCache();

        void CreateShadingBindingSet(
            nvrhi::ITexture* eraaReadOffsets,
            nvrhi::ITexture* eraaWriteOffsets,
            nvrhi::ITexture* depthReadTexture,
            nvrhi::ITexture* depthWriteTexture,
            nvrhi::ITexture* eraaReadTexture,
            nvrhi::ITexture* eraaWriteTexture,
            nvrhi::ITexture* rangeReadTexture,
            nvrhi::ITexture* rangeWriteTexture);

		void Resolve(nvrhi::ICommandList* commandList, const ResolveParams& params);

        // IGeometryPass implementation

        [[nodiscard]] engine::ViewType::Enum GetSupportedViewTypes() const override;
        void SetupView(GeometryPassContext& context, nvrhi::ICommandList* commandList, const engine::IView* view, const engine::IView* viewPrev) override;
        bool SetupMaterial(GeometryPassContext& context, const engine::Material* material, nvrhi::RasterCullMode cullMode, nvrhi::GraphicsState& state) override;
        void SetupInputBuffers(GeometryPassContext& context, const engine::BufferGroup* buffers, nvrhi::GraphicsState& state) override;
        void SetPushConstants(GeometryPassContext& context, nvrhi::ICommandList* commandList, nvrhi::GraphicsState& state, nvrhi::DrawArguments& args) override;

    };

}
