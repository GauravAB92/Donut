


// 1D quadratic range over x in [-1/2, +1/2].
// P = slope at x = -1/2, Q = slope at x = +1/2.
// z(x) = (Q-P)x^2/2 + (Q+P)x/2, with z(0) = 0
void Range1D(float P, float Q, out float zMin, out float zMax)
{
    float zL = -0.375f * P - 0.125f * Q;    // z(-1/2) = -Q/8 - 3P/8
    float zR =  0.125f * P + 0.375f * Q;    // z(+1/2) =  3Q/8 + P/8
    zMin = min(zL, zR);
    zMax = max(zL, zR);

    // Turning point x*, where the slope is inifinity
    
    float k = Q - P;                         // curvature
    if (abs(k) > 1e-12f)
    {
        float xs = -(Q + P) / (2.0f * k);
        if (abs(xs) <= 0.5f)                 // only if it lies inside the pixel
        {
            float zs = -(Q + P) * (Q + P) / (8.0f * k);
            zMin = min(zMin, zs);
            zMax = max(zMax, zs);
        }
    }
}

Range computeRange(float zView, float3 Nv, float4x4 proj, float2 resolution)
{
    Range r = (Range)0;

    // Signed view units per pixel. Screen +x = view +x, screen +y (down) = view -y
    float sx =  2.0f * abs(zView) / (proj[0][0] * resolution.x);
    float sy = -2.0f * abs(zView) / (proj[1][1] * resolution.y);

    // Normals at the 4 pixel edges
    float3 dNdu = ddx_fine(Nv);
    float3 dNdv = ddy_fine(Nv);
    float3 NL = Nv - 0.5f * dNdu;   // x = -1/2
    float3 NR = Nv + 0.5f * dNdu;   // x = +1/2
    float3 NT = Nv - 0.5f * dNdv;   // y = -1/2 (up)
    float3 NB = Nv + 0.5f * dNdv;   // y = +1/2 (down)

    // Larry's rule: Z is ~0 or flips sign -> surface doesn't fully cover the pixel
    const float kZEps = 1e-4f;
    bool silX = (NL.z * NR.z <= 0.0f) || (min(abs(NL.z), abs(NR.z)) < kZEps);
    bool silY = (NT.z * NB.z <= 0.0f) || (min(abs(NT.z), abs(NB.z)) < kZEps);
    r.silhouette = silX || silY;
    if (r.silhouette) return r;

    // Per-pixel slopes at the edges: slope = -X/Z, times view units per pixel
    float Pu = sx * (-NL.x / NL.z),  Qu = sx * (-NR.x / NR.z);
    float Pv = sy * (-NT.y / NT.z),  Qv = sy * (-NB.y / NB.z);

    // Two 1D passes
    float xMin, xMax, yMin, yMax;
    Range1D(Pu, Qu, xMin, xMax);
    Range1D(Pv, Qv, yMin, yMax);

    // max
    r.dMin = min(xMin, yMin);
    r.dMax = max(xMax,yMax);

    return r;
}

Range computeRangeClip(float w, float4 Nc, float2 resolution)  
{
    Range r = (Range)0;

    float4 dNdu = ddx_fine(Nc), dNdv = ddy_fine(Nc);
    float4 NL = Nc - 0.5f * dNdu,  NR = Nc + 0.5f * dNdu;
    float4 NT = Nc - 0.5f * dNdv,  NB = Nc + 0.5f * dNdv;

    // Larry's rule for infinite and slope sign changes within a pixelz
    const float kZEps = 1e-4f;
    bool silX = (NL.w * NR.w <= 0.0f) || (min(abs(NL.w), abs(NR.w)) < kZEps);
    bool silY = (NT.w * NB.w <= 0.0f) || (min(abs(NT.w), abs(NB.w)) < kZEps);
    r.silhouette = silX || silY;
    if (r.silhouette) return r;

    float Pu = (-NL.x / NL.w),  Qu = (-NR.x / NR.w);
    float Pv = (-NT.y / NT.w),  Qv = (-NB.y / NB.w);

    float xMin, xMax, yMin, yMax;
    Range1D(Pu, Qu, xMin, xMax);
    Range1D(Pv, Qv, yMin, yMax);

    r.dMin = min(xMin, yMin);
    r.dMax = max(xMax, yMax);
    return r;
}


// Clip-z version using the 3x3 inverse-transpose normal Nc = (Nx/P00, Ny/P11, Nz/a)
// Returns dMin/dMax as the change in CLIP Z (z_c, before the divide) across the pixel, relative to the centre.
// w = clip w of the fragment (= view z), a = projMatrix[2][2]
Range computeRangeClip3(float w, float3 Nc, float a, float2 resolution)
{
    Range r = (Range)0;

    // Clip-x/y extent of one pixel (x_c = X_ndc * w)
    float sx =  2.0f * abs(w) / resolution.x;
    float sy = -2.0f * abs(w) / resolution.y;      // screen +y is down

    // Normals at the 4 pixel edges
    float3 dNdu = ddx_fine(Nc), dNdv = ddy_fine(Nc);
    float3 NL = Nc - 0.5f * dNdu,  NR = Nc + 0.5f * dNdu;
    float3 NT = Nc - 0.5f * dNdv,  NB = Nc + 0.5f * dNdv;

    // Larry's rule on .z (= Nz/a, same sign as view Nz; threshold scaled to match the view-space test)
    const float kZEps = 1e-4f / a;
    bool silX = (NL.z * NR.z <= 0.0f) || (min(abs(NL.z), abs(NR.z)) < kZEps);
    bool silY = (NT.z * NB.z <= 0.0f) || (min(abs(NT.z), abs(NB.z)) < kZEps);
    r.silhouette = silX || silY;
    if (r.silhouette) return r;

    // Per-pixel slopes at the edges: delta z_c per pixel
    float Pu = sx * (-NL.x / NL.z),  Qu = sx * (-NR.x / NR.z);
    float Pv = sy * (-NT.y / NT.z),  Qv = sy * (-NB.y / NB.z);

    float xMin, xMax, yMin, yMax;
    Range1D(Pu, Qu, xMin, xMax);
    Range1D(Pv, Qv, yMin, yMax);

    // Same combination as computeRange (min/max). Use xMin + yMin / xMax + yMax for the corner-exact sum.
    r.dMin = min(xMin, yMin);
    r.dMax = max(xMax, yMax);
    return r;
}

Range computeRangeNDC(float3 Nndc, float2 resolution)
{
    Range r = (Range)0;

    float sx =  2.0f / resolution.x;          // NDC x per pixel: no w
    float sy = -2.0f / resolution.y;          // screen y points down

    float3 dNdu = ddx_fine(Nndc), dNdv = ddy_fine(Nndc);
    float3 NL = Nndc - 0.5f * dNdu,  NR = Nndc + 0.5f * dNdu;
    float3 NT = Nndc - 0.5f * dNdv,  NB = Nndc + 0.5f * dNdv;

    // Silhouette: Nndc.z = d/b -> 0 when the plane passes through the eye (seen edge-on).
    // "Near zero" is relative to x/y, i.e. the slope exceeds ~1e4.
    const float kRel = 1e-4f;

    // abs(x/z) > 1 / kRel  (same as ERAA-DEMO: a sign change inside the pixel is NOT treated as infinite)
    bool silX = (abs(NL.z) <= kRel * abs(NL.x)) || (abs(NR.z) <= kRel * abs(NR.x));
    bool silY = (abs(NT.z) <= kRel * abs(NT.y)) || (abs(NB.z) <= kRel * abs(NB.y));
    r.silhouette = silX || silY;
    if (r.silhouette) return r;

    float Pu = sx * (-NL.x / NL.z),  Qu = sx * (-NR.x / NR.z);   
    float Pv = sy * (-NT.y / NT.z),  Qv = sy * (-NB.y / NB.z);

    float xMin, xMax, yMin, yMax;
    Range1D(Pu, Qu, xMin, xMax);
    Range1D(Pv, Qv, yMin, yMax);

    r.dMin = min(xMin, yMin);          // or the sums, for the corners
    r.dMax = max(xMax, yMax);
    return r;
}