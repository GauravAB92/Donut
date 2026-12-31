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

#pragma pack_matrix(row_major)

#include <donut/shaders/tonemapping_cb.h>

// With SOURCE_SAMPLES > 1, every sample of the multisampled source is tone mapped on its own and the results are averaged.
// The source is SUPERSAMPLE_FACTOR times larger than the output in each direction.
#ifndef SOURCE_SAMPLES
#define SOURCE_SAMPLES 1
#endif
#ifndef SUPERSAMPLE_FACTOR
#define SUPERSAMPLE_FACTOR 1
#endif
// With SEPARATE_SAMPLES (and SOURCE_SAMPLES 2), the two samples are tone mapped into two targets instead, as SMAA S2x needs
#ifndef SEPARATE_SAMPLES
#define SEPARATE_SAMPLES 0
#endif

#if SOURCE_SAMPLES > 1
Texture2DMS<float4> t_Source : register(t0);
Texture2D t_AddedLight : register(t3);      // same size as the source
#elif SOURCE_ARRAY
Texture2DArray t_Source : register(t0);
#else
Texture2D t_Source : register(t0);
#endif
Buffer<uint> t_Exposure : register(t1);

Texture2D t_ColorLUT : register(t2);
SamplerState s_ColorLUTSampler : register(s0);

// An edited tone curve (ToneMappingParameters::toneCurve), read where toneCurveEdited is set
Buffer<float> t_ToneCurve : register(t4);

#include <donut/shaders/tonemap_operators.hlsli>

cbuffer c_ToneMapping : register(b0)
{
    ToneMappingConstants g_ToneMapping;
};

float Luminance(float3 color)
{
    return 0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b;
}

// Luma of the displayed (sRGB-encoded) colour, as FXAA and other post-tone-mapping filters expect
float PerceptualLuma(float3 linearColor)
{
    float3 c = saturate(linearColor);
    float3 srgb = lerp(c * 12.92, 1.055 * pow(c, 1.0 / 2.4) - 0.055, step(0.0031308, c));
    return dot(srgb, float3(0.299, 0.587, 0.114));
}

// The operators added to Donut's two (tonemap_operators.hlsli), and every operator with an edited curve
float3 ConvertToLDRWithOperator(float3 color)
{
    const bool edited = g_ToneMapping.toneCurveEdited != 0;

    if (g_ToneMapping.toneOperator != TONEMAP_REINHARD)
        return ApplyToneOperator(g_ToneMapping.toneOperator, color * (g_ToneMapping.exposureScale / FIXED_ADAPTED_LUMINANCE), edited);

    // Donut's own with an edited curve: the curve is of the luminance, and black need not stay black
    float srcLuminance = Luminance(color);
    float mappedLuminance = EditedToneCurve(g_ToneMapping.exposureScale * srcLuminance / FIXED_ADAPTED_LUMINANCE);
    if (srcLuminance <= 0)
        return mappedLuminance;
    return color * (mappedLuminance / srcLuminance);
}

float3 ConvertToLDR(float3 color)
{
    // Donut's two operators with their own curves are below, as they always were: their pictures stay the same,
    // bit for bit
    if (g_ToneMapping.toneOperator > TONEMAP_UNREAL_FILMIC || g_ToneMapping.toneCurveEdited != 0)
        return ConvertToLDRWithOperator(color);

    float srcLuminance = Luminance(color);

    if (srcLuminance <= 0)
        return 0;

    //float adaptedLuminance = asfloat(t_Exposure[0]);
    float adaptedLuminance = FIXED_ADAPTED_LUMINANCE;

    if (adaptedLuminance <= 0)
        adaptedLuminance = g_ToneMapping.minAdaptedLuminance;

    if (g_ToneMapping.toneOperator == TONEMAP_UNREAL_FILMIC)
        return FilmicToneMap(color * (g_ToneMapping.exposureScale / adaptedLuminance));

    float scaledLuminance = g_ToneMapping.exposureScale * srcLuminance / adaptedLuminance;
    float mappedLuminance = (scaledLuminance * (1 + scaledLuminance * g_ToneMapping.whitePointInvSquared)) / (1 + scaledLuminance);

    return color * (mappedLuminance / srcLuminance);
}

float3 ApplyColorLUT(float3 color)
{
    const float size = g_ToneMapping.colorLUTTextureSize.y;

    color = saturate(color);
    
    float r = color.r * (size - 1) + 0.5;
    float g = color.g * (size - 1) + 0.5;
    
    float b = color.b * (size - 1);

    float2 uv1 = float2((floor(b) + 0) * size + r, g) * g_ToneMapping.colorLUTTextureSizeInv.xy;
    float2 uv2 = float2((floor(b) + 1) * size + r, g) * g_ToneMapping.colorLUTTextureSizeInv.xy;

    float3 c1 = t_ColorLUT.SampleLevel(s_ColorLUTSampler, uv1, 0).rgb;
    float3 c2 = t_ColorLUT.SampleLevel(s_ColorLUTSampler, uv2, 0).rgb;

    return lerp(c1, c2, frac(b));
}


#if SEPARATE_SAMPLES
// The end of main below, for one tone-mapped color
float4 FinishLDR(float3 rgb)
{
    if (g_ToneMapping.colorLUTTextureSize.x > 0)
        rgb = ApplyColorLUT(rgb);
    return float4(rgb, PerceptualLuma(rgb));
}

void main(
	in float4 pos : SV_Position,
	in float2 uv : UV,
	out float4 o_sample0 : SV_Target0,
	out float4 o_sample1 : SV_Target1)
{
    int2 p = int2(pos.xy);
    float3 added = t_AddedLight[p].rgb;
    o_sample0 = FinishLDR(saturate(ConvertToLDR(t_Source.Load(p, 0).rgb * g_ToneMapping.sourceScale + added)));
    o_sample1 = FinishLDR(saturate(ConvertToLDR(t_Source.Load(p, 1).rgb * g_ToneMapping.sourceScale + added)));
}
#else
void main(
	in float4 pos : SV_Position,
	in float2 uv : UV,
	out float4 o_rgba : SV_Target)
{
#if SOURCE_SAMPLES > 1
    float3 sum = 0;
    for (int y = 0; y < SUPERSAMPLE_FACTOR; y++) for (int x = 0; x < SUPERSAMPLE_FACTOR; x++)
    {
        int2 p = int2(pos.xy) * SUPERSAMPLE_FACTOR + int2(x, y);
        float3 added = t_AddedLight[p].rgb;
        for (int i = 0; i < SOURCE_SAMPLES; i++)
            sum += saturate(ConvertToLDR(t_Source.Load(p, i).rgb * g_ToneMapping.sourceScale + added));
    }
    o_rgba.rgb = sum / (SOURCE_SAMPLES * SUPERSAMPLE_FACTOR * SUPERSAMPLE_FACTOR);
#else
#if SOURCE_ARRAY
    float4 HdrColor = t_Source[uint3(pos.xy, g_ToneMapping.sourceSlice)];
#else
    float4 HdrColor = t_Source[pos.xy];
#endif
    o_rgba.rgb = ConvertToLDR(HdrColor.rgb);
#endif
    if (g_ToneMapping.colorLUTTextureSize.x > 0)
    {
        o_rgba.rgb = ApplyColorLUT(o_rgba.rgb);
    }

    // FXAA reads its luma from alpha. FXAA 3.11 expects perceptual luma: Rec. 601 weights on gamma-encoded
    // colour, as displayed. The target is sRGB, so o_rgba.rgb is still linear here: encode it first.
    o_rgba.a = PerceptualLuma(o_rgba.rgb);
}
#endif
