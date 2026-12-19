#ifndef ERAA_SHARED_DATA_HLSLI
#define ERAA_SHARED_DATA_HLSLI

//Shared data between Pixel Shader and its include files

enum class EdgeType : uint
{
    Edge_None = 0,
    Edge_Silhouette,
    Edge_Discontinuity,
    Edge_Intersection,
    count
};

RWTexture2D<float4> u_eraaReadOffsets                       : register(u1);
RWTexture2D<float>  u_eraaDepthRead                         : register(u2);
RWTexture2D<float>  u_eraaDepthWrite                        : register(u3);
RWTexture2D<float>  u_eraaExtentRead                        : register(u4);

RasterizerOrderedTexture2D<float>  u_eraaExtentWrite        : register(u5); 
RasterizerOrderedTexture2D<float4> u_eraaWriteOffsets       : register(u6); 

RWTexture2D<float> u_eraaRangeRead  : register(u7);
RWTexture2D<float> u_eraaRangeWrite : register(u8);

static const float ERAA_NEAR_Z = 1.0f;   // reverse Z
static const float ERAA_FAR_Z  = 0.0f;
bool  isFarther(float a, float b) { return a < b; }
float nearestZ (float a, float b) { return max(a, b); }

static const float kRangeScale = 1.5f;   // ERAA-DEMO UI defaults
static const float kRangeBias  = 1e-5f;

struct Range { float dMin, dMax; bool silhouette; };

static const float colorScale = 2.5f;
static const float kEps = 1e-22f;

static const int2 pixelIdOffsets[9] = {
   int2(-1, -1), int2(0, -1), int2(1, -1),
   int2(-1, 0) , int2(0,  0), int2(1, 0),
   int2(-1, 1) , int2(0, 1) , int2(1, 1)
};

static const int adjPixelOffsetId[4] = {0,1,3,4}; //Down, Left, Up, Right

float CalculateEprime(float d_fb, float ext_d_fb)
{
    float delta_fb  = abs(d_fb - ext_d_fb);
    float e_prime   = ext_d_fb - delta_fb;
    return e_prime;
}

#endif // ERAA_SHARED_DATA_HLSLI
