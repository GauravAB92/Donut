// ---------------------------------------------------------------------------
// Readable reference version of intersectPixel (line vs. pixel).
// Behaves the same as the optimized version; use it for understanding and debugging.
// Edge vertices are expected in the triangle's winding order.
// ---------------------------------------------------------------------------

// Pixel sides, measured clockwise in y-down screen space.
static const uint SIDE_TOP    = 0;   // TL -> TR
static const uint SIDE_RIGHT  = 1;   // TR -> BR
static const uint SIDE_BOTTOM = 2;   // BR -> BL
static const uint SIDE_LEFT   = 3;   // BL -> TL

// Pixel corners relative to the pixel center (pixel is 1x1).
// Corner k is the START of side k, corner (k+1)%4 is its END.
static const float2 CORNER_TL = float2(-0.5, -0.5);
static const float2 CORNER_TR = float2( 0.5, -0.5);
static const float2 CORNER_BR = float2( 0.5,  0.5);
static const float2 CORNER_BL = float2(-0.5,  0.5);

float2 getPixelCorner(uint k)
{
  if (k == 0) return CORNER_TL;
  if (k == 1) return CORNER_TR;
  if (k == 2) return CORNER_BR;
  return CORNER_BL;
}

// Signed value telling which side of the line (through linePos, along lineDir) testPos is on.
//   > 0 : one side,  < 0 : the other side,  = 0 : exactly on the line
float sideOfLine(float2 linePos, float2 lineDir, float2 testPos)
{
  float2 toTest = testPos - linePos;
  return lineDir.x * toTest.y - lineDir.y * toTest.x;   // 2D cross product
}

// A corner exactly on the line counts as positive. One fixed rule means every corner
// is classified once, so the line always crosses exactly 0 or 2 pixel sides.
bool isPositive(float value)
{
  return value >= 0.0;
}

// The line crosses the side from its start corner to its end corner.
// Returns how far along the side the crossing is, in [0,1], measured from the start corner.
// The side value changes linearly along the side, so we find where it reaches zero.
float findCrossingOnSide(float valueAtStart, float valueAtEnd)
{
  return valueAtStart / (valueAtStart - valueAtEnd);
}

struct PixelCrossing
{
  uint   side;          // SIDE_TOP .. SIDE_LEFT
  float  t;             // position along the side from its start corner, [0,1]
  float2 crossingPos;   // pixel-local position (relative to pixel center)
};

bool intersectPixel1(float2 ec[2], Bounds pixelBounds, out float pixelEdgeT[2],
                    out uint pixelEdgeIndex[2], out float2 intersections[2], out float4 intersectionSides)
{
  // ---- Step 1: move the line into pixel-local coordinates ------------------------
  // Working relative to the pixel center keeps precision independent of screen position.
  float2 pixelCenter = 0.5 * (pixelBounds.min + pixelBounds.max);
  float2 linePos     = ec[0] - pixelCenter;
  float2 lineDir     = ec[1] - ec[0];

  // ---- Step 2: find which side of the line each pixel corner is on ----------------
  float cornerValue[4];
  for (uint k = 0; k < 4; ++k)
  {
    cornerValue[k] = sideOfLine(linePos, lineDir, getPixelCorner(k));
  }

  // ---- Step 3: the line crosses a pixel side where its two corners differ ---------
  PixelCrossing crossings[2];
  crossings[0].side = 0; crossings[0].t = 0.0; crossings[0].crossingPos = float2(0.0, 0.0);
  crossings[1] = crossings[0];

  uint numCrossings = 0;
  intersectionSides = float4(0.0, 0.0, 0.0, 0.0);

  for (uint side = 0; side < 4; ++side)
  {
    uint startCorner = side;
    uint endCorner   = (side + 1) % 4;

    if (isPositive(cornerValue[startCorner]) != isPositive(cornerValue[endCorner]))
    {
      float  t           = findCrossingOnSide(cornerValue[startCorner], cornerValue[endCorner]);
      float2 crossingPos = lerp(getPixelCorner(startCorner), getPixelCorner(endCorner), t);

      if (numCrossings < 2)   // a straight line crosses at most 2 sides; guard against rounding
      {
        crossings[numCrossings].side        = side;
        crossings[numCrossings].t           = t;
        crossings[numCrossings].crossingPos = crossingPos;
      }
      intersectionSides[side] = 1.0;
      numCrossings++;
    }
  }

  // ---- Step 4: decide whether this is a real crossing -------------------------------
  // 0 crossings          : line misses the pixel
  // 2 crossings, 1 point : line only touches a corner
  // anything else        : degenerate input (zero-length edge, rounding)
  bool lineCrossesPixel = (numCrossings == 2) &&
                          any(crossings[0].crossingPos != crossings[1].crossingPos);

  // ---- Step 5: order the crossings along the edge direction ec[0] -> ec[1] -----------
  // crossings[0] = where the line ENTERS the pixel, crossings[1] = where it EXITS.
  // The coverage cases in intersectEdgeWithPixel depend on this order.
  float2 entryToExit = crossings[1].crossingPos - crossings[0].crossingPos;
  bool   reversed    = dot(entryToExit, lineDir) < 0.0;
  if (reversed)
  {
    PixelCrossing temp = crossings[0];
    crossings[0]       = crossings[1];
    crossings[1]       = temp;
  }

  // ---- Step 6: write outputs (screen-space positions, as before) ---------------------
  for (uint i = 0; i < 2; ++i)
  {
    pixelEdgeT[i]     = crossings[i].t;
    pixelEdgeIndex[i] = crossings[i].side;
    intersections[i]  = crossings[i].crossingPos + pixelCenter;
  }

  return lineCrossesPixel;
}


// Tests the edge as an infinite LINE (not a segment) against a 1x1 pixel.
// Pixel sides are measured clockwise in y-down screen space:
//   0 = top (TL->TR), 1 = right (TR->BR), 2 = bottom (BR->BL), 3 = left (BL->TL)
// pixelEdgeT[i] = distance of the crossing from that side's start corner, in [0,1].
// Crossings are ordered along the edge direction ec[0] -> ec[1] (the triangle's winding).
bool intersectPixel(float2 ec[2], Bounds pixelBounds, out float pixelEdgeT[2],
                    out uint pixelEdgeIndex[2], out float2 intersections[2], out float4 intersectionSides)
{
  const float2 C[4] = { float2(-0.5, -0.5), float2( 0.5, -0.5),
                        float2( 0.5,  0.5), float2(-0.5,  0.5) };   // TL, TR, BR, BL

  // Pixel-local coordinates: precision independent of screen position.
  float2 center = 0.5 * (pixelBounds.min + pixelBounds.max);
  float2 a      = ec[0] - center;
  float2 d      = ec[1] - ec[0];

  // Which side of the line each corner is on. Ties (F == 0) count as positive, so every
  // corner is classified exactly once -> always exactly 0 or 2 crossings.
  float F[4];
  bool  s[4];
  [unroll] for (uint k = 0; k < 4; ++k)
  {
    F[k] = d.x * (C[k].y - a.y) - d.y * (C[k].x - a.x);
    s[k] = (F[k] >= 0.0);
  }

  float  t0 = 0.0, t1 = 0.0;
  uint   i0 = 0,   i1 = 0;
  float2 p0 = 0.0, p1 = 0.0;
  uint   n  = 0;
  intersectionSides = float4(0.0, 0.0, 0.0, 0.0);

  [unroll] for (uint k = 0; k < 4; ++k)
  {
    uint k1 = (k + 1) & 3;
    if (s[k] != s[k1])                          // line crosses side k
    {
      float  u = F[k] / (F[k] - F[k1]);         // denominator != 0 since the classifications differ
      float2 p = lerp(C[k], C[k1], u);
      if (n == 0) { t0 = u; i0 = k; p0 = p; }   // only fixed array indices: no local-array spilling
      else        { t1 = u; i1 = k; p1 = p; }
      intersectionSides[k] = 1.0;
      ++n;
    }
  }

  // n != 2: degenerate edge (d == 0) or rounding with a near-zero-length edge.
  // p0 == p1: line just touches a corner.
  bool hit = (n == 2) && any(p0 != p1);

  // Order crossings along the edge direction: [0] = entry, [1] = exit.
  if (dot(p1 - p0, d) < 0.0)
  {
    float  tt = t0; t0 = t1; t1 = tt;
    uint   ii = i0; i0 = i1; i1 = ii;
    float2 pp = p0; p0 = p1; p1 = pp;
  }

  pixelEdgeT[0]     = t0;          pixelEdgeT[1]     = t1;
  pixelEdgeIndex[0] = i0;          pixelEdgeIndex[1] = i1;
  intersections[0]  = p0 + center; intersections[1]  = p1 + center;
  return hit;
}