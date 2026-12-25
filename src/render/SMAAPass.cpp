#include <donut/render/SMAAPass.h>
#include <donut/engine/FramebufferFactory.h>
#include <donut/engine/ShaderFactory.h>
#include <donut/engine/CommonRenderPasses.h>
#include <donut/engine/View.h>
#include <donut/render/AreaTex.h>
#include <donut/render/SearchTex.h>

using namespace donut::math;

#include <nvrhi/utils.h>
#include <assert.h>
#include <string>
#include <vector>

using namespace donut::engine;
using namespace donut::render;

struct SMAAConstantsAligned
{
	float4 subsampleIndices;
	float4 rtMetrics;
	float      padding[56];
};

// Edge detection must see gamma-encoded colour (SMAA.hlsl: "colorTexGamma"), while blending reads the same texture
// through its sRGB view. An sRGB texture created typeless can be read both ways.
static nvrhi::Format EdgeDetectionFormat(nvrhi::ITexture* color)
{
	const nvrhi::TextureDesc& desc = color->getDesc();
	if (desc.format == nvrhi::Format::SRGBA8_UNORM && desc.isTypeless)
		return nvrhi::Format::RGBA8_UNORM;
	if (desc.format == nvrhi::Format::SBGRA8_UNORM && desc.isTypeless)
		return nvrhi::Format::BGRA8_UNORM;
	assert(desc.format != nvrhi::Format::SRGBA8_UNORM && desc.format != nvrhi::Format::SBGRA8_UNORM);	// make it typeless
	return nvrhi::Format::UNKNOWN;
}

SMAAPass::SMAAPass(
	nvrhi::IDevice* device,
	nvrhi::ICommandList* commandList,
	std::shared_ptr<ShaderFactory> shaderFactory,
	std::shared_ptr<CommonRenderPasses> commonPasses,
	const ICompositeView& compositeView,
	const CreateParameters& params
)
	: m_CommonPasses(commonPasses)
	, m_FrameIndex(0)
	, m_Device(device)
	, m_EdgesBuffer(params.edgesBuffer)
	, m_WeightsBuffer(params.weightsBuffer)
	, m_BlendBuffer(params.blendBuffer)
	, m_BlendTex(params.blendTex)
	, m_ResolveBuffer1(params.resolveBuffer1)
	, m_ResolveBuffer2(params.resolveBuffer2)
	, m_ResolveTex1(params.resolveTex1)
	, m_ResolveTex2(params.resolveTex2)
{
	const nvrhi::TextureDesc& feedback1Desc = params.resolveTex1->getDesc();
	const nvrhi::TextureDesc& feedback2Desc = params.resolveTex2->getDesc();

	assert(feedback1Desc.width == feedback2Desc.width);
	assert(feedback1Desc.height == feedback2Desc.height);
	assert(feedback1Desc.format == feedback2Desc.format);


	//Shaders, compiled for the quality preset (SMAA_QUALITY 0-3 = SMAA_PRESET_LOW, MEDIUM, HIGH, ULTRA)
	std::vector<engine::ShaderMacro> macros = { engine::ShaderMacro("SMAA_QUALITY", std::to_string(int(params.quality))) };
	m_VSEdgeDetection = shaderFactory->CreateAutoShader("donut/passes/smaa_shaders.hlsl", "EdgeDetectionVS", DONUT_MAKE_PLATFORM_SHADER(g_smaa_edge_vs), &macros, nvrhi::ShaderType::Vertex);
	m_PSEdgeDetection = shaderFactory->CreateAutoShader("donut/passes/smaa_shaders.hlsl", "EdgeDetectionPS", DONUT_MAKE_PLATFORM_SHADER(g_smaa_edge_ps), &macros, nvrhi::ShaderType::Pixel);

	m_VSWeightsCalc = shaderFactory->CreateAutoShader("donut/passes/smaa_shaders.hlsl", "WeightsCalcVS", DONUT_MAKE_PLATFORM_SHADER(g_smaa_weights_vs), &macros, nvrhi::ShaderType::Vertex);
	m_PSWeightsCalc = shaderFactory->CreateAutoShader("donut/passes/smaa_shaders.hlsl", "WeightsCalcPS", DONUT_MAKE_PLATFORM_SHADER(g_smaa_weights_ps), &macros, nvrhi::ShaderType::Pixel);

	m_VSNeighborBlend = shaderFactory->CreateAutoShader("donut/passes/smaa_shaders.hlsl", "NeighborBlendVS", DONUT_MAKE_PLATFORM_SHADER(g_smaa_blend_vs), &macros, nvrhi::ShaderType::Vertex);
	m_PSNeighborBlend = shaderFactory->CreateAutoShader("donut/passes/smaa_shaders.hlsl", "NeighborBlendPS", DONUT_MAKE_PLATFORM_SHADER(g_smaa_blend_ps), &macros, nvrhi::ShaderType::Pixel);

	m_VSTemporalResolve = shaderFactory->CreateAutoShader("donut/passes/smaa_shaders.hlsl", "TemporalResolveVS", DONUT_MAKE_PLATFORM_SHADER(g_smaa_resolve_vs), &macros, nvrhi::ShaderType::Vertex);
	m_PSTemporalResolve = shaderFactory->CreateAutoShader("donut/passes/smaa_shaders.hlsl", "TemporalResolvePS", DONUT_MAKE_PLATFORM_SHADER(g_smaa_resolve_ps), &macros, nvrhi::ShaderType::Pixel);

	//Constant Buffer
	nvrhi::BufferDesc constantBufferDesc;
	constantBufferDesc.byteSize = sizeof(SMAAConstantsAligned);
	constantBufferDesc.debugName = "SMAAConstantBuffer";
	constantBufferDesc.keepInitialState = true;
	constantBufferDesc.initialState = nvrhi::ResourceStates::ConstantBuffer;
	constantBufferDesc.isConstantBuffer = true;

	m_ConstantBuffer = m_Device->createBuffer(constantBufferDesc);

	//Load precomputed textures
		//Area Texture
	{
		nvrhi::TextureDesc textureDesc;
		textureDesc.format = nvrhi::Format::RG8_UNORM;
		textureDesc.isRenderTarget = false;
		textureDesc.width = AREATEX_WIDTH;
		textureDesc.height = AREATEX_HEIGHT;
		textureDesc.dimension = nvrhi::TextureDimension::Texture2D;
		textureDesc.initialState = nvrhi::ResourceStates::ShaderResource;
		textureDesc.keepInitialState = true;
		textureDesc.debugName = "Area Texture";
		textureDesc.sampleCount = 1;

		m_AreaTexture = m_Device->createTexture(textureDesc);

		commandList->open();
		commandList->writeTexture(m_AreaTexture, 0, 0, areaTexBytes, AREATEX_PITCH);
		commandList->close();
		m_Device->executeCommandList(commandList);
	}

	//Search Texture
	{
		nvrhi::TextureDesc textureDesc;
		textureDesc.format = nvrhi::Format::R8_UNORM;
		textureDesc.isRenderTarget = false;
		textureDesc.width = SEARCHTEX_WIDTH;
		textureDesc.height = SEARCHTEX_HEIGHT;
		textureDesc.dimension = nvrhi::TextureDimension::Texture2D;
		textureDesc.initialState = nvrhi::ResourceStates::ShaderResource;
		textureDesc.keepInitialState = true;
		textureDesc.debugName = "Search Texture";
		textureDesc.sampleCount = 1;

		m_SearchTexture = m_Device->createTexture(textureDesc);

		commandList->open();
		commandList->writeTexture(m_SearchTexture, 0, 0, searchTexBytes, SEARCHTEX_PITCH);
		commandList->close();
		m_Device->executeCommandList(commandList);
	}

	//Bindings
	{ //Shared
		nvrhi::BindingSetDesc bindingSetDesc;
		bindingSetDesc.bindings =
		{
			nvrhi::BindingSetItem::ConstantBuffer(0, m_ConstantBuffer),
			nvrhi::BindingSetItem::Sampler(0, m_CommonPasses->m_LinearClampSampler),
			nvrhi::BindingSetItem::Sampler(1, m_CommonPasses->m_PointClampSampler),
		};

		nvrhi::utils::CreateBindingSetAndLayout(device, nvrhi::ShaderType::AllGraphics, 0, bindingSetDesc, m_BindingLayoutShared, m_BindingSetShared);
	}

	{ //Edge Detection
		nvrhi::BindingSetDesc bindingSetDesc;
		bindingSetDesc.bindings =
		{
			nvrhi::BindingSetItem::Texture_SRV(0, params.unresolvedColor, EdgeDetectionFormat(params.unresolvedColor)), // colorTexGamma
		};

		nvrhi::utils::CreateBindingSetAndLayout(device, nvrhi::ShaderType::AllGraphics, 0, bindingSetDesc, m_BindingLayoutEdgeDetection, m_BindingSetEdgeDetection);

		if (params.unresolvedColorSample1)
		{
			bindingSetDesc.bindings[0] = nvrhi::BindingSetItem::Texture_SRV(0, params.unresolvedColorSample1, EdgeDetectionFormat(params.unresolvedColorSample1));
			m_BindingSetEdgeDetection1 = device->createBindingSet(bindingSetDesc, m_BindingLayoutEdgeDetection);
		}
	}

	{ //Weights Calculation
		nvrhi::BindingSetDesc bindingSetDesc;
		bindingSetDesc.bindings =
		{
			nvrhi::BindingSetItem::Texture_SRV(0, params.edgesTexture), // edgesTex
			nvrhi::BindingSetItem::Texture_SRV(1, m_AreaTexture), // areaTex
			nvrhi::BindingSetItem::Texture_SRV(2, m_SearchTexture), // searchTex
		};

		nvrhi::utils::CreateBindingSetAndLayout(device, nvrhi::ShaderType::AllGraphics, 0, bindingSetDesc, m_BindingLayoutWeightsCalc, m_BindingSetWeightsCalc);
	}

	{ //Neighbor Blend
		nvrhi::BindingSetDesc bindingSetDesc;
		bindingSetDesc.bindings =
		{
			nvrhi::BindingSetItem::Texture_SRV(0, params.unresolvedColor), // colorTex
			nvrhi::BindingSetItem::Texture_SRV(1, params.weightsTexture), // blendTex
			nvrhi::BindingSetItem::Texture_SRV(2, params.motionVectorsTex), // motionVectorsTex
		};

		nvrhi::utils::CreateBindingSetAndLayout(device, nvrhi::ShaderType::AllGraphics, 0, bindingSetDesc, m_BindingLayoutNeighborBlend, m_BindingSetNeighborBlend);

		if (params.unresolvedColorSample1)
		{
			bindingSetDesc.bindings[0] = nvrhi::BindingSetItem::Texture_SRV(0, params.unresolvedColorSample1);
			m_BindingSetNeighborBlend1 = device->createBindingSet(bindingSetDesc, m_BindingLayoutNeighborBlend);
		}
	}

	{ //Temporal Resolve
		nvrhi::BindingLayoutDesc bindingLayoutDesc;
		bindingLayoutDesc.visibility = nvrhi::ShaderType::AllGraphics;
		bindingLayoutDesc.bindings = {
			nvrhi::BindingLayoutItem::Texture_SRV(0),
			nvrhi::BindingLayoutItem::Texture_SRV(1),
			nvrhi::BindingLayoutItem::Texture_SRV(2),
		};

		m_BindingLayoutResolve = device->createBindingLayout(bindingLayoutDesc);

		nvrhi::BindingSetDesc bindingSetDesc;
		bindingSetDesc.bindings =
		{
			nvrhi::BindingSetItem::Texture_SRV(0, params.blendTex), // currentFrameTex
			nvrhi::BindingSetItem::Texture_SRV(1, params.resolveTex1), // previousFrameTex
			nvrhi::BindingSetItem::Texture_SRV(2, params.motionVectorsTex), // motionVectorsTex
		};
		m_BindingSetResolveA = device->createBindingSet(bindingSetDesc, m_BindingLayoutResolve);

		bindingSetDesc.bindings[1].resourceHandle = params.resolveTex2;
		m_BindingSetResolveB = device->createBindingSet(bindingSetDesc, m_BindingLayoutResolve);
	}

	//PSOs
	{ //Edges
		nvrhi::GraphicsPipelineDesc psoDesc;
		psoDesc.VS = m_VSEdgeDetection;
		psoDesc.PS = m_PSEdgeDetection;
		psoDesc.bindingLayouts = { m_BindingLayoutShared, m_BindingLayoutEdgeDetection };
		psoDesc.primType = nvrhi::PrimitiveType::TriangleList;
		psoDesc.renderState.rasterState.setCullNone();
		psoDesc.renderState.depthStencilState.depthTestEnable = false;
		psoDesc.renderState.depthStencilState.stencilEnable = false;

		nvrhi::FramebufferInfo framebufferInfo = m_EdgesBuffer->GetFramebufferInfo();

		m_EdgesPSO = device->createGraphicsPipeline(psoDesc, framebufferInfo);
	}

	{ //Weights
		nvrhi::GraphicsPipelineDesc psoDesc;
		psoDesc.VS = m_VSWeightsCalc;
		psoDesc.PS = m_PSWeightsCalc;
		psoDesc.bindingLayouts = { m_BindingLayoutShared, m_BindingLayoutWeightsCalc };
		psoDesc.primType = nvrhi::PrimitiveType::TriangleStrip;
		psoDesc.renderState.rasterState.setCullNone();
		psoDesc.renderState.depthStencilState.depthTestEnable = false;
		psoDesc.renderState.depthStencilState.stencilEnable = false;

		nvrhi::FramebufferInfo framebufferInfo = m_WeightsBuffer->GetFramebufferInfo();

		m_WeightsPSO = device->createGraphicsPipeline(psoDesc, framebufferInfo);
	}

	{ //Blend
		nvrhi::GraphicsPipelineDesc psoDesc;
		psoDesc.VS = m_VSNeighborBlend;
		psoDesc.PS = m_PSNeighborBlend;
		psoDesc.bindingLayouts = { m_BindingLayoutShared, m_BindingLayoutNeighborBlend };
		psoDesc.primType = nvrhi::PrimitiveType::TriangleStrip;
		psoDesc.renderState.rasterState.setCullNone();
		psoDesc.renderState.depthStencilState.depthTestEnable = false;
		psoDesc.renderState.depthStencilState.stencilEnable = false;

		nvrhi::FramebufferInfo framebufferInfo = m_BlendBuffer->GetFramebufferInfo();
		m_BlendPSO = device->createGraphicsPipeline(psoDesc, framebufferInfo);

		// S2x: "The second run should alpha blend with the existing final buffer using a blending factor of 0.5"
		psoDesc.renderState.blendState.targets[0].enableBlend()
			.setSrcBlend(nvrhi::BlendFactor::ConstantColor).setDestBlend(nvrhi::BlendFactor::OneMinusConstantColor)
			.setSrcBlendAlpha(nvrhi::BlendFactor::ConstantColor).setDestBlendAlpha(nvrhi::BlendFactor::OneMinusConstantColor);
		m_BlendHalfPSO = device->createGraphicsPipeline(psoDesc, framebufferInfo);
	}

	{ //Resolve
		nvrhi::GraphicsPipelineDesc psoDesc;
		psoDesc.VS = m_VSTemporalResolve;
		psoDesc.PS = m_PSTemporalResolve;
		psoDesc.bindingLayouts = { m_BindingLayoutShared, m_BindingLayoutResolve };
		psoDesc.primType = nvrhi::PrimitiveType::TriangleStrip;
		psoDesc.renderState.rasterState.setCullNone();
		psoDesc.renderState.depthStencilState.depthTestEnable = false;
		psoDesc.renderState.depthStencilState.stencilEnable = false;

		nvrhi::FramebufferInfo framebufferInfo = m_ResolveBuffer1->GetFramebufferInfo();

		m_ResolvePSO = device->createGraphicsPipeline(psoDesc, framebufferInfo);
	}

}

void donut::render::SMAAPass::Resolve(nvrhi::ICommandList* commandList, const engine::ICompositeView& compositeView, bool temporal, bool spatial)
{
	assert(m_EdgesPSO);
	assert(m_WeightsPSO);
	assert(m_BlendPSO);
	assert(!spatial || m_BindingSetEdgeDetection1);	// S2x and 4x need unresolvedColorSample1
	spatial = spatial && m_BindingSetEdgeDetection1;

	commandList->beginMarker("SMAA");
	for (uint viewIndex = 0; viewIndex < compositeView.GetNumChildViews(ViewType::PLANAR); viewIndex++)
	{
		const IView* view = compositeView.GetChildView(ViewType::PLANAR, viewIndex);

		const nvrhi::ViewportState viewportState = view->GetViewportState();

		assert(viewportState.viewports.size() == 1);

		const nvrhi::Viewport& inputViewport = viewportState.viewports[0];

		// One full SMAA 1x pipeline per sample: once, or for S2x and 4x on each of the two separated samples
		for (int sample = 0; sample < (spatial ? 2 : 1); sample++)
		{
		SMAAConstantsAligned smaaConstants;
		// Subsample indices, from SMAA.hlsl (@SUBSAMPLE_INDICES and the 4x table): 0 for SMAA 1x; for T2x, (1, 1, 1, 0) and
		// (2, 2, 2, 0) on alternate frames, paired with the jitter that GetCurrentPixelOffset returns; for S2x, the same per
		// MSAA sample; for 4x, per frame and sample
		static const float4 indices4x[2][2] = {
			{ float4(5.f, 3.f, 1.f, 3.f), float4(4.f, 6.f, 2.f, 3.f) },
			{ float4(3.f, 5.f, 1.f, 4.f), float4(6.f, 4.f, 2.f, 4.f) } };
		if (temporal && spatial)
			smaaConstants.subsampleIndices = indices4x[m_FrameIndex][sample];
		else if (temporal || spatial)
			smaaConstants.subsampleIndices = (spatial ? sample : m_FrameIndex) == 0 ? float4(1.f, 1.f, 1.f, 0.f) : float4(2.f, 2.f, 2.f, 0.f);
		else
			smaaConstants.subsampleIndices = float4(0.f);

		smaaConstants.rtMetrics = float4(
			1.0f / inputViewport.width(), 1.0f / inputViewport.height(),
			inputViewport.width(), inputViewport.height()
		);

		commandList->writeBuffer(m_ConstantBuffer, &smaaConstants, sizeof(SMAAConstantsAligned));

		//Edge Detection
		{
			nvrhi::GraphicsState state;
			state.pipeline = m_EdgesPSO;
			state.framebuffer = m_EdgesBuffer->GetFramebuffer(*view);
			state.bindings = { m_BindingSetShared, sample == 0 ? m_BindingSetEdgeDetection : m_BindingSetEdgeDetection1 };
			state.viewport = viewportState;
			commandList->setGraphicsState(state);

			nvrhi::DrawArguments args;
			args.instanceCount = 1;
			args.vertexCount = 3;
			commandList->draw(args);
		}

		//Weights Calculation
		{
			nvrhi::GraphicsState state;
			state.pipeline = m_WeightsPSO;
			state.framebuffer = m_WeightsBuffer->GetFramebuffer(*view);
			state.bindings = { m_BindingSetShared, m_BindingSetWeightsCalc };
			state.viewport = viewportState;
			commandList->setGraphicsState(state);

			nvrhi::DrawArguments args;
			args.instanceCount = 1;
			args.vertexCount = 3;
			commandList->draw(args);
		}

		//Blending
		{
			nvrhi::GraphicsState state;
			state.pipeline = sample == 0 ? m_BlendPSO : m_BlendHalfPSO;
			state.framebuffer = m_BlendBuffer->GetFramebuffer(*view);
			state.bindings = { m_BindingSetShared, sample == 0 ? m_BindingSetNeighborBlend : m_BindingSetNeighborBlend1 };
			state.viewport = viewportState;
			state.blendConstantColor = nvrhi::Color(0.5f);
			commandList->setGraphicsState(state);

			nvrhi::DrawArguments args;
			args.instanceCount = 1;
			args.vertexCount = 3;
			commandList->draw(args);
		}
		}

		//Resolve Temporally
		if (temporal)
		{
			nvrhi::IBindingSet* currentResolveSet = (m_FrameIndex == 0) ? m_BindingSetResolveA : m_BindingSetResolveB;
			nvrhi::IFramebuffer* currentTarget = (m_FrameIndex == 0) ? m_ResolveBuffer2->GetFramebuffer(*view) : m_ResolveBuffer1->GetFramebuffer(*view);

			nvrhi::GraphicsState state;
			state.pipeline = m_ResolvePSO;
			state.framebuffer = currentTarget;
			state.bindings = { m_BindingSetShared, currentResolveSet };
			state.viewport = viewportState;

			commandList->setGraphicsState(state);

			nvrhi::DrawArguments args;
			args.vertexCount = 3;
			commandList->draw(args);
		}
	}
	commandList->endMarker();

}

nvrhi::ITexture* SMAAPass::GetOutput(bool temporal) const
{
	if (!temporal)
		return m_BlendTex;
	return (m_FrameIndex == 0) ? m_ResolveTex2 : m_ResolveTex1;
}

void SMAAPass::AdvanceFrame()
{
	m_FrameIndex = (m_FrameIndex + 1) % 2;
}

float2 SMAAPass::GetCurrentPixelOffset(bool spatial)
{
	// SMAA 4x: camera jitter (0.125, 0.125) on frame 0, (-0.125, -0.125) on frame 1, y up; converted as below
	if (spatial)
		return (m_FrameIndex == 0) ? float2(-0.125f, 0.125f) : float2(0.125f, -0.125f);

	// SMAA.hlsl's T2x table: camera jitter (0.25, -0.25) with subsample indices (1, 1, 1, 0), (-0.25, 0.25) with
	// (2, 2, 2, 0), y up. Donut's offset moves the image, opposite to the camera, with y down. Of the four pairings
	// tried, this one removed the most edge error against MSAA 8x.
	return (m_FrameIndex == 0) ? float2(-0.25f, -0.25f) : float2(0.25f, 0.25f);

}