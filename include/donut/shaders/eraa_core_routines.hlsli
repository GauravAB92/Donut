
#define MAX_EDGES_PER_PIXEL 3

struct Bounds {
  float2 min;
  float2 max;
};

struct Ray {
  float2 o;
  float2 dir;
};

#include "eraa_edge_coverage_routine.hlsli"

float computeXIntersection(float a, float b, float c, float y) {
  return -(b * y + c) / a;
}

float computeYIntersection(float a, float b, float c, float x) {
  return -(a * x + c) / b;
}

bool checkHorizontalBounds(float x, float boundLeft, float boundRight) {
  if ((x >= boundLeft) && (x <= boundRight)) {
    return true;
  }

  return false;
}

bool checkVerticalBounds(float y, float boundTop, float boundBottom) {
  if ((y >= boundTop) && (y <= boundBottom)) {
    return true;
  }

  return false;
}

float2x2 getInverseMatrix(float3 dx, float3 dy) {
  float det = dx.x * dy.y - dx.y * dy.x;
  if (abs(det) < 1e-6) {
    return float2x2(0, 0, 0, 0);
  }

  float2x2 mat = float2x2(dx.x, dy.x, dx.y, dy.y);

  float invDet = 1.0 / det;
  return float2x2(dy.y, -dy.x, -dx.y, dx.x) * invDet;
}

void findScreenSpaceEdges(float3 bc, out float2 triVertices[3])
{
  float2x2 invMatrix;

  // use hlsl invert
  // try fine derivatives
  invMatrix = getInverseMatrix(ddx(bc), ddy(bc));

  float2 baryVec0 = float2(1.0, 0.0) - bc.xy;
  float2 baryVec1 = float2(0.0, 1.0) - bc.xy;
  float2 baryVec2 = float2(0.0, 0.0) - bc.xy;

  float2 v0 = mul(invMatrix, baryVec0);
  float2 v1 = mul(invMatrix, baryVec1);
  float2 v2 = mul(invMatrix, baryVec2);

  triVertices[0] = v0;
  triVertices[1] = v1;
  triVertices[2] = v2;
}

bool intersectPixelBounds(Ray e, Bounds p, out float2 intersections[2],
                          out uint pixelEdgeIndex[2], out float pixelEdgeT[2]) 
                          {
  float2 invRayDir = 1.0 / e.dir;
  float tmin = 0.0, tmax = 0.0, tymin = 0.0, tymax = 0.0;
  uint numIntersections = 0;
  bool hFlipped = false, vFlipped = false;

  // Use sign[2] instead conditional
  if (invRayDir.x > 0.0) {
    tmin = (p.min.x - e.o.x) * invRayDir.x;
    tmax = (p.max.x - e.o.x) * invRayDir.x;
  } else {
    tmin = (p.max.x - e.o.x) * invRayDir.x;
    tmax = (p.min.x - e.o.x) * invRayDir.x;
    hFlipped = true;
  }

  if (invRayDir.y < 0.0) {
    tymin = ((p.min.y - e.o.y) * invRayDir.y);
    tymax = ((p.max.y - e.o.y) * invRayDir.y);
  } else {
    tymin = ((p.max.y - e.o.y) * invRayDir.y);
    tymax = ((p.min.y - e.o.y) * invRayDir.y);
    vFlipped = true;
  }

  // Valid intersection
  if ((tmin > tymax) || (tymin > tmax)) 
  {
    return false;
  }

  tmin = max(tmin, tymin);
  tmax = min(tmax, tymax);

  intersections[0] = e.o + e.dir * tmin;
  intersections[1] = e.o + e.dir * tmax;

  if (intersections[0].y == p.min.y) // Top Edge
  {
    pixelEdgeT[numIntersections] = intersections[numIntersections].x - p.min.x;
    pixelEdgeIndex[numIntersections++] = 0;
  } else if (intersections[0].x == p.max.x) // Right Edge
  {
    pixelEdgeT[numIntersections] = intersections[numIntersections].y - p.min.y;
    pixelEdgeIndex[numIntersections++] = 1;
  } else if (intersections[0].y == p.max.y) // Bottom Edge
  {
    pixelEdgeT[numIntersections] = intersections[numIntersections].x - p.max.x;
    pixelEdgeIndex[numIntersections++] = 2;
  } else if (intersections[0].x == p.min.x) // Left Edge
  {
    pixelEdgeT[numIntersections] = intersections[numIntersections].y - p.max.y;
    pixelEdgeIndex[numIntersections++] = 3;
  }

  if (numIntersections != 2) {
    if (intersections[1].y == p.min.y) // Top Edge
    {
      pixelEdgeT[numIntersections] =
          intersections[numIntersections].x - p.min.x;
      pixelEdgeIndex[numIntersections++] = 0;
    } else if (intersections[1].x == p.max.x) // Right Edge
    {
      pixelEdgeT[numIntersections] =
          intersections[numIntersections].y - p.min.y;
      pixelEdgeIndex[numIntersections++] = 1;
    } else if (intersections[1].y == p.max.y) // Bottom Edge
    {
      pixelEdgeT[numIntersections] =
          intersections[numIntersections].x - p.max.x;
      pixelEdgeIndex[numIntersections++] = 2;
    } else if (intersections[1].x == p.min.x) // Left Edge
    {
      pixelEdgeT[numIntersections] =
          intersections[numIntersections].y - p.max.y;
      pixelEdgeIndex[numIntersections++] = 3;
    }
  }

  if (hFlipped || vFlipped) {
    float pe = pixelEdgeT[0];
    pixelEdgeT[0] = pixelEdgeT[1];
    pixelEdgeT[1] = pe;

    uint pei = pixelEdgeIndex[0];
    pixelEdgeIndex[0] = pixelEdgeIndex[1];
    pixelEdgeIndex[1] = pei;
  }

  return (numIntersections == 2);
}

float intersectVerticalEdge(float2 e[2], float c) 
{
  float start =  e[0].x;
  float end   =  e[1].x;

  float denom = end - start;
  if (abs(denom) < 1e-8) {
    denom = 1e-8; // Avoid division by zero, treat as almost parallel
  }
  return (c - start) / denom;
}

float intersectHorizontalEdge(float2 e[2], float c) 
{
  float start = e[0].y;
  float end   = e[1].y;
  float denom = end - start;
  
  if (abs(denom) < 1e-8) {
      denom = 1e-8; // Avoid division by zero, treat as almost parallel
  }

  return (c - start) / denom;
}

// This assumes that the edge intersects pixels and is within the pixel
// side bounds
float intersectPixelCenterYaxis(float2 pixelCenter, float2 e[2]) 
{
  float dx = e[1].x - e[0].x;

  if(abs(dx) < 1e-4f)
  {
    dx = 1e-4f; // Avoid division by zero, treat as almost vertical
  }

  float t = (pixelCenter.x - e[0].x) / dx;
  return lerp(e[0].y, e[1].y, t);
}

float intersectPixelCenterXaxis(float2 pixelCenter, float2 e[2])
{
  float dy = e[1].y - e[0].y;
  if(abs(dy) < 1e-4f)
  {
    dy = 1e-4f; // Avoid division by zero, treat as almost horizontal
  }

  float t = (pixelCenter.y - e[0].y) / dy;
  return lerp(e[0].x, e[1].x, t);
}

//Old code
// bool intersectPixel(float2 ec[2], Bounds pixelCenter, out float pixelEdgeT[2],
//                     out uint pixelEdgeIndex[2], out float2 intersections[2], out float4 intersectionSides) 
// {

//   pixelEdgeIndex[0] = 0;
//   pixelEdgeIndex[1] = 0;
//   intersections[0]  = 0.0f;
//   intersections[1]  = 0.0f;
//   intersectionSides = float4(0.0,0.0,0.0,0.0);


//   Bounds e;
//   e.min.x = min(ec[0].x, ec[1].x);
//   e.min.y = min(ec[0].y, ec[1].y);
//   e.max.x = max(ec[0].x, ec[1].x);
//   e.max.y = max(ec[0].y, ec[1].y);

//   Bounds p = pixelCenter;

//   if (e.max.x < p.min.x || e.min.x > p.max.x || e.max.y < p.min.y || e.min.y > p.max.y)
//   {
//     return false;
//   }

//   int numIntersections = 0;
//   float triangleEdgeT[2];

//   // Top Edge
//   if (ec[0].y != ec[1].y) // avoid divide by zero
//   {
//     float t = intersectHorizontalEdge(ec, p.min.y);
//    // if (t >= 0.0 && t <= 1.0)
//     {
//       float2 intersectionPoint            = lerp(ec[0], ec[1], t);
//       if (intersectionPoint.x >= p.min.x && intersectionPoint.x < p.max.x) 
//       {
//         triangleEdgeT[numIntersections]   = t;
//         pixelEdgeT[numIntersections]      = intersectionPoint.x - p.min.x;
//         pixelEdgeIndex[numIntersections]  = 0;
//         intersections[numIntersections]   = intersectionPoint;
//         numIntersections++;
//         intersectionSides[0]              = 1.0;
//       }
//     }
//   }

//   // Right edge
//   if (ec[0].x != ec[1].x) // avoid divide by zero
//   {
//     float t = intersectVerticalEdge(ec, p.max.x);
//    // if(t >= 0.0 && t <= 1.0)
//     {
//       float2 intersectionPoint            = lerp(ec[0], ec[1], t);
//       if (intersectionPoint.y >= p.min.y && intersectionPoint.y < p.max.y) 
//       {
//         triangleEdgeT[numIntersections]    = t;
//         pixelEdgeT[numIntersections]       = intersectionPoint.y - p.min.y;
//         pixelEdgeIndex[numIntersections]   = 1;
//         intersections[numIntersections]    = intersectionPoint;
//         numIntersections++;
//         intersectionSides[1]               = 1.0;
//       }
//     }
//   }

//   // Bottom Edge
//   if (ec[0].y != ec[1].y) // avoid divide by zero
//   {
//     float t = intersectHorizontalEdge(ec, p.max.y);
//    // if (t >= 0.0 && t <= 1.0)
//     {
//       float2 intersectionPoint = lerp(ec[0], ec[1], t);
//       if (intersectionPoint.x > p.min.x && intersectionPoint.x <= p.max.x) {
//         triangleEdgeT[numIntersections] = t;
//         pixelEdgeT[numIntersections] = p.max.x - intersectionPoint.x;
//         pixelEdgeIndex[numIntersections] = 2;
//         intersections[numIntersections] = intersectionPoint;
//         numIntersections++;
//         intersectionSides[2] = 1.0;
//       }
//     }
//   }

//   // Left edge
//   if (ec[0].x != ec[1].x) {
//     float t = intersectVerticalEdge(ec, p.min.x);
//    // if (t >= 0.0 && t <= 1.0)
//     {
//       float2 intersectionPoint = lerp(ec[0], ec[1], t);
//       if (intersectionPoint.y > p.min.y && intersectionPoint.y <= p.max.y) {
//         triangleEdgeT[numIntersections] = t;
//         pixelEdgeT[numIntersections] = p.max.y - intersectionPoint.y;
//         pixelEdgeIndex[numIntersections] = 3;
//         intersections[numIntersections] = intersectionPoint;
//         numIntersections++;
//         intersectionSides[3] = 1.0;
//       }
//     }
//   }

//   if (numIntersections == 2 && (triangleEdgeT[1] < triangleEdgeT[0])) {
//     float te = triangleEdgeT[0];
//     triangleEdgeT[0] = triangleEdgeT[1];
//     triangleEdgeT[1] = te;

//     float pe = pixelEdgeT[0];
//     pixelEdgeT[0] = pixelEdgeT[1];
//     pixelEdgeT[1] = pe;

//     float pie = pixelEdgeIndex[0];
//     pixelEdgeIndex[0] = pixelEdgeIndex[1];
//     pixelEdgeIndex[1] = pie;

//     float2 isec2 = intersections[0];
//     intersections[0] = intersections[1];
//     intersections[1] = isec2;
//   }

//   return ((numIntersections == 2) && (triangleEdgeT[1] != triangleEdgeT[0]));
// }

// "No offset on this axis" (any |value| >= 1 works; 2.0 matches the xiyiA defaults).
static const float kNoIntercept = 2.0;

// Where the edge line crosses the pixel's center axes, relative to the pixel center
// (pixel-local, y-down):
//   xi = x where the line crosses y = 0,   yi = y where the line crosses x = 0.
// Only |xi| < 1 / |yi| < 1 produce offsets, so the divide happens only then.
// A line parallel to an axis falls out automatically (|g| < 0 is false).
void computeAxisIntercepts(float2 p0, float2 p1, out float xi, out float yi)
{
  float2 d = p1 - p0;
  float  g = p0.x * d.y - p0.y * d.x;                  // cross(p0, d)
  xi = (abs(g) < abs(d.y)) ?  g / d.y : kNoIntercept;
  yi = (abs(g) < abs(d.x)) ? -g / d.x : kNoIntercept;
}

// float4 calculateERAAOffsets(float xi, float yi, float A, bool isConservativelyGenerated)
// {

//   float coverage     = (A > 0.5) ? (1.0 - A) : A; //Keep the smallest area as coverage
  
//   float  kEps    = 0.0f;
//   float  kEps2   = 0.0f;
//   float  xe      = 0.0;     
//   float  ye      = 0.0;
//   float4 bLRUD   = float4(0, 0, 0, 0);

//   // Potential =D and U offsets
//   if( abs(yi) < 1.0)
//   {
//     ye  = 1.0 - abs(yi);
//     bLRUD.z = (yi > 0.0f) ? 0.0f : 1.0f; //Up
//     bLRUD.w = (1.0f - bLRUD.z );        //DOWN
//   }

//   // Determine R and L offsets possibilities
//   if(  abs(xi) < 1.0)
//   {
//     xe  = 1.0 - abs(xi);
//     bLRUD.x = (xi >= 0.0f) ? 0.0f : 1.0f; //Left
//     bLRUD.y = (1.0f - bLRUD.x);          //Right
//   }
  
//   // Calculate the offsets
//   float  s            =  (xe + ye); //avoid divide by zero
//   float  hori_ratio   =   yi / xi;
//   float  vert_ratio   =   xi / yi;
//   float  vOffset      =  (ye / s) * coverage;
//   float  hOffset      =  (xe / s) * coverage;
//   float  alpha        = 0.0f;
//   float4 vhOffsets    = float4(hOffset, hOffset, vOffset, vOffset); //vertical and horizontal offsets
//   float4 LRUD_primes  = float4(0, 0, 0, 0);                         //L' R' U' D'
  
//   LRUD_primes         = bLRUD * vhOffsets;
//   //Since D' + R' - D'R' = A - D'R'
//   //We need D = alpha * D' and R = alpha * R' and so on inorder to get D + R - DR = A
  
//   float inv_s = rcp(s);
//   float Q     = xe * ye * inv_s * inv_s;
//   float t     = saturate(1 - 4 * coverage * Q);
//   float sq_t  = sqrt(t);

//   alpha       = 2.0f / (1 + sq_t);  // TODO: use precomputed table and read value given xi and yi as input

//   float4 finalOffset =  LRUD_primes * alpha;
 
//   return finalOffset; //L' * alpha,  R' * alpha,  U' * alpha,  D' * alpha
// }

// A = min(coverage, 1 - coverage): the area on the far side of the line from the center, in [0, 0.5].
// Returns L, R, U, D offsets.
float4 calculateERAAOffsets(float xi, float yi, float A)
{
  float xe = saturate(1.0 - abs(xi));                  // horizontal weight
  float ye = saturate(1.0 - abs(yi));                  // vertical weight
  float s  = xe + ye;
  if (s <= 0.0)
    return float4(0.0, 0.0, 0.0, 0.0);

  float h = (xe / s) * A;                              // L' or R'
  float v = (ye / s) * A;                              // U' or D'

  // Scale so that  H + V - H*V = A  with H = alpha*h, V = alpha*v  (smaller root).
  float Q     = (xe * ye) / (s * s);
  float alpha = 2.0 / (1.0 + sqrt(saturate(1.0 - 4.0 * A * Q)));

  // Point toward the side the line is on. Ties (line through the center) go R / U,
  // same as the current code.
  float toRight = (xi >= 0.0) ? 1.0 : 0.0;
  float toDown  = (yi >  0.0) ? 1.0 : 0.0;

  return float4((1.0 - toRight) * h, toRight * h,
                (1.0 - toDown)  * v, toDown  * v) * alpha;   // L, R, U, D
}


// p0, p1: the edge line's two pixel-boundary crossings, relative to the pixel center.
float4 evaluateERAAMetaData(float2 p0, float2 p1, float A, out float o_dx, out float o_dy)
{
  float xi, yi;
  computeAxisIntercepts(p0, p1, xi, yi);
  o_dx = xi;
  o_dy = yi;
  return calculateERAAOffsets(xi, yi, A);
}

bool intersectEdgeWithPixel(
    float4 i_position,
    float2 triangleCoords[3],
    float2 edgeVertices[2],
    float3 barycentricCoords,
    bool   isConservativelyGenerated,
    bool   explicitEdge,
    out float4 color,
    out float3 xiyiA
    )
{
    // This function is used to evaluate the silhouette edges
    float4 intersectedSide     					          =  float4(0.0, 0.0, 0.0, 0.0);
    float2 intersections[2]    					          = {float2(0.0, 0.0), float2(0.0, 0.0)};
    float2 pixelPos               				        = i_position.xy;
    float2 baseOffset                             = pixelPos; 
    float pixelEdgeT[2]                           = {0.0, 0.0};
    float numIntersecs                            =  0.0;
    float edgeCoverage                            =  0.0;
    uint pixelEdgeIndex[2] 						            = {0, 0};
    bool intersecting                             = false;
  
    Bounds pixelBounds;
    pixelBounds.min = baseOffset + float2(-0.5, -0.5);
    pixelBounds.max = baseOffset + float2( 0.5,  0.5);

    edgeCoverage = 0.0;

    float2 P1       =  edgeVertices[0];
    float2 P2       =  edgeVertices[1];


    float2 ec[2]    = {P1, P2};
    float2 isecs[2] = {float2(0.0, 0.0), float2(0.0, 0.0)};     

    bool only_adjacent = false;
    color = float4(0.0, 0.0, 0.0, 0.0);
    
    float3 localXiYiA = float3(2.0, 2.0, 1.0);

    if(intersectPixel(ec, pixelBounds, pixelEdgeT, pixelEdgeIndex, isecs, intersectedSide))
    {
        uint c = (pixelEdgeIndex[1] - pixelEdgeIndex[0] + 4) % 4;

        switch (c) 
        {
            case 0:
                break;
            case 1:
                edgeCoverage  = 1.0f - (((1.0f - pixelEdgeT[0]) * pixelEdgeT[1]) * 0.5f);
                only_adjacent = true;
                break;
            case 2:
                edgeCoverage  = ((pixelEdgeT[0] + (1.0f - pixelEdgeT[1])) * 0.5f);
                break;
            case 3:
                only_adjacent = true;
                edgeCoverage  = ((pixelEdgeT[0] * (1.0f - pixelEdgeT[1]))) * 0.5f;
            break;
        }

      // float2 v0 = triangleCoords[0];
      // float2 v1 = triangleCoords[1];
      // float2 v2 = triangleCoords[2];
      // float  signedArea2 = (v1.x - v0.x) * (v2.y - v0.y) - (v1.y - v0.y) * (v2.x - v0.x);
      // bool   isClockwiseOnScreen = (signedArea2 > 0.0);   // y-down: > 0 means clockwise

      // if (!isClockwiseOnScreen)
      // {
      //     edgeCoverage = 1.0 - edgeCoverage;
      // }


        intersections[0] = isecs[0];
        intersections[1] = isecs[1];

        float xi                  =   0.0;
        float yi                  =   0.0;
        float2 outputIntersectedEdge[2];
        float2 intersectedEdge[2] = {intersections[0], intersections[1]};

        float  A  = min(edgeCoverage, 1.0 - edgeCoverage);
        float2 p0 = isecs[0] - pixelPos;   // better: have intersectPixel output pixel-local points directly
        float2 p1 = isecs[1] - pixelPos;
        float4 resultOffsets = evaluateERAAMetaData(p0, p1, A, xi, yi);

        outputIntersectedEdge   = intersectedEdge;
        color                   = resultOffsets;
        intersecting            = true;
        localXiYiA              = float3(xi, yi, A);
     }

    xiyiA = localXiYiA;
  
  return intersecting;
}


float Cross2D(float2 a, float2 b)
{
    return a.x * b.y - a.y * b.x;
}

// Rasterizer fixed point: 16.8 (1/256 px).
int2 toFixed(float2 p)
{
    return int2(round(p * 256.0));            // exact for snapped vertices and pixel centers
}

// cross(b - a, p - a), exact: coordinates < 2^24, products < 2^48.
int64_t edgeFunction(int2 a, int2 b, int2 p)
{
    int2 e = b - a;
    int2 d = p - a;
    return (int64_t)e.x * d.y - (int64_t)e.y * d.x;
}

// Top-left rule for a clockwise-on-screen (y-down) triangle, interior on the edge's right:
//   top edge  = exactly horizontal, going right (interior below)
//   left edge = going up (interior to its right)
bool isTopLeftEdge(int2 e)
{
    return (e.y == 0 && e.x > 0) || (e.y < 0);
}

bool coversSample(int64_t w, int2 e)
{
    return (w > 0) || (w == 0 && isTopLeftEdge(e));
}

// Same inside/outside decision as the hardware rasterizer, for either winding.
bool pixelInsideTest(float2 vf[3], float2 pf)
{
    int2 v0 = toFixed(vf[0]);
    int2 v1 = toFixed(vf[1]);
    int2 v2 = toFixed(vf[2]);
    int2 p  = toFixed(pf);

    int64_t area2 = edgeFunction(v0, v1, v2);   // > 0: clockwise on screen
    if (area2 == 0)
        return false;                            // degenerate: rasterizer draws nothing
    if (area2 < 0)
    {
        int2 t = v1; v1 = v2; v2 = t;            // make it clockwise; keeps top-left meaning intact
    }

    return coversSample(edgeFunction(v0, v1, p), v1 - v0) &&
           coversSample(edgeFunction(v1, v2, p), v2 - v1) &&
           coversSample(edgeFunction(v2, v0, p), v0 - v2);
}