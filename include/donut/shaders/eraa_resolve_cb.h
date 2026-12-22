#ifndef ERAA_RESOLVE_CB_H
#define ERAA_RESOLVE_CB_H

#include "blit_cb.h"

struct EraaResolveConstants
{
    BlitConstants blit;             // read by rect_vs.hlsl
    float reversibleExposure;       // 0 = plain blend
};

#endif // ERAA_RESOLVE_CB_H
