// SPDX-License-Identifier: LGPL-3.0-or-later
// Submit unchanged Lua-built geometry synchronously at the world-copy hook.
// No plugin events / Lua callbacks are used on the rendering path.
#include "draw.h"


namespace {
IAshitaCore* core;
SDFrame frame;
SDResult result;
bool armed, created;
const D3DMATRIX identity = {1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1};
struct RS { D3DRENDERSTATETYPE key; DWORD value; };
const RS states[] = {
    {D3DRS_LIGHTING,0},{D3DRS_FOGENABLE,0},{D3DRS_CULLMODE,D3DCULL_NONE},
    {D3DRS_FILLMODE,D3DFILL_SOLID},{D3DRS_SHADEMODE,D3DSHADE_GOURAUD},
    {D3DRS_ALPHATESTENABLE,0},{D3DRS_ALPHABLENDENABLE,1},{D3DRS_BLENDOP,D3DBLENDOP_ADD},
    {D3DRS_SRCBLEND,D3DBLEND_SRCALPHA},{D3DRS_DESTBLEND,D3DBLEND_INVSRCALPHA},
    {D3DRS_ZENABLE,D3DZB_TRUE},{D3DRS_ZWRITEENABLE,0},{D3DRS_ZFUNC,D3DCMP_LESSEQUAL},
    {D3DRS_ZBIAS,0},{D3DRS_STENCILENABLE,0},{D3DRS_CLIPPLANEENABLE,0},
    {D3DRS_CLIPPING,1},{D3DRS_VERTEXBLEND,0},{D3DRS_INDEXEDVERTEXBLENDENABLE,0},
    {D3DRS_COLORWRITEENABLE,7}, // Preserve world alpha, exactly as Lua does.
};
struct TS { DWORD stage; D3DTEXTURESTAGESTATETYPE key; DWORD value; };
const TS texture_states[] = {
    {0,D3DTSS_COLOROP,D3DTOP_SELECTARG1},{0,D3DTSS_COLORARG1,D3DTA_DIFFUSE},
    {0,D3DTSS_ALPHAOP,D3DTOP_SELECTARG1},{0,D3DTSS_ALPHAARG1,D3DTA_DIFFUSE},
    {1,D3DTSS_COLOROP,D3DTOP_DISABLE},{1,D3DTSS_ALPHAOP,D3DTOP_DISABLE},
};
constexpr uint32_t nr = sizeof(states)/sizeof(states[0]);
constexpr uint32_t nt = sizeof(texture_states)/sizeof(texture_states[0]);

void release(IDirect3DSurface8*& p) { auto* old=p; p=nullptr; if(old) old->lpVtbl->Release(old); }
void cancel() {
    armed=false;
    frame.batches=nullptr; frame.count=0;
    release(frame.target); release(frame.depth); release(frame.screen); frame.device=nullptr;
    if(result.status==1) result.status=4;
}
bool checked(HRESULT hr, uint32_t operation) {
    if(hr==0) return true;
    if(result.error==0) { result.error=operation; result.hr=hr; }
    return false;
}

// All getters finish before changing active device state. The sole state block
// records ONLY texture slot 0, matching the validated dgVoodoo/Lua path.
void draw() {
    armed=false; // Our own DrawPrimitiveUP callbacks must never recurse.
    auto* d=frame.device; auto* v=d->lpVtbl;
    if(frame.flags&2) { result.status=2; cancel(); return; } // hooks-only diagnostic
    DWORD rs[nr], ts[nt], vs=0, ps=0, texture=0;
    UINT stride=0;
    IDirect3DVertexBuffer8* stream=nullptr;
    IDirect3DSurface8 *target=nullptr, *depth=nullptr;
    D3DMATRIX world, view, projection;
    D3DVIEWPORT8 viewport;
    bool saved=false, texture_block=false, touched=false, restored=true;
    do {
        if(!checked(v->GetTransform(d,D3DTS_WORLD,&world),1) ||
           !checked(v->GetTransform(d,D3DTS_VIEW,&view),1) ||
           !checked(v->GetTransform(d,D3DTS_PROJECTION,&projection),1)) break;
        bool complete=true;
        for(uint32_t i=0;i<nr;++i) if(!checked(v->GetRenderState(d,states[i].key,&rs[i]),2)) { complete=false; break; }
        if(!complete) break;
        for(uint32_t i=0;i<nt;++i) if(!checked(v->GetTextureStageState(d,texture_states[i].stage,texture_states[i].key,&ts[i]),3)) { complete=false; break; }
        if(!complete) break;
        if(!checked(v->GetVertexShader(d,&vs),4) || !checked(v->GetPixelShader(d,&ps),4) ||
           !checked(v->GetStreamSource(d,0,&stream,&stride),4)) break;
        if(!checked(v->BeginStateBlock(d),5)) break;
        const auto record=v->SetTexture(d,0,nullptr);
        const auto end=v->EndStateBlock(d,&texture);
        texture_block=(end==0);
        if(!checked(record,5) || !checked(end,5) || !checked(v->CaptureStateBlock(d,texture),5)) break;
        if(!checked(v->GetRenderTarget(d,&target),6) || !target) { checked(E_FAIL,6); break; }
        const auto depth_hr=v->GetDepthStencilSurface(d,&depth);
        if(depth_hr!=D3DERR_NOTFOUND && !checked(depth_hr,6)) break;
        if(!checked(v->GetViewport(d,&viewport),6)) break;
        saved=true; touched=true;
        if(!checked(v->SetTexture(d,0,nullptr),7) ||
           !checked(v->SetRenderTarget(d,frame.target,frame.depth),7) ||
           !checked(v->SetViewport(d,&frame.viewport),7) ||
           !checked(v->SetTransform(d,D3DTS_WORLD,&identity),7) ||
           !checked(v->SetTransform(d,D3DTS_VIEW,&frame.view),7) ||
           !checked(v->SetTransform(d,D3DTS_PROJECTION,&frame.projection),7) ||
           !checked(v->SetVertexShader(d,D3DFVF_XYZ|D3DFVF_DIFFUSE),8) ||
           !checked(v->SetPixelShader(d,0),8)) break;
        for(uint32_t i=0;i<nr;++i) if(!checked(v->SetRenderState(d,states[i].key,states[i].value),8)) { complete=false; break; }
        if(!complete) break;
        for(uint32_t i=0;i<nt;++i) if(!checked(v->SetTextureStageState(d,texture_states[i].stage,texture_states[i].key,texture_states[i].value),8)) { complete=false; break; }
        if(!complete) break;
        if(!(frame.flags&1)) for(uint32_t i=0;i<frame.count;++i) {
            const auto& b=frame.batches[i];
            if(!checked(v->DrawPrimitiveUP(d,D3DPRIMITIVETYPE(b.type),b.count,b.vertices,b.stride),9)) break;
            ++result.draws;
        }
    } while(false);
    if(saved && touched) {
        // Always attempt every restoration even when an earlier one fails.
        restored=checked(v->SetRenderTarget(d,target,depth),10) && restored;
        restored=checked(v->SetViewport(d,&viewport),10) && restored;
        for(uint32_t i=0;i<nr;++i) restored=checked(v->SetRenderState(d,states[i].key,rs[i]),10) && restored;
        for(uint32_t i=0;i<nt;++i) restored=checked(v->SetTextureStageState(d,texture_states[i].stage,texture_states[i].key,ts[i]),10) && restored;
        restored=checked(v->SetVertexShader(d,vs),10) && restored;
        restored=checked(v->SetPixelShader(d,ps),10) && restored;
        restored=checked(v->SetStreamSource(d,0,stream,stride),10) && restored;
        restored=checked(v->ApplyStateBlock(d,texture),10) && restored;
        restored=checked(v->SetTransform(d,D3DTS_WORLD,&world),10) && restored;
        restored=checked(v->SetTransform(d,D3DTS_VIEW,&view),10) && restored;
        restored=checked(v->SetTransform(d,D3DTS_PROJECTION,&projection),10) && restored;
    }
    if(texture_block) restored=checked(v->DeleteStateBlock(d,texture),10) && restored;
    if(stream) stream->lpVtbl->Release(stream);
    release(target); release(depth);
    if(!restored) result.error=10;
    result.status=result.error==0 && restored ? 2 : 3;
    cancel();
}

void poll(bool end_scene) {
    if(!armed) return;
    if(!end_scene && frame.target==frame.screen) return;
    if(!core || core->GetDirect3DDevice()!=frame.device) { cancel(); return; }
    IDirect3DSurface8* target=nullptr;
    auto* d=frame.device;
    ++result.checks;
    const auto hr=d->lpVtbl->GetRenderTarget(d,&target);
    const bool match=hr==0 && target && target==(end_scene?frame.target:frame.screen);
    release(target);
    if(hr!=0) { checked(hr,11); result.status=3; cancel(); return; }
    if(match) draw();
}

}
extern "C" uint32_t __cdecl sd_layout(uint32_t id) {
    switch(id) { case 0:return 1; case 1:return sizeof(SDBatch); case 2:return sizeof(SDFrame); case 3:return sizeof(SDResult); case 4:return offsetof(SDFrame,batches); default:return 0; }
}
extern "C" uint32_t __cdecl sd_ready() { return core!=nullptr; }
extern "C" void __cdecl sd_cancel(uint32_t id) { if(id==result.token) cancel(); }
extern "C" void __cdecl sd_result(SDResult* out) { if(out) *out=result; }
extern "C" uint32_t __cdecl sd_queue(const SDFrame* input) {
    cancel();
    if(!input || !core || !input->token || !input->device || !input->target || !input->depth || !input->screen ||
       input->count>2048 || (input->count && !input->batches) || (input->flags&~3u) ||
       input->device!=core->GetDirect3DDevice() || !input->viewport.Width || !input->viewport.Height) return 0;
    for(uint32_t i=0;i<input->count;++i) {
        const auto& b=input->batches[i];
        if((b.type!=D3DPT_TRIANGLELIST && b.type!=D3DPT_LINELIST) || !b.vertices || !b.count || b.count>12288 || b.stride!=16) return 0;
    }
    // Only already-captured, owned COM pointers from this addon's camera enter.
    frame=*input;
    frame.target->lpVtbl->AddRef(frame.target);
    frame.depth->lpVtbl->AddRef(frame.depth);
    frame.screen->lpVtbl->AddRef(frame.screen);
    result={input->token,1,0,0,0,0}; armed=true;
    return 1;
}
