// SPDX-License-Identifier: GPL-3.0-or-later
// One Ashita plugin owns the private script state, mesh engine and renderer.
#include "../native/draw.cpp"
#include "runtime.h"
#include <string.h>

namespace {
bool dispatch_draw;
bool running;
}
extern "C" int _fltused=0;
void operator delete(void*) noexcept {}
void operator delete(void*,size_t) noexcept {}
extern "C" void sp_cancel() { cancel(); dispatch_draw=false; }
extern "C" void sp_subscription(int active) { dispatch_draw=active!=0; }
extern "C" void sp_message(const char* text) {
    if(core && core->GetChatManager()) core->GetChatManager()->AddChatMessage(207,false,text);
}
extern "C" void* sp_device() { return core?core->GetDirect3DDevice():nullptr; }
extern "C" double sp_entity(uint32_t index,uint32_t field) {
    if(!core || index>=0x900) return 0;
    auto* m=core->GetMemoryManager(); auto* e=m?m->GetEntity():nullptr;
    if(!e) return 0;
    switch(field) {
        case 1:return e->GetServerId(index); case 2:return e->GetSpawnFlags(index);
        case 3:return e->GetRenderFlags0(index); case 4:return e->GetHPPercent(index);
        case 5:return e->GetStatus(index); case 6:return e->GetLocalPositionX(index);
        case 7:return e->GetLocalPositionY(index); case 8:return e->GetLocalPositionZ(index);
        case 9:return e->GetLocalPositionYaw(index);
        case 10:return e->GetClaimStatus(index); case 11:return e->GetPetTargetIndex(index);
        default:return 0;
    }
}
// Share one bounded discovery pass across all-area display and link checks.
// Keep the 2,303 slot reads on this side of the script boundary.
extern "C" uint32_t sp_monsters(uint16_t* indices,uint32_t capacity) {
    auto* m=core?core->GetMemoryManager():nullptr; auto* e=m?m->GetEntity():nullptr;
    if(!e || !indices) return 0;
    uint32_t n=0;
    for(uint32_t i=1;i<0x900 && n<capacity;++i) {
        if(e->GetServerId(i) && (e->GetSpawnFlags(i)&0x10)) indices[n++]=uint16_t(i);
    }
    return n;
}
extern "C" const char* sp_name(uint32_t index) {
    auto* m=core?core->GetMemoryManager():nullptr; auto* e=m?m->GetEntity():nullptr;
    const char* n=e && index<0x900?e->GetName(index):nullptr; return n?n:"";
}
extern "C" uint32_t sp_player(uint32_t field) {
    auto* m=core?core->GetMemoryManager():nullptr; if(!m) return field==1?1:0;
    auto* p=m->GetParty(); auto* player=m->GetPlayer(); auto* t=m->GetTarget();
    switch(field) {
        case 1:return player?player->GetIsZoning():1;
        case 2:return p?p->GetMemberTargetIndex(0):0;
        case 3:return p?p->GetMemberZone(0):0;
        case 4:return t?t->GetTargetIndex(0):0;
        case 5:return p?p->GetMemberServerId(0):0;
        default:return 0;
    }
}
// One bounded read per displayed frame, only when context dimming is enabled.
// 1=HP known, 2=buffs known, 4=Invisible, 8=Sneak; HP percent in bits 8..15.
extern "C" uint32_t sp_context() {
    auto* m=core?core->GetMemoryManager():nullptr; if(!m) return 0;
    auto* p=m->GetPlayer(); auto* party=m->GetParty(); auto* e=m->GetEntity();
    if(!p || p->GetIsZoning() || !party || !e) return 0;
    uint32_t index=party->GetMemberTargetIndex(0);
    if(!index || index>=0x900 || !e->GetServerId(index)) return 0;
    uint32_t hp=e->GetHPPercent(index), result=hp<=100?(1|(hp<<8)):0;
    const auto* buffs=p->GetBuffs();
    if(buffs) {
        result|=2;
        for(int i=0;i<32;++i) {
            if(buffs[i]==69) result|=4; // Invisible status icon.
            if(buffs[i]==71) result|=8; // Sneak status icon.
        }
    }
    return result;
}
extern "C" int sp_hold(uint32_t key,uint32_t modifiers) {
    if(!core || !key || key>255 || modifiers>7) return 0;
    auto* properties=core->GetProperties(); auto* chat=core->GetChatManager();
    if(!properties || !properties->GetFinalFantasyHwnd() ||
        GetForegroundWindow()!=properties->GetFinalFantasyHwnd() || (chat && chat->IsInputOpen())) return 0;
    auto* gui=core->GetGuiManager();
    if(gui && gui->GetCurrentContext() && gui->GetIO().WantCaptureKeyboard) return 0;
    if((modifiers&1) && !(GetAsyncKeyState(VK_CONTROL)&0x8000)) return 0;
    if((modifiers&2) && !(GetAsyncKeyState(VK_MENU)&0x8000)) return 0;
    if((modifiers&4) && !(GetAsyncKeyState(VK_SHIFT)&0x8000)) return 0;
    return (GetAsyncKeyState(int(key))&0x8000)!=0;
}
extern "C" int sp_ui_constant(const char* name) {
    #include "ui_constants.inc"
    return -1;
}
extern "C" int sp_ui_available() { auto* g=core?core->GetGuiManager():nullptr; return g && g->GetCurrentContext(); }
// v is owned temporary FFI storage; the host never retains it. Numeric operation
// IDs and ImGui enums are resolved by this same SDK build, not guessed offsets.
extern "C" double sp_ui(int operation,const char* label,float* v,int arg,const char* format) {
    auto* g=core?core->GetGuiManager():nullptr; if(!g) return 0;
    switch(operation) {
        case 1:g->PushStyleColor(arg,ImVec4(v[0],v[1],v[2],v[3])); break;
        case 2:g->PopStyleColor(arg); break;
        case 3:g->PushStyleVar(arg,v[0]); break;
        case 4:g->PushStyleVar(arg,ImVec2(v[0],v[1])); break;
        case 5:g->PopStyleVar(arg); break;
        case 6:g->SetNextWindowSize(ImVec2(v[0],v[1]),arg); break;
        case 7:g->SetNextWindowSizeConstraints(ImVec2(v[0],v[1]),ImVec2(v[2],v[3])); break;
        case 8:{ bool open=v[0]!=0; bool shown=g->Begin(label,&open,arg); v[0]=open?1.f:0.f; return shown; }
        case 9:g->End(); break;
        case 10:return g->GetContentRegionAvail().x;
        case 11:g->PushTextWrapPos(v[0]); break;
        case 12:g->TextUnformatted(label); break;
        case 13:g->PopTextWrapPos(); break;
        case 14:return g->Button(label,ImVec2(v[0],v[1]));
        case 15:g->Spacing(); break;
        case 16:g->SameLine(); break;
        case 17:g->Separator(); break;
        case 18:{ bool value=v[0]!=0; bool changed=g->Checkbox(label,&value); v[0]=value?1.f:0.f; return changed; }
        case 19:g->SetNextItemWidth(v[0]); break;
        case 20:{ int value=int(v[0]); bool changed=g->SliderInt(label,&value,int(v[1]),int(v[2])); v[0]=float(value); return changed; }
        case 21:return g->SliderFloat(label,v,v[1],v[2],format);
        case 22:g->PushID(label); break;
        case 23:g->PopID(); break;
        case 24:return g->ColorEdit3(label,v,arg);
        case 25:return g->BeginCombo(label,format,arg);
        case 26:g->EndCombo(); break;
        case 27:return g->Selectable(label,v[0]!=0);
        case 28:g->SetNextWindowPos(ImVec2(v[0],v[1]),arg); break;
    }
    return 0;
}
namespace {
class Swaggro final:public IPlugin {
public:
    const char* GetName() const override { return "swaggro"; }
    const char* GetAuthor() const override { return "Milkmandan"; }
    const char* GetDescription() const override { return "Terrain-following aggro areas and detection labels"; }
    double GetVersion() const override { return 1.0; }
    uint32_t GetFlags() const override { return 1|4|8; }
    bool Initialize(IAshitaCore* host,ILogManager*,uint32_t) override {
        if(running || !host) return false;
        cancel(); core=host; dispatch_draw=false;
        HMODULE module=nullptr; char path[MAX_PATH];
        if(!GetModuleHandleExA(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS|GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
            reinterpret_cast<LPCSTR>(&sp_device),&module)) { core=nullptr; return false; }
        const DWORD length=GetModuleFileNameA(module,path,MAX_PATH);
        if(!length || length>=MAX_PATH || !host->GetInstallPath()) { core=nullptr; return false; }
        running=sp_runtime_start(path,host->GetInstallPath())!=0;
        if(!running) { cancel(); core=nullptr; }
        return running;
    }
    void Release() override { if(running) sp_runtime_stop(); cancel(); running=false; dispatch_draw=false; core=nullptr; }
    bool HandleCommand(int32_t,const char* command,bool) override {
        // No Lua transition for unrelated commands. Swaggro commands are local.
        if(!command || _strnicmp(command,"/swaggro",8) || (command[8] && command[8]!=' ' && command[8]!='\t')) return false;
        sp_runtime_event("command",command,0); return true;
    }
    bool HandleIncomingPacket(uint16_t id,uint32_t,const uint8_t*,uint8_t*,uint32_t,const uint8_t*,bool,bool) override {
        if(id==0xA || id==0xB) sp_runtime_event("packet_in",nullptr,id);
        return false;
    }
    bool Direct3DInitialize(IDirect3DDevice8*) override { if(running) sp_runtime_event("packet_in",nullptr,0xB); cancel(); return true; }
    void Direct3DBeginScene(bool) override { if(running) sp_runtime_event("d3d_beginscene",nullptr,0); }
    void Direct3DEndScene(bool) override { poll(true); if(running) sp_runtime_event("d3d_endscene",nullptr,0); }
    void Direct3DPresent(const RECT*,const RECT*,HWND,const RGNDATA*) override { if(running) sp_runtime_event("d3d_present",nullptr,0); cancel(); }
    bool Direct3DDrawPrimitiveUP(D3DPRIMITIVETYPE,UINT,const void*,UINT) override {
        poll(false); // Native fast path never calls into the script runtime.
        // A legacy diagnostic may issue DrawPrimitiveUP through FFI. Its own
        // primitives never need a second script callback (camera is disarmed).
        // Do not reenter MoonJIT while an FFI trace is on its C stack.
        if(running && dispatch_draw && !sp_runtime_busy()) sp_runtime_event("d3d_dpup",nullptr,0);
        return false;
    }
};
alignas(Swaggro) unsigned char plugin_storage[sizeof(Swaggro)];
}
extern "C" IPlugin* __stdcall expCreatePlugin(const char*) { if(created) return nullptr; created=true; return new(plugin_storage) Swaggro; }
extern "C" void __stdcall expDestroyPlugin(void* p) { if(created && p==plugin_storage) { auto* plugin=static_cast<Swaggro*>(p); plugin->Release(); plugin->~Swaggro(); created=false; } }
extern "C" double __stdcall expGetInterfaceVersion() { return ASHITA_INTERFACE_VERSION; }
