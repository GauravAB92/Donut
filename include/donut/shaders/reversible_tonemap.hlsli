// Reversible tone mapping for resolving HDR samples, after Timothy Lottes (AMD),
// "Optimized Reversible Tonemapper for Resolve", https://gpuopen.com/learn/optimized-reversible-tonemapper-for-resolve/
// Tone map every sample with its weight, add them up, and invert: one very bright sample can then no longer
// overpower the others, and the result is still HDR. The weights must add up to 1.
// The curve is meant for exposed colors. With exposure = 0 this is a plain weighted average.
#ifndef REVERSIBLE_TONEMAP_HLSLI
#define REVERSIBLE_TONEMAP_HLSLI

float Max3(float3 c) { return max(c.r, max(c.g, c.b)); }

float3 ReversibleTonemapWithWeight(float3 c, float weight, float exposure)
{
    c = clamp(c, 0, 65504);
    return c * (weight / (Max3(c) * exposure + 1));
}

float3 ReversibleTonemapInvert(float3 c, float exposure)
{
    return c / max(1 - Max3(c) * exposure, 1e-6);
}

#endif
