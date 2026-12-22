/*
* Copyright (c) 2014-2024, NVIDIA CORPORATION. All rights reserved.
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

#ifndef USE_GS_ADJACENCY_DATA
#define USE_GS_ADJACENCY_DATA 1
#endif
#define DEBUG_OFFSETS 0
#define DETECT_IMPLICIT_EDGES 1

// Debug view ("Show AA Edges" in the UI). Set from C++ (ERAAPass::CreatePixelShader).
// When 1, the offsets texture stores a debug color instead of LRUD offsets:
// silhouette edges = white, discontinuity edges = yellow.
#ifndef ERAA_SHOW_DETECTED_EDGES
#define ERAA_SHOW_DETECTED_EDGES 0
#endif

#ifndef BOUNDARY_EDGE_DETECTION
#define BOUNDARY_EDGE_DETECTION 1
#endif

#define ERAA_EDGE_BIT_SILHOUETTE     1u
#define ERAA_EDGE_BIT_DISCONTINUITY  2u

#pragma pack_matrix(row_major)

#include <donut/shaders/forward_cb.h>
#include <donut/shaders/forward_vertex.hlsli>
#include <donut/shaders/binding_helpers.hlsli>
#include <donut/shaders/eraa_shared_data.hlsli>
#include <donut/shaders/eraa_range_routines.hlsli>
#include <donut/shaders/eraa_core_routines.hlsli>
#include <donut/shaders/eraa_silhouette_edge_routines.hlsli>
#include <donut/shaders/eraa_extent_data_routines.hlsli>
#include <donut/shaders/eraa_intersection_edge_routines.hlsli>

DECLARE_CBUFFER(ForwardShadingViewConstants, g_ForwardView, FORWARD_BINDING_VIEW_CONSTANTS, FORWARD_SPACE_VIEW);


void detectExplicitEdges(
in GSOutputERAA Input,
float4 posScreen,
bool isConservativelyGenerated,
float3 barycentricCoords,
out float4 outputColor,
out bool backFace,
out EdgeType edgeType, 
out float4 edgeCoords[3], 
out float3 xiyiA,
out float  o_confidence,
out uint   o_aaEdgeMask,        // bit i set -> edge i (vertex i -> i+1) is an AA edge crossing this pixel
out uint   o_edgeTypeMask)      // ERAA_EDGE_BIT_* of every AA edge type crossing this pixel
{
    outputColor         = float4(0.0, 0.0, 0.0, 0.0);
    edgeType            = EdgeType::Edge_None;
    float3 localxiyiA   = float3(0.0f, 0.0f, 0.0f);
    o_confidence        = 1.0f;

    backFace                = false;
    float3 computedNormal   = float3(0.0, 0.0, 0.0);
	float3 viewVector       =  -normalize(Input.posVS.xyz);  

    o_aaEdgeMask            = 0u;
    o_edgeTypeMask          = 0u;
              
	for(int edgeIdx = 0; edgeIdx < 3; ++edgeIdx)
	{
        float4 LRUDOffsets      = float4(0.0, 0.0, 0.0, 0.0);
		float2 edgeVertices[2]  = {Input.posScreenSpace[edgeIdx], Input.posScreenSpace[(edgeIdx + 1) % 3]};
        float  confidence       = 1.0f;
        bool   aaEdge           = false;

        viewVector = -Input.posViewSpace[edgeIdx];

    	if(intersectEdgeWithPixel(posScreen, Input.posScreenSpace, edgeVertices, barycentricCoords, isConservativelyGenerated, true, LRUDOffsets, localxiyiA))
        { 
            #if USE_GS_ADJACENCY_DATA
#if BOUNDARY_EDGE_DETECTION
                if(Input.isDiscontinuityEdge[edgeIdx])
                {
                    outputColor     = max(outputColor,  LRUDOffsets);
                    edgeType        = EdgeType::Edge_Discontinuity;
                    aaEdge          = true;
                    o_edgeTypeMask |= ERAA_EDGE_BIT_DISCONTINUITY;
                }
                else
#endif
                if(detectSilhouetteEdgeVS_GSADJ(normalize(Input.surfaceNormalVS), normalize(Input.adjSurfaceNormalsVS[edgeIdx]),viewVector))
                {
                    outputColor     = max(outputColor,  LRUDOffsets);
                    edgeType        = EdgeType::Edge_Silhouette;
                    o_edgeTypeMask |= ERAA_EDGE_BIT_SILHOUETTE;
                    aaEdge          = true;
                }
            #else 
                
                #if 1
                    if(detectSilhouetteEdgeVS(edgeIdx, Input.normalVS,Input.posViewSpace, Input.surfaceNormalVS, viewVector))
                    {
                        outputColor     = max(outputColor,  LRUDOffsets);
                        edgeType        = EdgeType::Edge_Silhouette;
                        o_edgeTypeMask |= ERAA_EDGE_BIT_SILHOUETTE;
                        aaEdge          = true;
                    }
                #elif 0
                    if(detectSilhouetteEdgeVS2(edgeIdx, Input.normalVS, Input.posViewSpace,  Input.surfaceNormalVS, viewVector))
                    {
                        outputColor     = max(outputColor,  LRUDOffsets);
                        edgeType        = EdgeType::Edge_Silhouette;
                    o_edgeTypeMask |= ERAA_EDGE_BIT_SILHOUETTE;
                        aaEdge          = true;
                    }
                #elif 0
                    if(detectSilhouetteEdgeVS3(edgeIdx, Input.normalVS, Input.posViewSpace, Input.surfaceNormalVS, viewVector))
                    {
                        outputColor     = max(outputColor,  LRUDOffsets * confidence);
                        edgeType        = EdgeType::Edge_Silhouette;
                    o_edgeTypeMask |= ERAA_EDGE_BIT_SILHOUETTE;
                        aaEdge          = true;
                        o_confidence    = confidence;
                    }
                #elif 0
                    if(detectSilhouetteEdgeVSConfidenceTest(edgeIdx, Input.normalVS, Input.posViewSpace, Input.surfaceNormalVS, viewVector, confidence))
                    {
                        outputColor     = max(outputColor,  LRUDOffsets * confidence);
                        edgeType        = EdgeType::Edge_Silhouette;
                    o_edgeTypeMask |= ERAA_EDGE_BIT_SILHOUETTE;
                        aaEdge          = true;
                        o_confidence    = confidence;
                    }
                #endif

            #endif

            edgeCoords[edgeIdx] = float4(edgeVertices[0].xy, edgeVertices[1].xy);
            xiyiA = localxiyiA;

            if (aaEdge)
            {
                o_aaEdgeMask |= (1u << edgeIdx);
            }
		}
	}
}


bool detectImplicitEdges(
    float2 pixelCenter,
    float currDepths          [9],
    float prevDepths          [9],
    float depthDiffs          [9],
    float prevExtents         [9],
    bool  pixelInTriangle     [9],
    float extent,
    float extent_prev,
    out float4 LRUDOffsets)
{
    LRUDOffsets = float4(0.0, 0.0, 0.0, 0.0);
    float eprime = 0.0f;
    float3 xiyiA = float3(0.0f, 0.0f, 0.0f);
    float4 edgeSegment = float4(0.0f, 0.0f, 0.0f, 0.0f);

    return buildIntersectionEdge(
        pixelCenter,
        currDepths,
        prevDepths,
        depthDiffs,
        prevExtents,
        pixelInTriangle,
        extent,
        extent_prev,
        LRUDOffsets,
        xiyiA,
        eprime,
        edgeSegment
        );
}


void main_ps(
    in float4 posScreen     : SV_Position,
    in GSOutputERAA Input,
    in bool i_isFrontFace   : SV_IsFrontFace,
    in float3 barycentrics  : SV_Barycentrics,
    VK_LOCATION_INDEX(0, 0) out float4 o_color : SV_Target0
)
{


    float currDepths        [9]         = { 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0, 0.0, 0.0, 0.0 };
    float prevDepths        [9]         = { 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0, 0.0, 0.0, 0.0 };
    float depthDiffs        [9]         = { 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0, 0.0, 0.0, 0.0 };
    float currExtents       [9]         = { 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0, 0.0, 0.0, 0.0 };
    float extentFramebuffer [9]         = { 0.0f, 0.0f, 0.0f, 0.0f, 0.0f, 0.0, 0.0, 0.0, 0.0 };
    bool  pixelInTriangle   [9]         = { false, false, false, false, false, false, false, false , false };

    // Reverse Z: extentNear = nearest (largest) NDC depth of the AA edges in this pixel.
    // ERAA_FAR_Z (0) = "no edge", matches the extent texture clear value.
    float extentNear                  = ERAA_FAR_Z;
    float kEps                        = 1e-9f;

    
    bool   isConservativelyGenerated    = (barycentrics.x < 0.0 || barycentrics.y < 0.0 || barycentrics.z < 0.0);
    bool   onEdge                       = (abs(barycentrics.x) == 0.0 || abs(barycentrics.y) == 0.0 || abs(barycentrics.z) == 0.0);

    pixelInTriangle[4] =  !isConservativelyGenerated; //fill in center pixel

    bool   depthTestPassed              = true;
    int2   pixelCoord                   = int2(posScreen.xy);
    float  depthCurr                    = posScreen.z;
    float  extentCurr                   = 0.0f;

    float4 LRUDOffsetsFB                = u_eraaReadOffsets[pixelCoord];
    float  depthPrev                    = u_eraaDepthRead[pixelCoord];
    float  extentPrev                   = u_eraaExtentRead[pixelCoord];
    float  rangeDepth_prev              = u_eraaRangeRead[pixelCoord];
    float  rangeDepth_curr              = ERAA_FAR_Z;
    float4 outputColor                  = float4(0.0f, 0.0f, 0.0f, 0.0f); 
    float4 outputColorAdj[4]            = {float4(0.0f,0.0f,0.0f,0.0f), float4(0.0f,0.0f,0.0f,0.0f), float4(0.0f,0.0f,0.0f,0.0f), float4(0.0f,0.0f,0.0f,0.0f)};
    float4 LRDUOffsets                  = outputColor;

    bool   hasEdgeOffsetsFB             = false;

    //Initialize Edge Type
    EdgeType edgeType                   = EdgeType::Edge_None;
    EdgeType prevEdgeType               = EdgeType::Edge_None;
  

    if(depthCurr < depthPrev)
    {
        depthTestPassed = false;
    }


    
// =============================================================================================Calculate Current RANGE===========================================================================================
  {
        Range range;
        float3 Nv   = Input.normalView.xyz;                                                         // normalize not needed
        float  d    = -dot(Nv, Input.posVS.xyz);                                                    // plane offset
        // Planes transform by P^-1 as a column vector. Donut is row-vector (mul(v, M)), so this is
        // mul(matClipToView, plane), not mul(transpose(matClipToView), plane).
        float4 Lc   = mul(g_ForwardView.view.matClipToView, float4(Nv, d));                         // plane in clip space
        float3 Nndc = Lc.xyz;                                                                       // (Nx/P00, Ny/P11, d/zNear) = NDC normal

        range = computeRangeNDC(Nndc, g_ForwardView.view.viewportSize);

        if(range.silhouette)
        {
            rangeDepth_curr = ERAA_FAR_Z;                                                           // infinite range: farthest possible
        }
        else
        {   
            
            float planar        = 0.5f * (abs(ddx_fine(depthCurr)) + abs(ddy_fine(depthCurr)));
            // Reverse Z: the farthest point of the surface in the pixel is the most NEGATIVE NDC offset (dMin)
            float rangeValue    = max(-range.dMin, planar);                                                     // Range (Larry): NDC distance toward far
            rangeDepth_curr     = saturate(depthCurr - kRangeScale * rangeValue - kRangeBias);             // depth + Range toward far (reverse Z)
        }
    }
//=======================================================================================================================================================================================================


// ===============================================================================================Clear previous offsets if current surface is occluder===========================================================

    // Current triangle must cover the pixel: center inside
    bool coversPixel = !isConservativelyGenerated;  

    // Previous edge's nearest point is behind current surface's farthest point -> fully hidden
    if (coversPixel && depthTestPassed && isFarther(extentPrev, rangeDepth_curr) ) 
    {
        LRUDOffsetsFB    = float4(0.0f, 0.0f, 0.0f, 0.0f);
        hasEdgeOffsetsFB = false;
        extentPrev       = ERAA_FAR_Z;
    }
        
//===============================================================================================================================================================================================================



//================================================================================================Explicit Edge Detection Routines==============================================================================================================================
   
    // Detect explicit (silhouette/discontinuity) edges; aaEdgeMask marks which triangle edges are AA edges
    uint   aaEdgeMask   = 0u;
    bool   backFace     = false;
    float4 edgeCoords[3] = { float4(0.0f,0.0f,0.0f,0.0f), float4(0.0f,0.0f,0.0f,0.0f), float4(0.0f,0.0f,0.0f,0.0f) };
    float3 xiyiA        = float3(0.0f, 0.0f, 0.0f);
    float  confidence   = 1.0f;
    uint   edgeTypeMask = 0u;
    detectExplicitEdges(Input, posScreen, isConservativelyGenerated, barycentrics.xyz, LRDUOffsets, backFace, edgeType, edgeCoords, xiyiA, confidence, aaEdgeMask, edgeTypeMask);

//==================================================================================Calculate Current Extent =============================================================================================================
    // Edge extent: nearest NDC depth over all AA edges inside this pixel (reverse Z: nearest = max)
    {
        float vertexNdcZ[3];
        [unroll] for (int v = 0; v < 3; ++v)
        {
            float4 c      = mul(float4(Input.posViewSpace[v], 1.0f), g_ForwardView.view.matViewToClip);
            vertexNdcZ[v] = c.z / c.w;
        }

        [unroll] for (int e = 0; e < 3; ++e)
        {
            if ((aaEdgeMask & (1u << e)) == 0u) continue;

            int   e1 = (e + 1) % 3;
            float eMin, eMax;
            if (evaluateEdgeExtent(posScreen.xy,
                                   Input.posScreenSpace[e], Input.posScreenSpace[e1],
                                   vertexNdcZ[e], vertexNdcZ[e1], eMin, eMax))
            {
                extentNear = nearestZ(extentNear, eMax);
            }
        }
    }
    extentCurr = extentNear;
  

//===============================================================================================================================================================================================================


    inclusionTest(Input.posScreenSpace, posScreen.xy, pixelInTriangle);
    buildDepthDeltas(posScreen.xyz, extentCurr, currDepths, prevDepths, depthDiffs, currExtents, extentFramebuffer);
 
// #if DETECT_IMPLICIT_EDGES
//     float4 outputImplicit = float4(0.0, 0.0, 0.0, 0.0);
//     if(detectImplicitEdges(posScreen.xy,currDepths, prevDepths, depthDiffs, extentFramebuffer, pixelInTriangle, extentCurr, extentPrev, outputImplicit))
//     {
//         edgeType    = EdgeType::Edge_Intersection;
//         outputColor = outputImplicit;
//     }
// #endif


#if DEBUG_OFFSETS
    if(edgeType == EdgeType::Edge_Silhouette)
    {
        outputColor = float4(1.0, 1.0, 1.0, 1.0);
    }
    else if(edgeType == EdgeType::Edge_Discontinuity)
    {
        outputColor = float4(1.0, 1.0, 1.0, 1.0);
    }
    else if(edgeType == EdgeType::Edge_Intersection)
    {             
        outputColor = float4(1.0, 1.0, 1.0, 1.0);
    }
#endif


// ===============================================================================================Save Offsets Depth and Extent===================================================================================

    //Old surface hides the new edge (Occluded) ?

    bool unoccluded = true;

    if(isFarther(extentNear, rangeDepth_prev))
    {
        unoccluded = false;
        LRDUOffsets = float4(0.0f,0.0f,0.0f,0.0f);
    }

#if ERAA_SHOW_DETECTED_EDGES
    // Debug view: replace the offsets of this fragment's edges with a flat color per edge type.
    // The resolve pass shows the offsets texture as-is when ERAA_SHOW_DETECTED_EDGES=1.
    // max() with what is already stored keeps white (silhouette) over yellow (discontinuity)
    // when both types land in the same pixel, and the occluder clear above still erases hidden edges.
    {
        float4 debugColor = float4(0.0f, 0.0f, 0.0f, 0.0f);
        if (unoccluded)
        {
            if (edgeTypeMask & ERAA_EDGE_BIT_SILHOUETTE)
                debugColor = float4(1.0f, 1.0f, 1.0f, 1.0f);    // silhouette  -> white
            else if (edgeTypeMask & ERAA_EDGE_BIT_DISCONTINUITY)
                debugColor = float4(1.0f, 1.0f, 0.0f, 1.0f);    // discontinuity -> yellow
        }
        LRDUOffsets = debugColor;
    }
#endif

    outputColor                                 = max(LRDUOffsets, LRUDOffsetsFB);
  
    // Set depth and extent outputs 
    // If intersection edge found then don't update depth and extent
    if(coversPixel && depthTestPassed)
    {
        u_eraaDepthWrite[pixelCoord]              =  depthCurr;
        u_eraaRangeWrite[pixelCoord]              =  rangeDepth_curr;
    }

    if(unoccluded && (aaEdgeMask != 0u))
    {
        u_eraaExtentWrite[pixelCoord]             =  extentNear;
    }

    u_eraaWriteOffsets[pixelCoord]              =  outputColor;
   // o_color = outputColor;
}
