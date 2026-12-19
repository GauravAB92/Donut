
//=============================================================================================
// Extent from AA edge
//=============================================================================================
// 1 : extent = min NDC depth of the AA (silhouette/discontinuity) edge portion inside the pixel
// 0 : old definition (min of the triangle depth plane at the 4 pixel corners)
#ifndef EXTENT_FROM_AA_EDGE
#define EXTENT_FROM_AA_EDGE 1
#endif

// For pixels with no AA edge (only used when EXTENT_FROM_AA_EDGE == 1):
// 1 : fall back to the old corner-plane extent
// 0 : write "no extent" (1.0f = far, same as the texture clear value)
#ifndef EXTENT_FALLBACK_TO_PLANE
#define EXTENT_FALLBACK_TO_PLANE 1
#endif

// Liang-Barsky: clip segment p0->p1 (t in [0,1]) against axis-aligned box. Returns the parametric
// interval [t0, t1] of the segment inside the box.
bool clipSegmentToBox(float2 p0, float2 p1, float2 bmin, float2 bmax, out float t0, out float t1)
{
    t0 = 0.0f;
    t1 = 1.0f;
    float2 d = p1 - p0;

    float p[4] = { -d.x,  d.x, -d.y,  d.y };
    float q[4] = { p0.x - bmin.x, bmax.x - p0.x, p0.y - bmin.y, bmax.y - p0.y };

    [unroll]
    for (int i = 0; i < 4; ++i)
    {
        if (abs(p[i]) < 1e-12f)
        {
            if (q[i] < 0.0f) return false;     // parallel and outside
        }
        else
        {
            float r = q[i] / p[i];
            if (p[i] < 0.0f) t0 = max(t0, r);
            else             t1 = min(t1, r);
        }
    }
    return t0 <= t1;
}

// Min/max NDC depth of the screen-space edge P1->P2 clipped to the pixel square around pixelCenter.
// z1/z2 are the NDC depths at P1/P2. NDC depth is affine in screen space along a projected edge,
// so linear interpolation in screen-space t is exact (no perspective correction needed).
// No derivatives used -> safe to call from non-uniform control flow (inside the edge loop).
bool evaluateEdgeExtent(float2 pixelCenter, float2 P1, float2 P2, float z1, float z2,
                        out float edgeZMin, out float edgeZMax)
{
    edgeZMin = 1.0f;
    edgeZMax = 1.0f;

    float t0, t1;
    if (!clipSegmentToBox(P1, P2, pixelCenter - 0.5f, pixelCenter + 0.5f, t0, t1))
        {
            float2 d = P2 - P1;
            float  t = saturate(dot(pixelCenter - P1, d) / max(dot(d, d), 1e-12f));
            edgeZMin = edgeZMax = lerp(z1, z2, t);
            return true;
        }

    float za = lerp(z1, z2, t0);
    float zb = lerp(z1, z2, t1);
    edgeZMin = min(za, zb);
    edgeZMax = max(za, zb);
    return true;
}

// NDC depth -> view-space z. For a standard perspective projection view z depends only on NDC z,
// so x/y can be anything (0 here).
float ndcToViewZ(float ndcZ, float4x4 inverseProjMatrix)
{
    float4 v = mul(inverseProjMatrix, float4(0.0f, 0.0f, ndcZ, 1.0f));
    return (abs(v.w) > 1e-12f) ? (v.z / v.w) : 0.0f;
}
