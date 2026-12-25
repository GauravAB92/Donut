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

#ifndef SHADOWS_HLSLI
#define SHADOWS_HLSLI

#include "light_cb.h"

float sharpen(float x, float sharpening)
{
    if (x < 0.5)
        return 0.5 * pow(2.0*x, sharpening);
    else
        return -0.5 * pow(-2.0*x + 2.0, sharpening) + 1.0;
}

float4 ShadowWithMaxDistance(float4 shadowMapValues, float reference, float maxDistance)
{
    return 1.0 - float4(reference > shadowMapValues) * (maxDistance == 0 ? 1 : saturate((shadowMapValues + maxDistance - reference) * 10));
}

float2 EvaluateShadowGather16(Texture2DArray ShadowMapArray, SamplerState ShadowSampler, ShadowConstants shadowParams, float3 worldPos, float2 shadowMapTextureSize)
{
    float4 uvzwShadow = mul(float4(worldPos, 1), shadowParams.matWorldToUvzwShadow);

    if (uvzwShadow.w <= 0)
        return 0;

    float3 uvzShadow = uvzwShadow.xyz / uvzwShadow.w;
    
    if(shadowParams.shadowFalloffDistance == 0)
        uvzShadow.z = min(uvzShadow.z, 0.999999);

    float2 fadeUV = saturate(abs(uvzShadow.xy - shadowParams.shadowMapCenterUV) * shadowParams.shadowFadeScale + shadowParams.shadowFadeBias);
    float fade = fadeUV.x * fadeUV.y;

    if (shadowParams.shadowFalloffDistance > 0)
        fade *= saturate((1.0 - uvzShadow.z) * 10);

    if (fade == 0)
        return 0;

    float3 sampleLocation = float3(uvzShadow.xy, shadowParams.shadowMapArrayIndex);

    // Do the samples - each one a 2x2 GatherCmp
    float4 samplesNW = ShadowMapArray.GatherRed(ShadowSampler, sampleLocation, int2(-1, -1));
    float4 samplesNE = ShadowMapArray.GatherRed(ShadowSampler, sampleLocation, int2(1, -1));
    float4 samplesSW = ShadowMapArray.GatherRed(ShadowSampler, sampleLocation, int2(-1, 1));
    float4 samplesSE = ShadowMapArray.GatherRed(ShadowSampler, sampleLocation, int2(1, 1));

    samplesNW = ShadowWithMaxDistance(samplesNW, uvzShadow.z, shadowParams.shadowFalloffDistance);
    samplesNE = ShadowWithMaxDistance(samplesNE, uvzShadow.z, shadowParams.shadowFalloffDistance);
    samplesSW = ShadowWithMaxDistance(samplesSW, uvzShadow.z, shadowParams.shadowFalloffDistance);
    samplesSE = ShadowWithMaxDistance(samplesSE, uvzShadow.z, shadowParams.shadowFalloffDistance);

    // Calculate fractional location relative to texel centers.  The 1/512 offset is needed to ensure
    // that frac()'s output steps from 1 to 0 at the exact same point that GatherCmp switches texels.
    float2 offset = frac(uvzShadow.xy * shadowMapTextureSize + (-0.5 + 1.0 / 512.0));

    // Calculate weights for the samples based on a 2px-radius biquadratic filter
    static const float radius = 2.0;
    float4 xOffsets = offset.x + float4(1, 0, -1, -2);
    float4 yOffsets = offset.y + float4(1, 0, -1, -2);

    // Readable version: xWeights = max(0, 1 - x^2/r^2) for x in xOffsets
    float4 xWeights = saturate(square(xOffsets) * (-1.0 / square(radius)) + 1.0);
    float4 yWeights = saturate(square(yOffsets) * (-1.0 / square(radius)) + 1.0);

    // Calculate weighted sum of samples
    float sampleSum = dot(xWeights.xyyx, yWeights.yyxx * samplesNW) +
        dot(xWeights.zwwz, yWeights.yyxx * samplesNE) +
        dot(xWeights.xyyx, yWeights.wwzz * samplesSW) +
        dot(xWeights.zwwz, yWeights.wwzz * samplesSE);

    float weightSum = dot(xWeights.xyyx, yWeights.yyxx) +
        dot(xWeights.zwwz, yWeights.yyxx) +
        dot(xWeights.xyyx, yWeights.wwzz) +
        dot(xWeights.zwwz, yWeights.wwzz);

    const float shadowSharpening = 1.0;
    float shadow = sharpen(saturate(sampleSum / weightSum), shadowSharpening);
    return float2(shadow * fade, fade);
}

float2 EvaluateShadowPCF(Texture2DArray ShadowMapArray, SamplerComparisonState ShadowSampler, ShadowConstants shadowParams, float3 worldPos)
{
    float4 uvzwShadow = mul(float4(worldPos, 1), shadowParams.matWorldToUvzwShadow);

    if (uvzwShadow.w <= 0)
        return 0;

    float3 uvzShadow = uvzwShadow.xyz / uvzwShadow.w;
    float2 fadeUV = saturate(abs(uvzShadow.xy - shadowParams.shadowMapCenterUV) * shadowParams.shadowFadeScale + shadowParams.shadowFadeBias);
    float fade = fadeUV.x * fadeUV.y;
    if (fade == 0)
        return 0;

    float3 sampleLocation = float3(uvzShadow.xy, shadowParams.shadowMapArrayIndex);

    float shadow = ShadowMapArray.SampleCmpLevelZero(ShadowSampler, sampleLocation, min(uvzShadow.z, 0.999999));
    return float2(shadow * fade, fade);
}

static const float2 g_ShadowSamplePositions[] = {

    // Poisson disk with 16 points : 0 - 15
  float2(-0.3935238f, 0.7530643f),
  float2(-0.3022015f, 0.297664f),
  float2(0.09813362f, 0.192451f),
  float2(-0.7593753f, 0.518795f),
  float2(0.2293134f, 0.7607011f),
  float2(0.6505286f, 0.6297367f),
  float2(0.5322764f, 0.2350069f),
  float2(0.8581018f, -0.01624052f),
  float2(-0.6928226f, 0.07119545f),
  float2(-0.3114384f, -0.3017288f),
  float2(0.2837671f, -0.179743f),
  float2(-0.3093514f, -0.749256f),
  float2(-0.7386893f, -0.5215692f),
  float2(0.3988827f, -0.617012f),
  float2(0.8114883f, -0.458026f),
  float2(0.08265103f, -0.8939569f),

};


float2 EvaluateShadowPoisson(Texture2DArray ShadowMapArray, SamplerComparisonState ShadowSampler, ShadowConstants shadowParams, float3 worldPos, float2 sincosRotationAngle, float diskSizeTexels)
{
    float4 uvzwShadow = mul(float4(worldPos, 1), shadowParams.matWorldToUvzwShadow);

    if (uvzwShadow.w <= 0)
        return 0;

    float3 uvzShadow = uvzwShadow.xyz / uvzwShadow.w;

    if (shadowParams.shadowFalloffDistance == 0)
        uvzShadow.z = min(uvzShadow.z, 0.999999);

    float2 fadeUV = saturate(abs(uvzShadow.xy - shadowParams.shadowMapCenterUV) * shadowParams.shadowFadeScale + shadowParams.shadowFadeBias);
    float fade = fadeUV.x * fadeUV.y;

    if (shadowParams.shadowFalloffDistance > 0)
        fade *= saturate((1.0 - uvzShadow.z) * 10);

    if (fade == 0)
        return 0;

    float shadow = 0;

    [unroll]
    for (uint nSample = 0; nSample < 16; ++nSample)
    {
        float2 offset = g_ShadowSamplePositions[nSample];
        offset = float2(
            offset.x * sincosRotationAngle.x - offset.y * sincosRotationAngle.y,
            offset.x * sincosRotationAngle.y + offset.y * sincosRotationAngle.x
            );

        offset *= shadowParams.shadowMapSizeTexelsInv * diskSizeTexels;

        float shadowSample = ShadowMapArray.SampleCmpLevelZero(
            ShadowSampler,
            float3(uvzShadow.xy + offset.xy, shadowParams.shadowMapArrayIndex),
            uvzShadow.z);
        shadow += shadowSample;
    }

    shadow /= 16;
    return float2(shadow * fade, fade);
}

// ---- Percentage-closer soft shadows (PCSS) ----
//
// For shadow maps with an orthographic projection, those of directional lights. The penumbra widens with the distance
// between the surface and what shadows it:
//   1. FindShadowBlockers averages that distance over the shadow map around the surface;
//   2. the tangent of the light's angular radius turns it into the radius of the penumbra;
//   3. EvaluateShadowDisk averages the shadow test over a disk of that radius.
// EvaluateShadowPCSS does all three in one shadow map.
//
// The samples are fixed, without noise, so a filter is limited to a number of texels across its radius. With cascades,
// take each step in the first cascade whose texels are large enough for it: see GetShadowTexelSize.

static const float c_ShadowMaxBlockerDistance = 32.0;   // world units; what shadows from farther away blurs no more
static const float c_ShadowMaxSearchTexels = 16.0;      // largest radius of step 1, in texels
static const float c_ShadowMaxFilterTexels = 8.0;       // largest radius of step 3, in texels
static const float c_ShadowMinFilterTexels = 1.0;
static const float c_ShadowSmallFilterTexels = 2.0;     // up to this radius, a filter takes the smaller number of samples
static const uint c_ShadowBlockerSearchSamples = 16;
static const uint c_ShadowSmallFilterSamples = 8;
static const uint c_ShadowFilterSamples = 32;

float4 ShadowWithMaxDistance(float4 shadowMapValues, float4 reference, float maxDistance)
{
    return 1.0 - float4(reference > shadowMapValues) * (maxDistance == 0 ? 1 : saturate((shadowMapValues + maxDistance - reference) * 10));
}

// A point of a surface, as a shadow map with an orthographic projection sees it
struct ShadowReceiver
{
    float3 uvz;             // where it is in the shadow map
    float fade;             // weight of the shadow map there, 0 outside of it
    float2 uvPerUnit;       // shadow map UV per world unit, across the light
    float depthPerUnit;     // shadow map depth per world unit, along the light
    float2 depthPerUV;      // slope of the surface; without it, a wide filter makes a slanted surface shadow itself
};

// surfaceNormal: the normal of the surface's plane, to either side, of unit length; or 0 for a surface that faces the light
ShadowReceiver GetShadowReceiver(ShadowConstants shadowParams, float3 worldPos, float3 surfaceNormal)
{
    ShadowReceiver receiver;

    // w is 1
    receiver.uvz = mul(float4(worldPos, 1), shadowParams.matWorldToUvzwShadow).xyz;

    float2 fadeUV = saturate(abs(receiver.uvz.xy - shadowParams.shadowMapCenterUV) * shadowParams.shadowFadeScale + shadowParams.shadowFadeBias);
    receiver.fade = fadeUV.x * fadeUV.y;

    if (shadowParams.shadowFalloffDistance > 0)
        receiver.fade *= saturate((1.0 - receiver.uvz.z) * 10);

    // The directions in world space along which u, v and the depth grow
    float3x3 axes = transpose((float3x3)shadowParams.matWorldToUvzwShadow);
    float3 scale = float3(length(axes[0]), length(axes[1]), length(axes[2]));
    receiver.uvPerUnit = scale.xy;
    receiver.depthPerUnit = scale.z;

    // The normal along these directions. The slope of a surface that the light only grazes has no end: limit it.
    float3 normal = float3(dot(surfaceNormal, axes[0]), dot(surfaceNormal, axes[1]), dot(surfaceNormal, axes[2])) / scale;
    float alongLight = (normal.z < 0 ? -1.0 : 1.0) * max(abs(normal.z), 0.15);
    receiver.depthPerUV = -normal.xy / alongLight * scale.z / scale.xy;

    return receiver;
}

// Size of a shadow map texel in world units
float GetShadowTexelSize(ShadowConstants shadowParams)
{
    float3 axisU = float3(shadowParams.matWorldToUvzwShadow[0].x, shadowParams.matWorldToUvzwShadow[1].x, shadowParams.matWorldToUvzwShadow[2].x);
    return shadowParams.shadowMapSizeTexelsInv.x / length(axisU);
}

static const float2 c_ShadowDiskRotation = float2(-0.737368878, 0.675490294);   // cosine and sine of the golden angle

// Sample 'index' of 'count' that cover the unit disk evenly. 'direction' goes from one sample to the next: start it at (1, 0).
float2 GetShadowDiskSample(inout float2 direction, uint index, uint count)
{
    float2 position = direction * sqrt((index + 0.5) / count);
    direction = float2(
        direction.x * c_ShadowDiskRotation.x - direction.y * c_ShadowDiskRotation.y,
        direction.x * c_ShadowDiskRotation.y + direction.y * c_ShadowDiskRotation.x);
    return position;
}

// The four shadow map texels around a place 'offset' away from the receiver, in UV: their depths, the depths of the
// receiver's surface at their centers and their bilinear weights
void GatherShadowTexels(Texture2DArray ShadowMapArray, SamplerState ShadowSampler, ShadowConstants shadowParams, ShadowReceiver receiver, float2 offset,
    out float4 texelDepths, out float4 receiverDepths, out float4 weights)
{
    float2 uv = receiver.uvz.xy + offset;
    texelDepths = ShadowMapArray.GatherRed(ShadowSampler, float3(uv, shadowParams.shadowMapArrayIndex));

    // Where uv is between the four texel centers. The 1/512: see EvaluateShadowGather16.
    float2 fraction = frac(uv * shadowParams.shadowMapSizeTexels + (-0.5 + 1.0 / 512.0));
    float4 texelsX = float4(0, 1, 1, 0) - fraction.x;       // from uv to each texel center, in texels
    float4 texelsY = float4(1, 1, 0, 0) - fraction.y;
    weights = (1.0 - abs(texelsX)) * (1.0 - abs(texelsY));

    float2 depthPerTexel = receiver.depthPerUV * shadowParams.shadowMapSizeTexelsInv;
    receiverDepths = receiver.uvz.z + dot(offset, receiver.depthPerUV) + texelsX * depthPerTexel.x + texelsY * depthPerTexel.y;

    if (shadowParams.shadowFalloffDistance == 0)
        receiverDepths = min(receiverDepths, 0.999999);
}

// Step 1. Looks in a disk around the receiver for what shadows it: the blockers. searchRadius is in world units and
// limited to maxTexels. Returns (sum of the distances to the blockers along the light, in world units; their number).
float2 FindShadowBlockers(Texture2DArray ShadowMapArray, SamplerState ShadowSampler, ShadowConstants shadowParams, ShadowReceiver receiver, float searchRadius, float maxTexels)
{
    float2 radiusUV = min(searchRadius * receiver.uvPerUnit, maxTexels * shadowParams.shadowMapSizeTexelsInv);
    float2 blockers = 0;
    float2 direction = float2(1, 0);

    [loop]
    for (uint nSample = 0; nSample < c_ShadowBlockerSearchSamples; ++nSample)
    {
        float2 offset = GetShadowDiskSample(direction, nSample, c_ShadowBlockerSearchSamples) * radiusUV;

        float4 texelDepths, receiverDepths, weights;
        GatherShadowTexels(ShadowMapArray, ShadowSampler, shadowParams, receiver, offset, texelDepths, receiverDepths, weights);

        weights *= 1.0 - ShadowWithMaxDistance(texelDepths, receiverDepths, shadowParams.shadowFalloffDistance);
        blockers += float2(dot(receiverDepths - texelDepths, weights), dot(weights, 1.0));
    }

    return float2(blockers.x / receiver.depthPerUnit, blockers.y);
}

// Step 2. Radius of the penumbra in world units, from the sum of what FindShadowBlockers returns for the shadow maps
// around the receiver. tanLightRadius: the tangent of the angular radius of the light.
float GetShadowPenumbraRadius(float2 blockers, float tanLightRadius)
{
    return blockers.y > 0 ? tanLightRadius * min(blockers.x / blockers.y, c_ShadowMaxBlockerDistance) : 0;
}

// Step 3. Averages the shadow test over a disk around the receiver. filterRadius is in world units and limited to
// maxTexels. Returns (lit part * receiver.fade, receiver.fade), as the functions above do.
float2 EvaluateShadowDisk(Texture2DArray ShadowMapArray, SamplerState ShadowSampler, ShadowConstants shadowParams, ShadowReceiver receiver, float filterRadius, float maxTexels)
{
    float2 texelSize = shadowParams.shadowMapSizeTexelsInv;
    float2 radiusUV = clamp(filterRadius * receiver.uvPerUnit, c_ShadowMinFilterTexels * texelSize, maxTexels * texelSize);

    // A small disk is covered with fewer samples
    uint sampleCount = all(radiusUV <= c_ShadowSmallFilterTexels * texelSize) ? c_ShadowSmallFilterSamples : c_ShadowFilterSamples;
    float shadow = 0;
    float2 direction = float2(1, 0);

    [loop]
    for (uint nSample = 0; nSample < sampleCount; ++nSample)
    {
        float2 offset = GetShadowDiskSample(direction, nSample, sampleCount) * radiusUV;

        float4 texelDepths, receiverDepths, weights;
        GatherShadowTexels(ShadowMapArray, ShadowSampler, shadowParams, receiver, offset, texelDepths, receiverDepths, weights);

        shadow += dot(weights, ShadowWithMaxDistance(texelDepths, receiverDepths, shadowParams.shadowFalloffDistance));
    }

    shadow /= sampleCount;
    return float2(shadow * receiver.fade, receiver.fade);
}

// All three steps in one shadow map. Returns the same as EvaluateShadowGather16.
float2 EvaluateShadowPCSS(Texture2DArray ShadowMapArray, SamplerState ShadowSampler, ShadowConstants shadowParams, float3 worldPos, float3 surfaceNormal, float tanLightRadius)
{
    ShadowReceiver receiver = GetShadowReceiver(shadowParams, worldPos, surfaceNormal);

    if (receiver.fade == 0)
        return 0;

    float2 blockers = FindShadowBlockers(ShadowMapArray, ShadowSampler, shadowParams, receiver, tanLightRadius * c_ShadowMaxBlockerDistance, c_ShadowMaxSearchTexels);
    float filterRadius = GetShadowPenumbraRadius(blockers, tanLightRadius);

    return EvaluateShadowDisk(ShadowMapArray, ShadowSampler, shadowParams, receiver, filterRadius, c_ShadowMaxFilterTexels);
}

#endif