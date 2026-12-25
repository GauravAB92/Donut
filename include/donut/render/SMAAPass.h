#pragma once

#include <donut/core/math/math.h>
#include <nvrhi/nvrhi.h>
#include <memory>
#include <unordered_map>

namespace donut::engine
{
	class ShaderFactory;
	class ShadowMap;
	class CommonRenderPasses;
	class FramebufferFactory;
	class ICompositeView;
}

namespace donut::render
{
	// SMAA.hlsl's quality presets
	enum class SMAAQuality { Low, Medium, High, Ultra };

	class SMAAPass
	{
	private:
		std::shared_ptr<engine::CommonRenderPasses>		m_CommonPasses;

		std::shared_ptr<engine::FramebufferFactory>		m_EdgesBuffer;
		std::shared_ptr<engine::FramebufferFactory>		m_WeightsBuffer;
		std::shared_ptr<engine::FramebufferFactory>		m_BlendBuffer;
		std::shared_ptr<engine::FramebufferFactory>		m_ResolveBuffer1;
		std::shared_ptr<engine::FramebufferFactory>		m_ResolveBuffer2;


		nvrhi::TextureHandle							m_AreaTexture;
		nvrhi::TextureHandle							m_SearchTexture;
		nvrhi::TextureHandle							m_BlendTex;
		nvrhi::TextureHandle							m_ResolveTex1;
		nvrhi::TextureHandle							m_ResolveTex2;

		nvrhi::BufferHandle								m_ConstantBuffer;

		nvrhi::GraphicsPipelineHandle 			m_EdgesPSO;
		nvrhi::GraphicsPipelineHandle			m_WeightsPSO;
		nvrhi::GraphicsPipelineHandle			m_BlendPSO;
		nvrhi::GraphicsPipelineHandle			m_BlendHalfPSO;		// S2x and 4x: the second sample, blended at 0.5
		nvrhi::GraphicsPipelineHandle			m_ResolvePSO;


		nvrhi::ShaderHandle						m_VSEdgeDetection;
		nvrhi::ShaderHandle						m_PSEdgeDetection;

		nvrhi::ShaderHandle						m_VSWeightsCalc;
		nvrhi::ShaderHandle						m_PSWeightsCalc;

		nvrhi::ShaderHandle						m_VSNeighborBlend;
		nvrhi::ShaderHandle						m_PSNeighborBlend;

		nvrhi::ShaderHandle						m_VSTemporalResolve;
		nvrhi::ShaderHandle						m_PSTemporalResolve;

		nvrhi::BindingLayoutHandle				m_BindingLayoutShared;
		nvrhi::BindingSetHandle					m_BindingSetShared;

		nvrhi::BindingLayoutHandle				m_BindingLayoutEdgeDetection;
		nvrhi::BindingSetHandle					m_BindingSetEdgeDetection;
		nvrhi::BindingSetHandle					m_BindingSetEdgeDetection1;		// S2x and 4x: sample 1

		nvrhi::BindingLayoutHandle				m_BindingLayoutWeightsCalc;
		nvrhi::BindingSetHandle					m_BindingSetWeightsCalc;

		nvrhi::BindingLayoutHandle				m_BindingLayoutNeighborBlend;
		nvrhi::BindingSetHandle					m_BindingSetNeighborBlend;
		nvrhi::BindingSetHandle					m_BindingSetNeighborBlend1;		// S2x and 4x: sample 1

		nvrhi::BindingLayoutHandle				m_BindingLayoutResolve;
		nvrhi::BindingSetHandle					m_BindingSetResolveA;
		nvrhi::BindingSetHandle					m_BindingSetResolveB;

		nvrhi::DeviceHandle						m_Device;


	public:
		struct CreateParameters
		{
			nvrhi::ITexture* unresolvedColor = nullptr;			// SMAA S2x and 4x: sample 0 of the MSAA 2x image, tone mapped
			nvrhi::ITexture* unresolvedColorSample1 = nullptr;	// SMAA S2x and 4x only: sample 1, tone mapped
			SMAAQuality quality = SMAAQuality::High;
			nvrhi::ITexture* edgesTexture = nullptr;
			nvrhi::ITexture* weightsTexture = nullptr;
			nvrhi::ITexture* motionVectorsTex = nullptr;
			nvrhi::ITexture* blendTex = nullptr;
			nvrhi::ITexture* resolveTex1 = nullptr;
			nvrhi::ITexture* resolveTex2 = nullptr;

			std::shared_ptr<engine::FramebufferFactory>		edgesBuffer;
			std::shared_ptr<engine::FramebufferFactory>		weightsBuffer;
			std::shared_ptr<engine::FramebufferFactory>		blendBuffer;
			std::shared_ptr<engine::FramebufferFactory>		resolveBuffer1;
			std::shared_ptr<engine::FramebufferFactory>		resolveBuffer2;

		};

		SMAAPass(nvrhi::IDevice* device,
			nvrhi::ICommandList* commandList,
			std::shared_ptr<engine::ShaderFactory> shaderFactory,
			std::shared_ptr<engine::CommonRenderPasses> commonPasses,
			const engine::ICompositeView& compositeView,
			const CreateParameters& params);

		// The SMAA modes: 1x; T2x = temporal; S2x = spatial; 4x = both.
		// temporal: the view must be jittered by GetCurrentPixelOffset(spatial), and AdvanceFrame called each frame.
		// spatial: the scene is rendered with MSAA 2x in the standard sample pattern, and its two samples are tone mapped
		// separately into unresolvedColor and unresolvedColorSample1.
		void Resolve(
			nvrhi::ICommandList* commandList,
			const engine::ICompositeView& compositeView,
			bool temporal,
			bool spatial = false
		);


		// The texture the last Resolve wrote the anti-aliased image to: blendTex, or with 'temporal' one of resolveTex1 and
		// resolveTex2, which take turns
		nvrhi::ITexture* GetOutput(bool temporal) const;

		void AdvanceFrame();
		dm::float2 GetCurrentPixelOffset(bool spatial = false);

	private:
		int m_FrameIndex = 0;


	};
}
