#pragma once
#include <stdint.h>
#pragma pack(push, 8)
struct SGVertex { float x,y,z; uint32_t color; };
// state: 0 unrequested, 1 pending, 2 ready, 3 confirmed missing.
struct SGNode { double y,stamp; uint32_t state,pad; };
struct SGGrid { const SGNode* nodes; int32_t x0,z0; uint32_t width,height; double step; };
struct SGField { SGGrid coarse,fine; double px,pz,py,gx,gz,now; };
struct SGShape {
    double x,y,z,yaw,radius,angle,lift,spacing;
    uint32_t circle,fill_color,line_color,flags;
};
struct SGResult {
    const SGVertex *fills,*lines;
    const uint32_t* requests;
    uint32_t nf,nl,nr;
};
#pragma pack(pop)
extern "C" {
__declspec(dllexport) uint32_t __cdecl sg_layout(uint32_t id);
__declspec(dllexport) void* __cdecl sg_create();
__declspec(dllexport) void __cdecl sg_destroy(void* context);
__declspec(dllexport) int __cdecl sg_build(void* context,const SGShape* shape,const SGField* field,SGResult* result);
}
