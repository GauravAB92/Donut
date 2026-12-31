// The tone mapping operators of tonemapping_ps.hlsl, and the tone curve of each as a function of one number.
// For HLSL and C++: the shader applies these curves, and the application draws and edits the same ones.
//
// Every operator is: steps on the colour, then its tone curve, then more steps on the colour. The curve is the only
// part that an edited curve replaces (ToneMappingParameters::toneCurve). A grey goes through the other steps
// unchanged, so TmcCurveToDisplay(op, TmcCurve(op, x)) is what the operator makes of a grey x.
//
// x is the scene's linear value with the exposure applied, as the operator gets it.
#ifndef TONEMAP_CURVES_H
#define TONEMAP_CURVES_H

// The operators. The numbers are those of donut::render::ToneMapOperator.
#define TONEMAP_REINHARD        0   // Donut's own: Reinhard with a white point, on the luminance
#define TONEMAP_UNREAL_FILMIC   1   // ACES-based curve in the style of Unreal Engine (filmic_tonemapping.hlsli)
#define TONEMAP_ACES_HILL       2   // Stephen Hill's fit of the ACES RRT and sRGB ODT
#define TONEMAP_ACES_NARKOWICZ  3   // Krzysztof Narkowicz's fit of the ACES curve, per channel
#define TONEMAP_UNCHARTED2      4   // John Hable's filmic curve of Uncharted 2
#define TONEMAP_LOTTES          5   // Timothy Lottes, "Advanced Techniques and Optimization of HDR Color Pipelines" (2016)
#define TONEMAP_UCHIMURA        6   // Hajime Uchimura's curve of Gran Turismo Sport (2017)
#define TONEMAP_GT7             7   // Gran Turismo 7 (Polyphony Digital, SIGGRAPH 2025), for an SDR display
#define TONEMAP_AGX             8   // AgX (Troy Sobotka), in Benjamin Wrensch's minimal form
#define TONEMAP_KHRONOS_NEUTRAL 9   // Khronos PBR Neutral
#define TONEMAP_LINEAR          10  // no curve: the colour is clipped at 1
#define TONEMAP_COUNT           11

// An edited tone curve is a table: TONE_CURVE_TABLE_SIZE values of the curve, at x from 2^MIN_LOG2 to 2^MAX_LOG2 in
// equal steps of log2(x). Below the first x the curve has the first value.
#define TONE_CURVE_TABLE_SIZE       2048
#define TONE_CURVE_TABLE_MIN_LOG2   (-16.0f)
#define TONE_CURVE_TABLE_MAX_LOG2   (10.0f)

// The Unreal Filmic curve is made for less exposure than the others: the tone mapper scales its input by this
#define TONEMAP_UNREAL_FILMIC_EXPOSURE 0.283f

// A C++ file includes <cmath> before this file. (An include here, for C++ alone, would stop the shader build: its
// scan for changed files reads every #include, whatever #if is around it.)
#ifdef __cplusplus
namespace donut::render::tonecurves
{
using std::pow;
using std::exp;
using std::log;
using std::log2;
using std::log10;
using std::sqrt;
#define TMC_FN inline
#else
#define TMC_FN
#endif

TMC_FN float TmcMax(float a, float b) { return a > b ? a : b; }
TMC_FN float TmcMin(float a, float b) { return a < b ? a : b; }
TMC_FN float TmcSaturate(float x) { return x < 0.0f ? 0.0f : (x > 1.0f ? 1.0f : x); }
TMC_FN float TmcSmoothstep(float edge0, float edge1, float x)
{
    float t = TmcSaturate((x - edge0) / (edge1 - edge0));
    return t * t * (3.0f - 2.0f * t);
}

// Donut's Reinhard curve, of the luminance
TMC_FN float TmcReinhard(float x, float whitePointInvSquared)
{
    return x * (1.0f + x * whitePointInvSquared) / (1.0f + x);
}

// The curve of FilmCurve() in filmic_tonemapping.hlsli, for one number. The shader uses that function; this one is
// for the application.
TMC_FN float TmcUnrealFilmic(float x)
{
    const float slope = 0.88f, toe = 0.55f, shoulder = 0.26f, blackClip = 0.0f, whiteClip = 0.04f, grey = 0.18f;
    const float toeScale = 1.0f + blackClip - toe, shoulderScale = 1.0f + whiteClip - shoulder;
    const float bt = (grey + blackClip) / toeScale - 1.0f;
    const float toeMatch = log10(grey) - 0.5f * log((1.0f + bt) / (1.0f - bt)) * (toeScale / slope);
    const float straightMatch = (1.0f - toe) / slope - toeMatch;
    const float shoulderMatch = shoulder / slope - straightMatch;
    float lx = log10(TmcMax(x, 1e-8f));
    float straight = slope * (lx + straightMatch);
    float lo = -blackClip + 2.0f * toeScale / (1.0f + exp(-2.0f * slope / toeScale * (lx - toeMatch)));
    float hi = 1.0f + whiteClip - 2.0f * shoulderScale / (1.0f + exp(2.0f * slope / shoulderScale * (lx - shoulderMatch)));
    lo = lx < toeMatch ? lo : straight;
    hi = lx > shoulderMatch ? hi : straight;
    float t = TmcSaturate((lx - toeMatch) / (shoulderMatch - toeMatch));
    if (shoulderMatch < toeMatch) t = 1.0f - t;
    t = (3.0f - 2.0f * t) * t * t;
    return lo + (hi - lo) * t;
}

// Stephen Hill's fit of the ACES RRT and ODT (BakingLab). The input is scaled by 1 / 0.6, as three.js does, so that
// the picture is about as bright as with the other curves.
TMC_FN float TmcAcesHill(float x)
{
    x *= 1.0f / 0.6f;
    float a = x * (x + 0.0245786f) - 0.000090537f;
    float b = x * (0.983729f * x + 0.4329510f) + 0.238081f;
    return a / b;
}

// Krzysztof Narkowicz, "ACES Filmic Tone Mapping Curve" (2016), with the 0.6 on the input that the article gives
// for the look of the original
TMC_FN float TmcAcesNarkowicz(float x)
{
    x *= 0.6f;
    return (x * (2.51f * x + 0.03f)) / (x * (2.43f * x + 0.59f) + 0.14f);
}

// John Hable, "Filmic Tonemapping Operators" (2010): the curve of Uncharted 2, with its exposure bias of 2 and its
// linear white of 11.2
TMC_FN float TmcHablePartial(float x)
{
    const float A = 0.15f, B = 0.50f, C = 0.10f, D = 0.20f, E = 0.02f, F = 0.30f;
    return ((x * (A * x + C * B) + D * E) / (x * (A * x + B) + D * F)) - E / F;
}
TMC_FN float TmcUncharted2(float x)
{
    return TmcHablePartial(2.0f * x) / TmcHablePartial(11.2f);
}

// Timothy Lottes (2016): contrast 1.6, shoulder 0.977, 0.18 comes out as 0.267, and 8 as white
TMC_FN float TmcLottes(float x)
{
    const float a = 1.6f, d = 0.977f, hdrMax = 8.0f, midIn = 0.18f, midOut = 0.267f;
    const float b = (-pow(midIn, a) + pow(hdrMax, a) * midOut) / ((pow(hdrMax, a * d) - pow(midIn, a * d)) * midOut);
    const float c = (pow(hdrMax, a * d) * pow(midIn, a) - pow(hdrMax, a) * pow(midIn, a * d) * midOut) / ((pow(hdrMax, a * d) - pow(midIn, a * d)) * midOut);
    x = TmcMax(x, 0.0f);
    return pow(x, a) / (pow(x, a * d) * b + c);
}

// Hajime Uchimura, "HDR theory and practice" (CEDEC 2017): the curve of Gran Turismo Sport.
// Maximum brightness 1, contrast 1, linear section from 0.22 over 0.4 of the range, toe 1.33
TMC_FN float TmcUchimura(float x)
{
    const float P = 1.0f, a = 1.0f, m = 0.22f, l = 0.4f, c = 1.33f, b = 0.0f;
    const float l0 = ((P - m) * l) / a;
    const float S0 = m + l0;
    const float S1 = m + a * l0;
    const float C2 = (a * P) / (P - S1);
    const float CP = -C2 / P;
    x = TmcMax(x, 0.0f);
    float w0 = 1.0f - TmcSmoothstep(0.0f, m, x);
    float w2 = x >= m + l0 ? 1.0f : 0.0f;
    float w1 = 1.0f - w0 - w2;
    float T = m * pow(x / m, c) + b;
    float S = P - (P - S1) * exp(CP * (x - S0));
    float L = m + a * (x - m);
    return T * w0 + L * w1 + S * w2;
}

// The curve of the Gran Turismo 7 tone mapper (GTToneMappingCurveV2), with its parameters for an SDR display.
// From the sample implementation published with "Driving Toward Reality: Physically Based Tone Mapping and Perceptual
// Fidelity in Gran Turismo 7" (SIGGRAPH 2025), gt7_tone_mapping.cpp, Copyright (c) 2025 Polyphony Digital Inc.,
// MIT License; the license text is in tonemap_operators.hlsli.
// The sample works with frame buffer values, where 1 is 100 cd/m2, and its SDR paper white is 250 cd/m2. Here the
// scene's 1 is that paper white: x times TMC_GT7_PAPER_WHITE is the frame buffer value. The result is a frame buffer
// value too, up to TMC_GT7_PAPER_WHITE.
#define TMC_GT7_PAPER_WHITE 2.5f
TMC_FN float TmcGt7(float x)
{
    const float peak = TMC_GT7_PAPER_WHITE, alpha = 0.25f, midPoint = 0.538f, linearSection = 0.444f, toeStrength = 1.280f;
    const float k = (linearSection - 1.0f) / (alpha - 1.0f);
    const float kA = peak * linearSection + peak * k;
    const float kB = -peak * k * exp(linearSection / k);
    const float kC = -1.0f / (k * peak);
    x = TmcMax(x, 0.0f) * TMC_GT7_PAPER_WHITE;
    if (x < linearSection * peak)
    {
        float weightLinear = TmcSmoothstep(0.0f, midPoint, x);
        float toeMapped = midPoint * pow(x / midPoint, toeStrength);
        return (1.0f - weightLinear) * toeMapped + weightLinear * x;
    }
    return kA + kB * exp(x * kC);
}

// AgX's default contrast, in Benjamin Wrensch's polynomial fit ("Minimal AgX Implementation", 2023): x, after the
// inset matrix, in log2 from -12.47393 to 4.026069. The result is encoded for the display (a power of 2.2).
TMC_FN float TmcAgx(float x)
{
    const float minEv = -12.47393f, maxEv = 4.026069f;
    float v = log2(TmcMax(x, 1e-10f));
    v = (TmcMin(TmcMax(v, minEv), maxEv) - minEv) / (maxEv - minEv);
    float v2 = v * v, v4 = v2 * v2;
    return 15.5f * v4 * v2 - 40.14f * v4 * v + 31.96f * v4 - 6.868f * v2 * v + 0.4298f * v2 + 0.1191f * v - 0.00232f;
}

// Khronos PBR Neutral (2024). The operator takes an offset off the colour, by its smallest channel, and then
// compresses the largest one, the peak.
TMC_FN float TmcNeutralOffset(float smallest)
{
    return smallest < 0.08f ? smallest - 6.25f * smallest * smallest : 0.04f;
}
TMC_FN float TmcNeutralCompress(float peak)
{
    const float startCompression = 0.8f - 0.04f;
    const float d = 1.0f - startCompression;
    return peak < startCompression ? peak : 1.0f - d * d / (peak + d - startCompression);
}
// What it makes of a grey x
TMC_FN float TmcNeutral(float x)
{
    x = TmcMax(x, 0.0f);
    return TmcNeutralCompress(x - TmcNeutralOffset(x));
}
// The grey that has this peak once its offset is taken off: where the operator reads an edited curve
TMC_FN float TmcNeutralGreyOfPeak(float peak)
{
    return peak < 0.04f ? sqrt(TmcMax(peak, 0.0f) / 6.25f) : peak + 0.04f;
}

// The operator's own tone curve
TMC_FN float TmcCurve(int op, float x, float whitePointInvSquared)
{
    switch (op)
    {
    case TONEMAP_REINHARD:          return TmcReinhard(x, whitePointInvSquared);
    case TONEMAP_UNREAL_FILMIC:     return TmcUnrealFilmic(x);
    case TONEMAP_ACES_HILL:         return TmcAcesHill(x);
    case TONEMAP_ACES_NARKOWICZ:    return TmcAcesNarkowicz(x);
    case TONEMAP_UNCHARTED2:        return TmcUncharted2(x);
    case TONEMAP_LOTTES:            return TmcLottes(x);
    case TONEMAP_UCHIMURA:          return TmcUchimura(x);
    case TONEMAP_GT7:               return TmcGt7(x);
    case TONEMAP_AGX:               return TmcAgx(x);
    case TONEMAP_KHRONOS_NEUTRAL:   return TmcNeutral(x);
    default:                        return x;
    }
}

// What the operator's last steps make of a grey with this curve value: its linear value on the display, 0 to 1
TMC_FN float TmcCurveToDisplay(int op, float c)
{
    switch (op)
    {
    case TONEMAP_GT7:   return TmcSaturate(c / TMC_GT7_PAPER_WHITE);
    case TONEMAP_AGX:   return pow(TmcSaturate(c), 2.2f);
    default:            return TmcSaturate(c);
    }
}

// The reverse of TmcCurveToDisplay, for a display value from 0 to 1
TMC_FN float TmcDisplayToCurve(int op, float display)
{
    switch (op)
    {
    case TONEMAP_GT7:   return display * TMC_GT7_PAPER_WHITE;
    case TONEMAP_AGX:   return pow(TmcSaturate(display), 1.0f / 2.2f);
    default:            return display;
    }
}

#ifdef __cplusplus
}
#endif

#endif // TONEMAP_CURVES_H
