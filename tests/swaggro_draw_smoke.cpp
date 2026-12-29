// Actual x86 DLL / Microsoft SDK ABI regression fixture. Plugin events are
// deliberately deferred; the displayed frame is copied immediately after the
// native draw callback. This catches v0.5.0's invisible-late-submission failure.
#include "../swaggro/native/draw.h"
extern "C" int _fltused=0;
void operator delete(void*) noexcept {}
void operator delete(void*,size_t) noexcept {}
extern "C" void* __cdecl memcpy(void* d,const void* s,size_t n) {
    auto* a=static_cast<volatile unsigned char*>(d); auto* b=static_cast<const unsigned char*>(s);
    for(size_t i=0;i<n;++i) a[i]=b[i]; return d;
}
extern "C" void* __cdecl memset(void* d,int c,size_t n) {
    auto* out=static_cast<volatile unsigned char*>(d);
    for(size_t i=0;i<n;++i) out[i]=static_cast<unsigned char>(c); return d;
}
static uint32_t passed;
static void print(const char* s) { DWORD n=0,w; while(s[n]) ++n; WriteFile(GetStdHandle(STD_OUTPUT_HANDLE),s,n,&w,nullptr); }
static void check(bool c,const char* name) { if(!c) { print("FAIL: "); print(name); print("\r\n"); ExitProcess(1); } ++passed; }
static bool bytes(const void* a,const void* b,size_t n) {
    auto* x=static_cast<const unsigned char*>(a); auto* y=static_cast<const unsigned char*>(b);
    for(size_t i=0;i<n;++i) if(x[i]!=y[i]) return false; return true;
}
struct Surface { IDirect3DSurface8 iface; int refs; };
static Surface world,screen,depth;
static IDirect3DSurface8Vtbl surface_vtable;
static IDirect3DVertexBuffer8 stream;
static IDirect3DVertexBuffer8Vtbl stream_vtable;
static int stream_refs;
static IDirect3DDevice8 device;
static IDirect3DDevice8Vtbl device_vtable;
static IDirect3DDevice8* active_device;
static IPlugin* plugin;
static IPluginManager* manager;
static uint32_t plugin_events,polls,world_marks,display_marks,draws;
static bool fixture_endtoend;
static uint32_t fixture_vertices,fixture_hash;
static DWORD rs[180],ts[2][8],original_rs[180],original_ts[2][8],vs,ps,texture,stream_stride;
static IDirect3DSurface8 *bound_target,*bound_depth;
static IDirect3DVertexBuffer8* bound_stream;
static D3DMATRIX matrices[3],original_matrices[3];
static D3DVIEWPORT8 viewport,original_viewport;
static bool recording,block,recorded_texture,fail_save,fail_capture,fail_setup,fail_draw,fail_restore,fail_poll;
static SDFrame expected;
static uint32_t matrix_index(D3DTRANSFORMSTATETYPE t) { return t==D3DTS_WORLD?0:(t==D3DTS_VIEW?1:2); }
static ULONG __stdcall add_surface(IDirect3DSurface8* p) { return ++reinterpret_cast<Surface*>(p)->refs; }
static ULONG __stdcall release_surface(IDirect3DSurface8* p) { auto* s=reinterpret_cast<Surface*>(p); check(s->refs>0,"balanced surface Release"); return --s->refs; }
static ULONG __stdcall release_stream(IDirect3DVertexBuffer8*) { check(stream_refs>0,"balanced stream Release"); return --stream_refs; }
static HRESULT __stdcall get_target(IDirect3DDevice8*,IDirect3DSurface8** out) { ++polls; *out=bound_target; if(*out) add_surface(*out); return fail_poll?E_FAIL:S_OK; }
static HRESULT __stdcall get_depth(IDirect3DDevice8*,IDirect3DSurface8** out) { *out=bound_depth; if(*out) add_surface(*out); return *out?S_OK:D3DERR_NOTFOUND; }
static HRESULT __stdcall set_target(IDirect3DDevice8*,IDirect3DSurface8* t,IDirect3DSurface8* d) { bound_target=t; bound_depth=d; return fail_restore && t==&screen.iface?E_FAIL:S_OK; }
static HRESULT __stdcall get_transform(IDirect3DDevice8*,D3DTRANSFORMSTATETYPE t,D3DMATRIX* out) { *out=matrices[matrix_index(t)]; return fail_save?E_FAIL:S_OK; }
static HRESULT __stdcall set_transform(IDirect3DDevice8*,D3DTRANSFORMSTATETYPE t,const D3DMATRIX* in) { matrices[matrix_index(t)]=*in; return S_OK; }
static HRESULT __stdcall get_viewport(IDirect3DDevice8*,D3DVIEWPORT8* out) { *out=viewport; return S_OK; }
static HRESULT __stdcall set_viewport(IDirect3DDevice8*,const D3DVIEWPORT8* in) { viewport=*in; return S_OK; }
static HRESULT __stdcall get_rs(IDirect3DDevice8*,D3DRENDERSTATETYPE k,DWORD* out) { *out=rs[k]; return S_OK; }
static HRESULT __stdcall set_rs(IDirect3DDevice8*,D3DRENDERSTATETYPE k,DWORD x) { rs[k]=x; return fail_setup&&k==D3DRS_ZFUNC&&x==D3DCMP_LESSEQUAL?E_FAIL:S_OK; }
static HRESULT __stdcall get_ts(IDirect3DDevice8*,DWORD stage,D3DTEXTURESTAGESTATETYPE k,DWORD* out) { *out=ts[stage][k]; return S_OK; }
static HRESULT __stdcall set_ts(IDirect3DDevice8*,DWORD stage,D3DTEXTURESTAGESTATETYPE k,DWORD x) { ts[stage][k]=x; return S_OK; }
static HRESULT __stdcall get_vs(IDirect3DDevice8*,DWORD* out) { *out=vs; return S_OK; }
static HRESULT __stdcall get_ps(IDirect3DDevice8*,DWORD* out) { *out=ps; return S_OK; }
static HRESULT __stdcall set_vs(IDirect3DDevice8*,DWORD x) { vs=x; return S_OK; }
static HRESULT __stdcall set_ps(IDirect3DDevice8*,DWORD x) { ps=x; return S_OK; }
static HRESULT __stdcall get_stream(IDirect3DDevice8*,UINT,IDirect3DVertexBuffer8** out,UINT* stride) { *out=bound_stream; *stride=stream_stride; if(*out) ++stream_refs; return S_OK; }
static HRESULT __stdcall set_stream(IDirect3DDevice8*,UINT,IDirect3DVertexBuffer8* in,UINT stride) { bound_stream=in; stream_stride=stride; return S_OK; }
static HRESULT __stdcall begin_block(IDirect3DDevice8*) { check(!recording&&!block,"no nested/leaked state block"); recording=true; recorded_texture=false; return S_OK; }
static HRESULT __stdcall set_texture(IDirect3DDevice8*,DWORD stage,IDirect3DBaseTexture8* p) { check(stage==0 && !p,"only clear texture slot zero"); if(recording) recorded_texture=true; else texture=0; return S_OK; }
static HRESULT __stdcall end_block(IDirect3DDevice8*,DWORD* out) { check(recording&&recorded_texture,"texture-only recorded block"); recording=false; block=true; *out=42; return S_OK; }
static HRESULT __stdcall capture_block(IDirect3DDevice8*,DWORD id) { check(block&&id==42&&texture==55,"capture current stage-zero texture"); return fail_capture?E_FAIL:S_OK; }
static HRESULT __stdcall apply_block(IDirect3DDevice8*,DWORD id) { check(block&&id==42,"restore texture-only block"); texture=55; return S_OK; }
static HRESULT __stdcall delete_block(IDirect3DDevice8*,DWORD id) { check(block&&id==42,"delete exactly one state block"); block=false; return S_OK; }
static HRESULT __stdcall draw_up(IDirect3DDevice8*,D3DPRIMITIVETYPE type,UINT count,const void* data,UINT stride) {
    check(!recording,"draw outside state recording");
    check(bound_target==&world.iface&&bound_depth==&depth.iface,"draw into captured world/depth before copy");
    check(bytes(&viewport,&expected.viewport,sizeof(viewport)),"world viewport restored for geometry");
    check(matrices[0]._11==1&&matrices[0]._44==1&&matrices[0]._41==0,"identity world transform");
    check(bytes(&matrices[1],&expected.view,sizeof(D3DMATRIX))&&bytes(&matrices[2],&expected.projection,sizeof(D3DMATRIX)),"captured camera is owned and exact");
    check(vs==66&&ps==0&&texture==0&&rs[D3DRS_COLORWRITEENABLE]==7&&rs[D3DRS_ZWRITEENABLE]==0&&rs[D3DRS_ZFUNC]==D3DCMP_LESSEQUAL,"same vertex format, RGB preservation and depth rules");
    check(rs[D3DRS_ALPHABLENDENABLE]==1&&rs[D3DRS_SRCBLEND]==D3DBLEND_SRCALPHA&&rs[D3DRS_DESTBLEND]==D3DBLEND_INVSRCALPHA,"same transparency blending");
    if(fixture_endtoend) {
        check(stride==16 && data && count>0,"embedded runtime supplies real geometry");
        const uint32_t n=count*(type==D3DPT_TRIANGLELIST?3:2); fixture_vertices+=n;
        const auto* p=static_cast<const uint8_t*>(data);
        for(uint32_t i=0;i<n*stride;++i) fixture_hash=(fixture_hash^p[i])*16777619u;
    } else
    {
        check(draws<expected.count,"no duplicate/reentrant draws");
        const auto& b=expected.batches[draws];
        check(type==b.type&&count==b.count&&stride==16&&bytes(data,b.vertices,count*(type==D3DPT_TRIANGLELIST?3:2)*stride),"exact ordered fill and outline bytes");
    }
    ++draws;
    plugin->Direct3DDrawPrimitiveUP(type,count,data,stride); // Native renderer reentry.
    bound_stream=nullptr; stream_stride=0; // D3D8 DrawPrimitiveUP side effect.
    if(fail_draw) return E_FAIL;
    ++world_marks; return S_OK;
}
struct TestManager final:IPluginManager {
    bool Load(const char*,const char*) override {return false;} bool Unload(const char*) override{return false;}
    void UnloadAll() override{} bool IsLoaded(const char*) override{return true;}
    void* Get(const char*) override{return nullptr;} void* Get(uint32_t) override{return nullptr;}
    uint32_t Count() override{return 1;} bool GetSilentPlugins() const override{return false;} void SetSilentPlugins(bool) override{}
    void RaiseEvent(const char*,const void*,uint32_t) override { ++plugin_events; /* Intentionally not delivered until AFTER screen copy. */ }
};
#include "swaggro_plugin_host_stub.h"
static void compositor() {
    bound_target=&screen.iface; bound_depth=nullptr;
    viewport={0,0,1920,1080,0,1}; original_viewport=viewport;
    for(uint32_t i=0;i<3;++i) { float* v=&matrices[i]._11; for(uint32_t j=0;j<16;++j) v[j]=float(100*i+j); original_matrices[i]=matrices[i]; }
}
static void restored() {
    check(bound_target==&screen.iface&&bound_depth==nullptr&&bytes(&viewport,&original_viewport,sizeof(viewport)),"compositor target, absent depth and viewport restored");
    check(bytes(matrices,original_matrices,sizeof(matrices)),"all transforms restored");
    check(bytes(rs,original_rs,sizeof(rs))&&bytes(ts,original_ts,sizeof(ts)),"all states and untouched slots preserved");
    check(vs==99&&ps==77&&texture==55&&bound_stream==&stream&&stream_stride==28,"shader, texture and stream state restored");
    check(!recording&&!block&&world.refs==0&&screen.refs==0&&depth.refs==0&&stream_refs==0,"all state tokens and COM refs released");
}
#include "swaggro_plugin_integration.h"
extern "C" void __cdecl mainCRTStartup() {
    char plugin_path[MAX_PATH];
    check(GetFullPathNameA(".\\swaggro.dll",MAX_PATH,plugin_path,nullptr)>0,"resolve isolated test DLL path");
    auto dll=LoadLibraryA(plugin_path);
    check(dll!=nullptr,"actual x86 renderer DLL loads");
    auto create=reinterpret_cast<export_CreatePlugin_f>(GetProcAddress(dll,"expCreatePlugin"));
    auto destroy=reinterpret_cast<export_DestroyPlugin_f>(GetProcAddress(dll,"expDestroyPlugin"));
    auto layout=reinterpret_cast<uint32_t(__cdecl*)(uint32_t)>(GetProcAddress(dll,"sd_layout"));
    auto ready=reinterpret_cast<uint32_t(__cdecl*)()>(GetProcAddress(dll,"sd_ready"));
    auto queue=reinterpret_cast<uint32_t(__cdecl*)(const SDFrame*)>(GetProcAddress(dll,"sd_queue"));
    auto cancel=reinterpret_cast<void(__cdecl*)(uint32_t)>(GetProcAddress(dll,"sd_cancel"));
    auto result=reinterpret_cast<void(__cdecl*)(SDResult*)>(GetProcAddress(dll,"sd_result"));
    check(create&&destroy&&layout&&ready&&queue&&cancel&&result,"undecorated exports");
    check(layout(0)==1&&layout(1)==sizeof(SDBatch)&&layout(2)==sizeof(SDFrame)&&layout(3)==sizeof(SDResult)&&layout(4)==offsetof(SDFrame,batches),"native struct layout matches SDK/compiler");
    check(!ready(),"loading library alone does not activate drawing");
    plugin=create(""); TestManager event_manager; manager=&event_manager; TestCore host;
    check(plugin&&plugin->GetFlags()==13&&plugin->Initialize(&host,nullptr,1)&&ready(),"standalone plugin starts without Addons or Lua DLLs");
    check(equal_text(plugin->GetAuthor(),"Milkmandan") && plugin->GetVersion()==1.0,"v1.0.0 plugin author and version");
    check(!plugin->HandleCommand(0,"/unrelated",false),"unrelated commands untouched");
    check(plugin->HandleCommand(0,"/swaggro status",false),"embedded commands available");
    surface_vtable.AddRef=add_surface; surface_vtable.Release=release_surface;
    world.iface.lpVtbl=screen.iface.lpVtbl=depth.iface.lpVtbl=&surface_vtable;
    stream_vtable.Release=release_stream; stream.lpVtbl=&stream_vtable;
    device.lpVtbl=&device_vtable; active_device=&device;
    device_vtable.GetRenderTarget=get_target; device_vtable.GetDepthStencilSurface=get_depth; device_vtable.SetRenderTarget=set_target;
    device_vtable.GetTransform=get_transform; device_vtable.SetTransform=set_transform;
    device_vtable.GetViewport=get_viewport; device_vtable.SetViewport=set_viewport;
    device_vtable.GetRenderState=get_rs; device_vtable.SetRenderState=set_rs;
    device_vtable.GetTextureStageState=get_ts; device_vtable.SetTextureStageState=set_ts;
    device_vtable.GetVertexShader=get_vs; device_vtable.SetVertexShader=set_vs; device_vtable.GetPixelShader=get_ps; device_vtable.SetPixelShader=set_ps;
    device_vtable.GetStreamSource=get_stream; device_vtable.SetStreamSource=set_stream;
    device_vtable.BeginStateBlock=begin_block; device_vtable.EndStateBlock=end_block; device_vtable.CaptureStateBlock=capture_block;
    device_vtable.ApplyStateBlock=apply_block; device_vtable.DeleteStateBlock=delete_block; device_vtable.SetTexture=set_texture;
    device_vtable.DrawPrimitiveUP=draw_up;
    for(uint32_t i=0;i<180;++i) original_rs[i]=rs[i]=1000+i;
    for(uint32_t i=0;i<2;++i) for(uint32_t j=0;j<8;++j) original_ts[i][j]=ts[i][j]=2000+i*10+j;
    vs=99; ps=77; texture=55; bound_stream=&stream; stream_stride=28;
    const uint32_t vertices[]={1,2,3,0x55ffaa33,4,5,6,0x55ffaa33,7,8,9,0x55ffaa33};
    const SDBatch batches[]={{D3DPT_TRIANGLELIST,1,vertices,16},{D3DPT_LINELIST,1,vertices,16}};
    SDFrame input={}; input.device=&device; input.target=&world.iface; input.depth=&depth.iface; input.screen=&screen.iface;
    input.view._11=1; input.view._44=1; input.projection._34=1;
    input.viewport={0,0,4096,4096,0,1}; input.batches=batches; input.count=2; input.token=1; expected=input;
    check(queue(&input)&&world.refs==1&&screen.refs==1&&depth.refs==1,"queue holds independent camera refs");
    bound_target=&world.iface; bound_depth=&depth.iface;
    for(int i=0;i<256;++i) check(!plugin->Direct3DDrawPrimitiveUP(D3DPT_TRIANGLELIST,9,nullptr,28),"never block game primitives");
    check(draws==0&&world_marks==0&&plugin_events==0,"queue does not draw early or notify Lua");
    input.view._11=987; // Native camera is copied, not a borrowed struct reference.
    compositor();
    check(!plugin->Direct3DDrawPrimitiveUP(D3DPT_TRIANGLESTRIP,2,nullptr,28),"screen copy is not blocked");
    display_marks=world_marks; // Actual screen copy happens NOW, before queued events.
    SDResult r; result(&r);
    check(display_marks==2&&r.status==2&&r.draws==2&&r.checks==257&&plugin_events==0,"visible geometry exists before screen copy despite deferred events");
    restored();
    auto previous_polls=polls;
    for(int i=0;i<100;++i) plugin->Direct3DDrawPrimitiveUP(D3DPT_TRIANGLELIST,9,nullptr,28);
    check(polls==previous_polls&&draws==2,"no idle polling or duplicate draws after completion");
    input.view=expected.view;
    for(int failure=0;failure<6;++failure) {
        ++input.token; expected=input; draws=0; compositor();
        fail_save=failure==0; fail_capture=failure==1; fail_setup=failure==2; fail_draw=failure==3; fail_restore=failure==4; fail_poll=failure==5;
        check(queue(&input),"failure fixture queued");
        plugin->Direct3DDrawPrimitiveUP(D3DPT_TRIANGLESTRIP,2,nullptr,28); result(&r);
        check(r.status==3&&r.error!=0,"native failure retained for Lua status");
        fail_save=fail_capture=fail_setup=fail_draw=fail_restore=fail_poll=false;
        restored();
    }
    ++input.token; input.flags=1; expected=input; draws=0; compositor(); queue(&input);
    plugin->Direct3DDrawPrimitiveUP(D3DPT_TRIANGLESTRIP,2,nullptr,28); result(&r);
    check(r.status==2&&draws==0,"nodraw diagnostic preserves state without submissions"); restored();
    ++input.token; input.flags=2; expected=input; queue(&input);
    plugin->Direct3DDrawPrimitiveUP(D3DPT_TRIANGLESTRIP,2,nullptr,28); result(&r);
    check(r.status==2&&draws==0,"hooks-only diagnostic skips renderer"); restored();
    ++input.token; input.flags=0; expected=input; queue(&input); bound_target=&world.iface; bound_depth=&depth.iface;
    // Capture current world state as the fallback's expected restore target.
    draws=0; plugin->Direct3DEndScene(false); result(&r);
    check(r.status==2&&draws==2&&bound_target==&world.iface&&bound_depth==&depth.iface,"EndScene world-target fallback draws exactly once");
    compositor(); restored();
    ++input.token; expected=input; queue(&input); cancel(input.token-1);
    check(world.refs==1,"stale cancellation leaves new frame alive"); cancel(input.token); restored();
    ++input.token; queue(&input); plugin->Direct3DPresent(nullptr,nullptr,nullptr,nullptr); result(&r);
    check(r.status==4,"missing copy dropped at Present"); restored();
    ++input.token; queue(&input); active_device=nullptr; plugin->Direct3DDrawPrimitiveUP(D3DPT_TRIANGLELIST,1,nullptr,16); active_device=&device;
    result(&r); check(r.status==4,"device replacement drops stale queue"); restored();
    ++input.token; queue(&input); plugin->Direct3DInitialize(&device); restored();
    ++input.token; queue(&input); plugin->Release(); check(!ready()&&!queue(&input),"unloaded plugin cannot retain new Lua arrays"); restored();
    destroy(plugin); plugin=create(""); check(plugin&&plugin->Initialize(&host,nullptr,2),"plugin reload reinitializes safely");
    ++input.token; queue(&input); destroy(plugin); restored();
    standalone_integration(create,destroy,host,dll);
    FreeLibrary(dll);
    print("Swaggro x86 native renderer: pre-copy visibility, exact batches, graphics restoration and lifetime checks passed.\r\n");
    ExitProcess(0);
}
