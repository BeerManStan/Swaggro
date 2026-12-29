// Test-only host with no Addons plugin or Lua engine in the process.
#include "plugin_sdk_stubs.h"
struct FixtureChat: IChatManagerStub {
    void AddChatMessage(int32_t,bool,const char* text) override { print(text); print("\r\n"); }
};
static FixtureChat fixture_chat;
static bool fixture_live;
static float fixture_move, fixture_yaw;
static uint32_t fixture_target=2;
static uint16_t fixture_zone=51;
static uint32_t fixture_phoenix_id=16986137;
static const char* fixture_phoenix_name="Fomor Bard";
static uint32_t fixture_helper_id=16986497;
static const char* fixture_helper_name="Mamool Jas Wyvern";
static float fixture_helper_offset,fixture_helper_yaw;
static uint32_t fixture_helper_claim;
static bool fixture_link_header,fixture_link_sight,fixture_link_sound,fixture_link_empty;
static uint8_t fixture_hp=100;
static int16_t fixture_buffs[32];
struct FixtureEntity:IEntityStub {
    uint32_t GetServerId(uint32_t index) const override { return index==1?204:(index==2?(fixture_phoenix_id?fixture_phoenix_id:0x1000001):(index==3?(fixture_helper_id?fixture_helper_id:0x1000002):0)); }
    const char* GetName(uint32_t index) const override { return index==1?"Fixture":(index==2?(fixture_phoenix_name?fixture_phoenix_name:"Test Bats"):(index==3?(fixture_helper_name?fixture_helper_name:"Test Orc"):"")); }
    uint32_t GetSpawnFlags(uint32_t index) const override { return index==2||index==3?0x10:0; }
    uint32_t GetRenderFlags0(uint32_t) const override { return 1; }
    uint8_t GetHPPercent(uint32_t index) const override { return index==1?fixture_hp:100; }
    float GetLocalPositionX(uint32_t index) const override { return index==1?0.f:fixture_move+(index==3?fixture_helper_offset:0.f); }
    float GetLocalPositionY(uint32_t index) const override { return index==1?0.f:25.f; }
    float GetLocalPositionYaw(uint32_t index) const override { return index==3 && fixture_helper_id?fixture_helper_yaw:fixture_yaw; }
    uint32_t GetClaimStatus(uint32_t index) const override { return index==3?fixture_helper_claim:0; }
};
struct FixtureParty:IPartyStub {
    uint32_t GetMemberTargetIndex(uint32_t) const override { return 1; }
    uint16_t GetMemberZone(uint32_t) const override { return fixture_zone; }
    uint32_t GetMemberServerId(uint32_t) const override { return 204; }
};
struct FixturePlayer:IPlayerStub {
    uint32_t GetIsZoning() const override { return fixture_live?0:1; }
    int16_t* GetBuffs() const override { return fixture_buffs; }
};
struct FixtureTarget:ITargetStub { uint32_t GetTargetIndex(uint32_t) const override { return fixture_target; } };
static FixtureEntity fixture_entity; static FixtureParty fixture_party;
static FixturePlayer fixture_player; static FixtureTarget fixture_target_manager;
struct FixtureMemory:IMemoryManagerStub {
    IEntity* GetEntity() const override { return &fixture_entity; }
    IParty* GetParty() const override { return &fixture_party; }
    IPlayer* GetPlayer() const override { return &fixture_player; }
    ITarget* GetTarget() const override { return &fixture_target_manager; }
};
static FixtureMemory fixture_memory;
static int gui_colors,gui_vars,gui_windows,gui_text,gui_controls;
static bool gui_legend_mouse;
static ImGuiCond gui_legend_position;
static const char* gui_click;
static const char* gui_edit;
static bool equal_text(const char* a,const char* b) { if(!a||!b)return false; while(*a && *a==*b) { ++a; ++b; } return *a==*b; }
struct FixtureGui:IGuiManagerStub {
    ImGuiContext* GetCurrentContext() override { return reinterpret_cast<ImGuiContext*>(1); }
    void PushStyleColor(ImGuiCol,const ImVec4&) override { ++gui_colors; }
    void PopStyleColor(int count) override { gui_colors-=count; }
    void PushStyleVar(ImGuiStyleVar,float) override { ++gui_vars; }
    void PushStyleVar(ImGuiStyleVar,const ImVec2&) override { ++gui_vars; }
    void PopStyleVar(int count) override { gui_vars-=count; }
    void SetNextWindowPos(const ImVec2&,ImGuiCond cond,const ImVec2&) override { gui_legend_position=cond; }
    bool Begin(const char* label,bool*,ImGuiWindowFlags flags) override {
        if(equal_text(label,"Swaggro detection###swaggro_legend"))
            gui_legend_mouse=!(flags&(ImGuiWindowFlags_NoMouseInputs|ImGuiWindowFlags_NoMove));
        ++gui_windows; return true;
    }
    void End() override { --gui_windows; }
    ImVec2 GetContentRegionAvail() override { return ImVec2(528,578); }
    void TextUnformatted(const char* text,const char*) override {
        ++gui_text;
        if(equal_text(text,"Possible links (1)  |  From target")) fixture_link_header=true;
        if(equal_text(text,"  Orcish Stonechucker  |  7.0 y W  |  Sight")) fixture_link_sight=true;
        if(equal_text(text,"  Worker Crawler  |  9.0 y E  |  Sound")) fixture_link_sound=true;
        if(equal_text(text,"No direct links seen nearby")) fixture_link_empty=true;
    }
    bool Checkbox(const char* label,bool* value) override {
        ++gui_controls;
        if(equal_text(label,gui_edit)) { *value=!*value; gui_edit=nullptr; return true; }
        return false;
    }
    bool Button(const char* label,const ImVec2&) override { return equal_text(label,gui_click); }
};
static FixtureGui fixture_gui;
struct TestCore: IAshitaCoreStub {
    const char* GetInstallPath() const override { return ".\\fixture"; }
    IDirect3DDevice8* GetDirect3DDevice() const override { return active_device; }
    IPluginManager* GetPluginManager() const override { return manager; }
    IChatManager* GetChatManager() const override { return &fixture_chat; }
    IMemoryManager* GetMemoryManager() const override { return &fixture_memory; }
    IGuiManager* GetGuiManager() const override { return &fixture_gui; }
};
