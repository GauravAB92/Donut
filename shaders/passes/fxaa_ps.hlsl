// FXAA_PRESET: an FXAA 3.11 Quality preset (10-15, 20-29, 39), or 0 for FXAA Console (PC version).
// (The header reads FXAA_QUALITY__PRESET, with two underscores.)
#ifndef FXAA_PRESET
#define FXAA_PRESET 39
#endif

#if FXAA_PRESET == 0
#define FXAA_PC_CONSOLE 1
#else
#define FXAA_PC 1
#define FXAA_QUALITY__PRESET FXAA_PRESET
#endif
#define FXAA_HLSL_5 1
#define FXAA_GREEN_AS_LUMA 0

#include <donut/shaders/blit_cb.h>
#include <donut/shaders/FXAA3_11.hlsli>

Texture2D    input_color  : register(t0);
SamplerState linearSampler : register(s0);

struct FXAAConstants
{
    BlitConstants base;
    float2 inverseScreenSize;
};

cbuffer FXAAConstantsBuffer : register(b0)
{
    FXAAConstants fxaaConst;
};

float4 FXAA_PS(
    float4 svPosition : SV_Position,
    noperspective float2 uv         : UV) : SV_Target
{
    FxaaTex fxaaTex;
    fxaaTex.smpl = linearSampler;
    fxaaTex.tex  = input_color;
    //return float4(input_color.Sample(linearSampler, uv).aaa, 1);
    // FXAA Console inputs, with the reference defaults (Fxaa3_11.h): N = 0.5, sharpness 8, threshold 0.125, min 0.05
    const float2 rcp = fxaaConst.inverseScreenSize;
    const float4 consolePosPos = float4(uv - 0.5 * rcp, uv + 0.5 * rcp);   // upper left and lower right of the pixel
    const float4 consoleRcpFrameOpt = float4(-0.5, -0.5, 0.5, 0.5) * rcp.xyxy;
    const float4 consoleRcpFrameOpt2 = float4(-2.0, -2.0, 2.0, 2.0) * rcp.xyxy;
    return FxaaPixelShader(
        uv,                         // pos        — center of pixel in UV space
        consolePosPos,              // fxaaConsolePosPos      — Console only
        fxaaTex,                    // tex
        fxaaTex,                    // fxaaConsole360TexExpBiasNegOne — unused
        fxaaTex,                    // fxaaConsole360TexExpBiasNegTwo — unused
        fxaaConst.inverseScreenSize,          // fxaaQualityRcpFrame    — (1/w, 1/h)
        consoleRcpFrameOpt,         // fxaaConsoleRcpFrameOpt  — Console only
        consoleRcpFrameOpt2,        // fxaaConsoleRcpFrameOpt2 — Console only
        float4(0,0,0,0),            // fxaaConsole360RcpFrameOpt2 — unused (PC)
        0.75f,                      // fxaaQualitySubpix       — 0.75 default (reference)
        0.125f,                     // fxaaQualityEdgeThreshold — 0.166 default
        0.0625f,                    // fxaaQualityEdgeThresholdMin — 0.0833 default
        8.0f,                       // fxaaConsoleEdgeSharpness — Console only, 8.0 default
        0.125f,                     // fxaaConsoleEdgeThreshold — Console only, 0.125 default
        0.05f,                      // fxaaConsoleEdgeThresholdMin — Console only, 0.05 default
        float4(0,0,0,0)             // fxaaConsole360ConstDir  — unused (PC)
    );
}