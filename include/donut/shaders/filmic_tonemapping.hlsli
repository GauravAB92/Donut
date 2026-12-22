// ACES-based filmic tone curve in the style of Unreal Engine.
#ifndef FILMIC_TONEMAPPING_HLSLI
#define FILMIC_TONEMAPPING_HLSLI

// Matrices and constants from the Academy Color Encoding System (AP0 / AP1 primaries, D60 <-> D65 adapted)
static const float3x3 SRGB_TO_AP1 = { 0.613097, 0.339523, 0.047379, 0.070194, 0.916354, 0.013452, 0.020616, 0.109570, 0.869815 };
static const float3x3 AP1_TO_SRGB = { 1.704859, -0.621715, -0.083299, -0.130078, 1.140734, -0.010560, -0.023964, -0.128975, 1.153014 };
static const float3x3 AP1_TO_AP0 = { 0.695452, 0.140679, 0.163869, 0.044795, 0.859671, 0.095534, -0.005526, 0.004025, 1.001501 };
static const float3x3 AP0_TO_AP1 = { 1.451439, -0.236511, -0.214929, -0.076554, 1.176230, -0.099676, 0.008316, -0.006032, 0.997716 };
static const float3x3 BLUE_FIX = { 0.940437, -0.018307, 0.077870, 0.008379, 0.828660, 0.162961, 0.000547, -0.000883, 1.000336 };
static const float3x3 BLUE_FIX_INV = { 1.063180, 0.023396, -0.086573, -0.010634, 1.206320, -0.195690, -0.000591, 0.001052, 0.999538 };
static const float3 AP1_Y = { 0.272229, 0.674082, 0.053689 };

// Filmic curve with slope / toe / shoulder / clip controls, applied to log10 exposure
float3 FilmCurve(float3 c)
{
    const float slope = 0.88, toe = 0.55, shoulder = 0.26, blackClip = 0.0, whiteClip = 0.04, grey = 0.18;
    const float toeScale = 1 + blackClip - toe, shoulderScale = 1 + whiteClip - shoulder;
    const float bt = (grey + blackClip) / toeScale - 1;
    const float toeMatch = log10(grey) - 0.5 * log((1 + bt) / (1 - bt)) * (toeScale / slope);
    const float straightMatch = (1 - toe) / slope - toeMatch;
    const float shoulderMatch = shoulder / slope - straightMatch;
    float3 x = log10(max(c, 1e-8));
    float3 straight = slope * (x + straightMatch);
    float3 lo = -blackClip + 2 * toeScale / (1 + exp(-2 * slope / toeScale * (x - toeMatch)));
    float3 hi = 1 + whiteClip - 2 * shoulderScale / (1 + exp(2 * slope / shoulderScale * (x - shoulderMatch)));
    lo = lerp(straight, lo, float3(x < toeMatch));
    hi = lerp(straight, hi, float3(x > shoulderMatch));
    float3 t = saturate((x - toeMatch) / (shoulderMatch - toeMatch));
    if (shoulderMatch < toeMatch) t = 1 - t;
    t = (3 - 2 * t) * t * t;
    return lerp(lo, hi, t);
}

// ACES RRT pre-steps: glow in dark saturated colours and the red modifier
float3 RrtSweeteners(float3 aces)
{
    float mx = max(aces.r, max(aces.g, aces.b)), mn = min(aces.r, min(aces.g, aces.b));
    float sat = (max(mx, 1e-10) - max(mn, 1e-10)) / max(mx, 1e-2);
    float chroma = sqrt(max(aces.b * (aces.b - aces.g) + aces.g * (aces.g - aces.r) + aces.r * (aces.r - aces.b), 0));
    float yc = (aces.r + aces.g + aces.b + 1.75 * chroma) / 3;
    float s = (sat - 0.4) / 0.2, st = max(1 - abs(s * 0.5), 0);
    s = (1 + sign(s) * (1 - st * st)) * 0.5;
    float gain = 0.05 * s, mid = 0.08;
    aces *= 1 + (yc <= 2.0 / 3.0 * mid ? gain : yc >= 2 * mid ? 0 : gain * (mid / yc - 0.5));
    float hue = atan2(sqrt(3.0) * (aces.g - aces.b), 2 * aces.r - aces.g - aces.b) * 57.29578;
    float hw = smoothstep(0, 1, 1 - abs(2 * hue / 135));
    aces.r += hw * hw * sat * (0.03 - aces.r) * (1 - 0.82);
    return aces;
}

float3 Film(float3 ap1)
{
    ap1 = lerp(ap1, mul(AP0_TO_AP1, mul(BLUE_FIX, mul(AP1_TO_AP0, ap1))), 0.6);
    float3 c = max(0, mul(AP0_TO_AP1, RrtSweeteners(mul(AP1_TO_AP0, ap1))));
    c = lerp(dot(c, AP1_Y).xxx, c, 0.96);
    c = FilmCurve(c);
    c = max(0, lerp(dot(c, AP1_Y).xxx, c, 0.93));
    return lerp(c, mul(AP0_TO_AP1, mul(BLUE_FIX_INV, mul(AP1_TO_AP0, c))), 0.6);
}

// Linear sRGB in, display-referred linear sRGB in [0, 1] out
float3 FilmicToneMap(float3 color)
{
    return saturate(mul(AP1_TO_SRGB, Film(max(0, mul(SRGB_TO_AP1, color)))));
}

#endif
