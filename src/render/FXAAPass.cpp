#include <donut/render/FXAAPass.h>
#include <donut/engine/FramebufferFactory.h>
#include <donut/engine/ShaderFactory.h>
#include <donut/engine/CommonRenderPasses.h>
#include <donut/engine/View.h>

using namespace donut::math;

#include <donut/shaders/blit_cb.h>
#include <nvrhi/utils.h>
#include <assert.h>
#include <string>

using namespace donut::engine;
using namespace donut::render;

struct FXAAConstantsAligned
{
	BlitConstants base;
	float2  inverseScreenSize;
	float      padding[53];
};

FXAAPass::FXAAPass(nvrhi::IDevice* device, 
	std::shared_ptr<ShaderFactory> shaderFactory, 
	std::shared_ptr<CommonRenderPasses> commonPasses, 
	std::shared_ptr<FramebufferFactory> framebufferFactory,  
	const ICompositeView& compositeView,
	bool debugEdges,
	int preset)
	: m_Device(device),
	m_FramebufferFactory(framebufferFactory),
	m_CommonPasses(commonPasses)
{	
	//Constant Buffer creation
	nvrhi::BufferDesc constantBufferDesc;
	constantBufferDesc.byteSize = sizeof(FXAAConstantsAligned);
	constantBufferDesc.debugName = "FXAAConstantBuffer";
	constantBufferDesc.isConstantBuffer = true;
	constantBufferDesc.isVolatile = true;
	constantBufferDesc.maxVersions = engine::c_MaxRenderPassConstantBufferVersions;	// required for a volatile buffer: without it, NVRHI's validation layer (-debug) rejects the buffer

	m_ConstantBuffer = m_Device->createBuffer(constantBufferDesc);
	
	//Binding Layout
	nvrhi::BindingLayoutDesc layoutDesc;
	layoutDesc.visibility = nvrhi::ShaderType::AllGraphics;
	layoutDesc.bindings = {
		nvrhi::BindingLayoutItem::VolatileConstantBuffer(0),
		nvrhi::BindingLayoutItem::Texture_SRV(0),
		nvrhi::BindingLayoutItem::Sampler(0)
	};
	m_bindingLayout = m_Device->createBindingLayout(layoutDesc);

	//Build shaders
	std::vector<ShaderMacro> Macros;

	assert(IsValidPreset(preset));
	Macros.push_back(ShaderMacro("FXAA_DEBUG_EDGES", debugEdges ? "1" : "0"));
	Macros.push_back(ShaderMacro("FXAA_PRESET", std::to_string(IsValidPreset(preset) ? preset : 39)));
	m_VertexShader = shaderFactory->CreateAutoShader("donut/fxaa_rect_vs.hlsl", "main", DONUT_MAKE_PLATFORM_SHADER(g_fxaa_vs), nullptr, nvrhi::ShaderType::Vertex);
	m_PixelShader = shaderFactory->CreateAutoShader("donut/passes/fxaa_ps.hlsl", "FXAA_PS", DONUT_MAKE_PLATFORM_SHADER(g_fxaa_ps), &Macros, nvrhi::ShaderType::Pixel);

	//Create bilinear sampler
	nvrhi::SamplerDesc samplerDesc;
	samplerDesc.addressU = samplerDesc.addressV = samplerDesc.addressW = nvrhi::SamplerAddressMode::Clamp;
	samplerDesc.borderColor = nvrhi::Color(0.0f);

	samplerDesc.minFilter = true; // Enables Linear Minification
	samplerDesc.magFilter = true; // Enables Linear Magnification
	samplerDesc.mipFilter = false; // Enables Linear Mip-Sensing

	m_BilinearSampler = m_Device->createSampler(samplerDesc);

	//PSO
	nvrhi::GraphicsPipelineDesc pipelineDesc;
	pipelineDesc.VS = m_VertexShader;
	pipelineDesc.PS = m_PixelShader;
	pipelineDesc.bindingLayouts = { m_bindingLayout };
	pipelineDesc.primType = nvrhi::PrimitiveType::TriangleStrip;

	pipelineDesc.renderState.rasterState.setCullNone();
	pipelineDesc.renderState.depthStencilState.depthTestEnable = false;
	pipelineDesc.renderState.depthStencilState.stencilEnable = false;

	nvrhi::FramebufferInfo framebufferInfo = m_FramebufferFactory->GetFramebufferInfo();

	m_Pipeline = m_Device->createGraphicsPipeline(pipelineDesc, framebufferInfo);
}

bool FXAAPass::IsValidPreset(int preset)
{
	// The presets that FXAA 3.11 defines, and the Console version (0); DonutShaders.cfg compiles the same list
	return preset == 0 || (preset >= 10 && preset <= 15) || (preset >= 20 && preset <= 29) || preset == 39;
}

void FXAAPass::Resolve(nvrhi::ICommandList* commandList, const engine::ICompositeView& compositeView, nvrhi::ITexture* unresolvedColor)
{
	assert(m_Pipeline);

	const nvrhi::TextureDesc& unresolvedColorDesc = unresolvedColor->getDesc();

	//BindingSet
	nvrhi::BindingSetHandle& bindingSet = m_BindingSets[unresolvedColor];

	if (!bindingSet)
	{
		nvrhi::BindingSetDesc bindingSetDesc;
		bindingSetDesc.bindings = {
			nvrhi::BindingSetItem::ConstantBuffer(0, m_ConstantBuffer),
			nvrhi::BindingSetItem::Texture_SRV(0, unresolvedColor),
			nvrhi::BindingSetItem::Sampler(0, m_BilinearSampler)
		};

		bindingSet = m_Device->createBindingSet(bindingSetDesc, m_bindingLayout);
	}

	commandList->beginMarker("FXAA");

	for (uint viewIndex = 0; viewIndex < compositeView.GetNumChildViews(ViewType::PLANAR); viewIndex++)
	{
		const IView* view = compositeView.GetChildView(ViewType::PLANAR, viewIndex);

		const nvrhi::ViewportState viewportState = view->GetViewportState();

		assert(viewportState.viewports.size() == 1);

		const nvrhi::Viewport& inputViewport = viewportState.viewports[0];
		m_ResolvedColorSize.x = unresolvedColor->getDesc().width;
		m_ResolvedColorSize.y = unresolvedColor->getDesc().height;

		if (m_inverseScreenSize.x == 0.0 || m_inverseScreenSize.y == 0.0)
		{
			m_inverseScreenSize = float2(1.0f / m_ResolvedColorSize.x, 1.0 / m_ResolvedColorSize.y);
		}

		BlitConstants blitConstants;

		blitConstants.sourceOrigin = float2(0.0f, 0.0f);
		blitConstants.sourceSize = float2(1.0f,1.0f);
		blitConstants.targetOrigin = float2(0.0f, 0);
		blitConstants.targetSize = float2(1.0f,1.0f);
		blitConstants.sharpenFactor = 0.0f;

		FXAAConstantsAligned fxaaConstants;

		fxaaConstants.base = blitConstants;

		fxaaConstants.inverseScreenSize = m_inverseScreenSize;

		commandList->writeBuffer(m_ConstantBuffer, &fxaaConstants, sizeof(fxaaConstants));

		nvrhi::GraphicsState state;
		state.pipeline = m_Pipeline;
		state.framebuffer = m_FramebufferFactory->GetFramebuffer(*view);
		state.bindings = { bindingSet };
		state.viewport = viewportState;
		commandList->setGraphicsState(state);

		nvrhi::DrawArguments args;
		args.instanceCount = 1;
		args.vertexCount = 4;
		commandList->draw(args);
	}
	commandList->endMarker();
}


