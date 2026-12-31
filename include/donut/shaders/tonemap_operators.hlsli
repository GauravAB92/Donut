// The tone mapping operators of tonemapping_ps.hlsl, beside Donut's own Reinhard curve, which is written there.
// Each takes linear sRGB with the exposure applied and returns the linear sRGB colour for the display; the caller
// clips it to 0..1. The curve of each operator is in tonemap_curves.h. With 'edited', the operator reads the edited
// curve's table in place of its own curve, and does everything else as before.
//
// The including shader declares the table first:  Buffer<float> t_ToneCurve
#ifndef TONEMAP_OPERATORS_HLSLI
#define TONEMAP_OPERATORS_HLSLI

#include <donut/shaders/tonemap_curves.h>
#include <donut/shaders/filmic_tonemapping.hlsli>

// The edited curve at x
float EditedToneCurve(float x)
{
    const float last = TONE_CURVE_TABLE_SIZE - 1;
    float t = (log2(max(x, 1e-30)) - TONE_CURVE_TABLE_MIN_LOG2) * (last / (TONE_CURVE_TABLE_MAX_LOG2 - TONE_CURVE_TABLE_MIN_LOG2));
    t = clamp(t, 0, last);
    uint i = min(uint(t), uint(TONE_CURVE_TABLE_SIZE - 2));
    return lerp(t_ToneCurve[i], t_ToneCurve[i + 1], t - float(i));
}

float3 EditedToneCurve(float3 x)
{
    return float3(EditedToneCurve(x.r), EditedToneCurve(x.g), EditedToneCurve(x.b));
}

// A curve of tonemap_curves.h on each channel
#define TONE_CURVE_PER_CHANNEL(curve, c) float3(curve((c).r), curve((c).g), curve((c).b))

// Unreal Filmic with an edited curve: Film() of filmic_tonemapping.hlsli, with the table where it calls FilmCurve()
float3 FilmEdited(float3 ap1)
{
    ap1 = lerp(ap1, mul(AP0_TO_AP1, mul(BLUE_FIX, mul(AP1_TO_AP0, ap1))), 0.6);
    float3 c = max(0, mul(AP0_TO_AP1, RrtSweeteners(mul(AP1_TO_AP0, ap1))));
    c = lerp(dot(c, AP1_Y).xxx, c, 0.96);
    c = EditedToneCurve(c);
    c = max(0, lerp(dot(c, AP1_Y).xxx, c, 0.93));
    return lerp(c, mul(AP0_TO_AP1, mul(BLUE_FIX_INV, mul(AP1_TO_AP0, c))), 0.6);
}

// and FilmicToneMap() with it
float3 FilmicToneMapEdited(float3 color)
{
    return saturate(mul(AP1_TO_SRGB, FilmEdited(max(0, mul(SRGB_TO_AP1, color)))));
}

// Donut's own: Reinhard with a white point, on the luminance. (tonemapping_ps.hlsl has this curve written out, for
// the pictures it has always made; this one is for other shaders.)
float3 ReinhardToneMap(float3 color, float whitePointInvSquared, bool edited)
{
    color = max(color, 0);
    float luminance = dot(color, float3(0.2126, 0.7152, 0.0722));
    float mapped = edited ? EditedToneCurve(luminance) : TmcReinhard(luminance, whitePointInvSquared);
    return luminance > 0 ? color * (mapped / luminance) : mapped.xxx;
}

// Stephen Hill's fit of the ACES RRT and ODT (BakingLab, MIT License): sRGB to the fit's space and back
static const float3x3 ACES_HILL_INPUT = { 0.59719, 0.35458, 0.04823, 0.07600, 0.90834, 0.01566, 0.02840, 0.13383, 0.83777 };
static const float3x3 ACES_HILL_OUTPUT = { 1.60475, -0.53108, -0.07367, -0.10208, 1.10813, -0.00605, -0.00327, -0.07276, 1.07602 };

float3 AcesHillToneMap(float3 color, bool edited)
{
    float3 c = mul(ACES_HILL_INPUT, color);
    c = edited ? EditedToneCurve(c) : TONE_CURVE_PER_CHANNEL(TmcAcesHill, c);
    return mul(ACES_HILL_OUTPUT, c);
}

// AgX in Benjamin Wrensch's minimal form (https://iolite-engine.com/blog_posts/minimal_agx_implementation, MIT License):
// the inset matrix, the contrast curve on log2, the outset matrix on the encoded colour, and a power of 2.2 to linear
static const float3x3 AGX_INSET = {
    0.842479062253094, 0.0784335999999992, 0.0792237451477643,
    0.0423282422610123, 0.878468636469772, 0.0791661274605434,
    0.0423756549057051, 0.0784336, 0.879142973793104 };
static const float3x3 AGX_OUTSET = {
    1.19687900512017, -0.0980208811401368, -0.0990297440797205,
    -0.0528968517574562, 1.15190312990417, -0.0989611768448433,
    -0.0529716355144438, -0.0980434501171241, 1.15107367264116 };

float3 AgxToneMap(float3 color, bool edited)
{
    float3 c = mul(AGX_INSET, color);
    c = edited ? EditedToneCurve(c) : TONE_CURVE_PER_CHANNEL(TmcAgx, c);
    c = mul(AGX_OUTSET, c);
    return pow(saturate(c), 2.2);
}

// Khronos PBR Neutral (https://github.com/KhronosGroup/ToneMapping, Apache License 2.0): the colours of the scene up
// to 0.76, then the peak is compressed and the colour goes towards white
float3 KhronosNeutralToneMap(float3 color, bool edited)
{
    const float desaturation = 0.15;
    color -= TmcNeutralOffset(min(color.r, min(color.g, color.b)));
    float peak = max(color.r, max(color.g, color.b));
    float newPeak = edited ? EditedToneCurve(TmcNeutralGreyOfPeak(peak)) : TmcNeutralCompress(peak);
    color = peak > 0 ? color * (newPeak / peak) : newPeak.xxx;
    float g = 1 - 1 / (desaturation * max(peak - newPeak, 0) + 1);
    return lerp(color, newPeak.xxx, g);
}

// The Gran Turismo 7 tone mapper for an SDR display, after the sample implementation gt7_tone_mapping.cpp
// (version 1.0, 2025-08-10) published with "Driving Toward Reality: Physically Based Tone Mapping and Perceptual
// Fidelity in Gran Turismo 7" (SIGGRAPH 2025). The sample's license:
//
// MIT License
//
// Copyright (c) 2025 Polyphony Digital Inc.
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.
//
// The sample works in linear Rec.2020 with frame buffer values: 1 is 100 cd/m2. Here the colour comes in sRGB
// primaries and the scene's 1 is the sample's SDR paper white of 250 cd/m2 (TMC_GT7_PAPER_WHITE), which is also
// the display's 1: where the curve is linear, the colour stays as it is.
static const float3x3 SRGB_TO_REC2020 = { 0.627404, 0.329283, 0.043313, 0.069097, 0.919540, 0.011362, 0.016391, 0.088013, 0.895595 };
static const float3x3 REC2020_TO_SRGB = { 1.660491, -0.587641, -0.072850, -0.124550, 1.132900, -0.008349, -0.018151, -0.100579, 1.118730 };

// SMPTE ST 2084 (PQ), between frame buffer values and the encoded 0..1
float3 Gt7InverseEotfSt2084(float3 v)
{
    const float m1 = 0.1593017578125, m2 = 78.84375, c1 = 0.8359375, c2 = 18.8515625, c3 = 18.6875;
    float3 ym = pow(max(v, 0) * (100.0 / 10000.0), m1);
    return exp2(m2 * (log2(c1 + c2 * ym) - log2(1 + c3 * ym)));
}

float3 Gt7EotfSt2084(float3 n)
{
    const float m1 = 0.1593017578125, m2 = 78.84375, c1 = 0.8359375, c2 = 18.8515625, c3 = 18.6875;
    float3 np = pow(saturate(n), 1 / m2);
    float3 l = max(np - c1, 0) / (c2 - c3 * np);
    return pow(l, 1 / m1) * (10000.0 / 100.0);
}

float3 Gt7RgbToICtCp(float3 rgb)   // linear Rec.2020
{
    float3 lms = float3(
        dot(rgb, float3(1688, 2146, 262)),
        dot(rgb, float3(683, 2951, 462)),
        dot(rgb, float3(99, 309, 3688))) / 4096;
    float3 pq = Gt7InverseEotfSt2084(lms);
    return float3(
        dot(pq, float3(2048, 2048, 0)),
        dot(pq, float3(6610, -13613, 7003)),
        dot(pq, float3(17933, -17390, -543))) / 4096;
}

float3 Gt7ICtCpToRgb(float3 ictcp)  // to linear Rec.2020
{
    float3 pq = float3(
        ictcp.x + 0.00860904 * ictcp.y + 0.11103 * ictcp.z,
        ictcp.x - 0.00860904 * ictcp.y - 0.11103 * ictcp.z,
        ictcp.x + 0.560031 * ictcp.y - 0.320627 * ictcp.z);
    float3 lms = Gt7EotfSt2084(pq);
    return max(float3(
        dot(lms, float3(3.43661, -2.50645, 0.0698454)),
        dot(lms, float3(-0.79133, 1.9836, -0.192271)),
        dot(lms, float3(-0.0259499, -0.0989137, 1.12486))), 0);
}

float3 Gt7ToneMap(float3 color, bool edited)
{
    const float blendRatio = 0.6, fadeStart = 0.98, fadeEnd = 1.16;
    const float target = TMC_GT7_PAPER_WHITE;       // the display's peak, as a frame buffer value

    float3 rgb = max(mul(SRGB_TO_REC2020, color), 0);
    float3 ucs = Gt7RgbToICtCp(rgb * TMC_GT7_PAPER_WHITE);

    // The curve on each channel: the "skewed" colour
    float3 skewed = edited ? EditedToneCurve(rgb) : TONE_CURVE_PER_CHANNEL(TmcGt7, rgb);
    float3 skewedUcs = Gt7RgbToICtCp(skewed);

    // Its luminance, with the chroma of the scene's colour, which fades out towards the display's peak
    float targetUcs = Gt7RgbToICtCp(target.xxx).x;
    float chromaScale = 1 - smoothstep(fadeStart, fadeEnd, ucs.x / targetUcs);
    float3 scaled = Gt7ICtCpToRgb(float3(skewedUcs.x, ucs.yz * chromaScale));

    // A blend of the two, and from frame buffer values to the display's 0..1
    float3 blended = lerp(skewed, scaled, blendRatio);
    return mul(REC2020_TO_SRGB, min(blended, target) / TMC_GT7_PAPER_WHITE);
}

// Every operator but Donut's Reinhard curve (TONEMAP_REINHARD), which works on the luminance: see tonemapping_ps.hlsl
float3 ApplyToneOperator(uint op, float3 color, bool edited)
{
    color = max(color, 0);
    switch (op)
    {
    case TONEMAP_UNREAL_FILMIC:
        if (edited)
            return FilmicToneMapEdited(color);
        return FilmicToneMap(color);
    case TONEMAP_ACES_HILL:
        return AcesHillToneMap(color, edited);
    case TONEMAP_ACES_NARKOWICZ:
        if (edited)
            return EditedToneCurve(color);
        return TONE_CURVE_PER_CHANNEL(TmcAcesNarkowicz, color);
    case TONEMAP_UNCHARTED2:
        if (edited)
            return EditedToneCurve(color);
        return TONE_CURVE_PER_CHANNEL(TmcUncharted2, color);
    case TONEMAP_LOTTES:
        if (edited)
            return EditedToneCurve(color);
        return TONE_CURVE_PER_CHANNEL(TmcLottes, color);
    case TONEMAP_UCHIMURA:
        if (edited)
            return EditedToneCurve(color);
        return TONE_CURVE_PER_CHANNEL(TmcUchimura, color);
    case TONEMAP_GT7:
        return Gt7ToneMap(color, edited);
    case TONEMAP_AGX:
        return AgxToneMap(color, edited);
    case TONEMAP_KHRONOS_NEUTRAL:
        return KhronosNeutralToneMap(color, edited);
    default:    // TONEMAP_LINEAR
        if (edited)
            return EditedToneCurve(color);
        return color;
    }
}

#endif
