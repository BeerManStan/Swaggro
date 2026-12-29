static HRESULT __stdcall fixture_backbuffer(IDirect3DDevice8*,UINT,D3DBACKBUFFER_TYPE,IDirect3DSurface8** out) { *out=&screen.iface; add_surface(*out); return S_OK; }
static void fixture_frame() {
    bound_target=&world.iface; bound_depth=&depth.iface;
    viewport={0,0,4096,4096,0,1}; expected.viewport=viewport;
    matrices[0]=matrices[1]=D3DMATRIX{};
    matrices[1]._11=matrices[1]._22=matrices[1]._33=matrices[1]._44=1;
    matrices[2]=D3DMATRIX{}; matrices[2]._11=matrices[2]._22=.05f; matrices[2]._33=matrices[2]._34=1;
    expected.view=matrices[1]; expected.projection=matrices[2];
    fixture_vertices=0; fixture_hash=2166136261u; draws=0;
    fixture_link_header=fixture_link_sight=fixture_link_sound=fixture_link_empty=false;
    plugin->Direct3DBeginScene(false); plugin->Direct3DBeginScene(false);
    compositor();
    plugin->Direct3DDrawPrimitiveUP(D3DPT_TRIANGLESTRIP,2,nullptr,28);
    // Present retires Lua's camera references after reading native counters.
    plugin->Direct3DPresent(nullptr,nullptr,nullptr,nullptr);
    restored();
}
static void standalone_integration(export_CreatePlugin_f create,export_DestroyPlugin_f destroy,TestCore& host,HMODULE dll) {
    fixture_live=true; fixture_endtoend=true;
    device_vtable.GetBackBuffer=fixture_backbuffer;
    plugin=create(""); check(plugin && plugin->Initialize(&host,nullptr,3),"standalone starts on a logged-in character");
    auto context=reinterpret_cast<uint32_t(__cdecl*)()>(GetProcAddress(dll,"sp_context"));
    auto held=reinterpret_cast<int(__cdecl*)(uint32_t,uint32_t)>(GetProcAddress(dll,"sp_hold"));
    check(context && held,"read-only context and key interfaces exported");
    fixture_hp=74; fixture_buffs[0]=69; fixture_buffs[31]=71;
    check(context()==((74u<<8)|15),"native context reads HP and bounded Invisible/Sneak icons");
    fixture_live=false; check(context()==0,"zoning returns unknown context"); fixture_live=true;
    check(held(0,0)==0 && held(256,0)==0 && held(119,0)==0,"disabled, invalid and unfocused hotkeys do not activate");
    fixture_hp=100; fixture_buffs[0]=fixture_buffs[31]=0;
    fixture_frame();
    check(draws==2 && fixture_vertices>600,"entity discovery, embedded data, ranges and geometry reach the real renderer");
    const uint32_t stationary=fixture_hash;
    fixture_frame(); check(fixture_hash==stationary,"stationary geometry remains byte-for-byte stable");
    fixture_move=2; fixture_yaw=.5f; fixture_frame(); check(draws==2 && fixture_hash!=stationary,"moving and turning monsters update geometry");
    plugin->HandleCommand(0,"/swaggro target",false); fixture_frame();
    check(draws==2 && fixture_vertices==960,"target mode renders sound, blood and JA/WS circles");
    fixture_target=0; fixture_frame(); check(draws==0 && fixture_vertices==0,"empty target has no geometry or device polling");
    fixture_target=3; fixture_frame(); check(draws==2 && fixture_vertices>0 && fixture_vertices<200,"sight cone renders for target");
    plugin->HandleCommand(0,"/swaggro off",false); fixture_frame(); check(draws==0,"off stops all rendering");
    plugin->HandleCommand(0,"/swaggro all",false);
    plugin->HandleCommand(0,"/swaggro config",false);
    for(const char* tab: {"Display","Appearance","Ranges","Controls","Advanced"}) {
        gui_click=tab; fixture_frame();
        check(gui_colors==0 && gui_vars==0 && gui_windows==0,"each settings tab restores native ImGui stacks");
    }
    gui_click="Display"; gui_edit="Nearby outlines / filled target"; fixture_frame(); fixture_frame();
    const uint32_t outlined=fixture_vertices;
    gui_edit="Nearby outlines / filled target"; fixture_frame(); fixture_frame();
    check(draws==2 && fixture_vertices>outlined,"nearby outlines omit fills without changing target geometry");
    gui_click="Controls"; gui_edit="Dim when known conditions are inactive"; fixture_frame(); fixture_frame();
    const uint32_t dimmed=fixture_hash;
    fixture_hp=74; fixture_frame();
    check(draws==2 && fixture_hash!=dimmed,"blood opacity updates immediately across HP threshold");
    fixture_hp=100; gui_edit="Dim when known conditions are inactive"; fixture_frame();
    gui_click=nullptr; check(gui_text>20 && gui_controls>0,"complete settings UI uses the native GUI manager");
    plugin->HandleCommand(0,"/swaggro config",false);
    plugin->HandleCommand(0,"/swaggro profile bridge",false);
    plugin->HandleCommand(0,"/swaggro profile stop",false);
    fixture_frame(); check(draws==2,"stopping profiler restores normal rendering");
    uint8_t data[]={7,8,9},modified[]={10,11,12};
    check(!plugin->HandleIncomingPacket(0xA,3,data,modified,3,data,false,false),"zone notification never blocks a packet");
    check(data[0]==7 && modified[0]==10 && modified[2]==12,"packet data is never edited");
    fixture_frame(); check(draws==2,"zoning invalidation recovers the geometry");
    plugin->HandleCommand(0,"/swaggro target",false); fixture_target=2;
    fixture_helper_id=0; fixture_helper_name=nullptr;
    fixture_zone=51; fixture_phoenix_id=16986137; fixture_phoenix_name="Fomor Bard";
    fixture_frame(); check(draws==2 && fixture_vertices==960,"embedded Phoenix data draws Fomor sound/blood/JA");
    fixture_zone=79; fixture_phoenix_id=17101153; fixture_phoenix_name="Soulflayer";
    fixture_frame(); check(draws==2 && fixture_vertices==960,"true-hearing Soulflayer draws three circles and no false sight cone");
    fixture_phoenix_name="Wrong identity";
    fixture_frame(); check(draws==0,"Phoenix server ID never overrides a mismatched name");
    fixture_zone=142; fixture_phoenix_id=17358849; fixture_phoenix_name="Orcish Grunt";
    fixture_helper_id=17358851; fixture_helper_name="Orcish Stonechucker"; fixture_helper_offset=-7;
    fixture_frame();
    check(fixture_link_header && fixture_link_sight && draws==2,"target mode discovers a facing Orc and displays its bearing");
    const uint32_t target_hash=fixture_hash;
    check(gui_legend_mouse && gui_legend_position==ImGuiCond_FirstUseEver,"legend draggable by default and honors the saved position");
    plugin->HandleCommand(0,"/swaggro config",false);
    gui_click="Display"; gui_edit="Lock target panel"; fixture_frame();
    check(gui_legend_mouse,"editing allows repositioning even when locked");
    gui_edit="Draw link lines"; fixture_frame(); gui_click=nullptr;
    plugin->HandleCommand(0,"/swaggro config",false); fixture_frame();
    check(!gui_legend_mouse,"locked legend passes mouse input through during play");
    check(draws==2 && fixture_vertices>700 && fixture_hash!=target_hash,"sight link shares the existing fill pass");
    fixture_helper_yaw=3.14159265f; Sleep(110); fixture_frame();
    check(!fixture_link_header && fixture_link_empty && fixture_hash==target_hash,"turning helper clears its arc and restores exact cone geometry");
    plugin->HandleCommand(0,"/swaggro config",false);
    gui_edit="Lock target panel"; fixture_frame();
    gui_edit="Draw link lines"; fixture_frame();
    plugin->HandleCommand(0,"/swaggro config",false);
    fixture_zone=124; fixture_phoenix_id=17285205; fixture_phoenix_name="Worker Crawler";
    fixture_helper_id=17285206; fixture_helper_name="Worker Crawler"; fixture_helper_offset=9; fixture_helper_yaw=0;
    fixture_frame();
    check(fixture_link_sound && fixture_link_header && draws==0,"passive target shows sound warning without any aggro geometry");
    plugin->HandleCommand(0,"/swaggro config",false);
    gui_edit="Show target detection labels"; fixture_frame();
    gui_edit="Draw link lines"; fixture_frame();
    plugin->HandleCommand(0,"/swaggro config",false); fixture_frame();
    check(!fixture_link_header && draws==1 && fixture_vertices>700,"passive sound link renders alone with text disabled");
    Sleep(510); fixture_frame(); const uint32_t arc_hash=fixture_hash;
    fixture_frame(); check(fixture_hash==arc_hash,"refresh does not restart the glint");
    fixture_helper_offset=8; fixture_frame(); check(draws==1 && fixture_hash!=arc_hash,"moving helper changes the line immediately");
    fixture_target=0; fixture_frame(); check(draws==0,"clearing the selection removes all lines");
    fixture_target=2; fixture_helper_offset=9;
    plugin->HandleCommand(0,"/swaggro config",false);
    gui_edit="Show target detection labels"; fixture_frame();
    plugin->HandleCommand(0,"/swaggro config",false); fixture_frame();
    check(fixture_link_sound && draws==1,"panel and arc share one passive link");
    fixture_helper_claim=42; Sleep(110); fixture_frame();
    check(!fixture_link_header && fixture_link_empty && draws==0,"claimed helper no longer appears");
    fixture_helper_claim=0; fixture_target=0; fixture_frame();
    check(!fixture_link_header && !fixture_link_empty,"clearing target removes link panel");
    fixture_helper_id=0; fixture_helper_name=nullptr; fixture_helper_offset=0;
    fixture_zone=9999; fixture_phoenix_id=0; fixture_phoenix_name=nullptr; fixture_target=3;
    plugin->HandleCommand(0,"/swaggro all",false); fixture_frame();
    check(draws==0 && fixture_vertices==0,"unknown zone clears every area");
    fixture_zone=51; fixture_phoenix_id=16986137; fixture_phoenix_name="Fomor Bard"; fixture_target=2;
    fixture_frame(); check(draws==2 && fixture_vertices==960,"return to a known zone restores embedded areas");
#ifdef SWAGGRO_PROFILE_TEST
    for(const char* command: {"/swaggro profile render","/swaggro profile bridge"}) {
        plugin->HandleCommand(0,command,false);
        const DWORD start=GetTickCount(); uint32_t drawn_frames=0,blank_frames=0;
        while(GetTickCount()-start<86000) {
            fixture_frame(); if(draws) ++drawn_frames; else ++blank_frames;
            Sleep(16);
        }
        check(drawn_frames>100 && blank_frames>100,"actual profiler executes rendered and baseline phases");
        fixture_frame(); check(draws==2,"actual profiler completes with normal rendering restored");
    }
#endif
    plugin->Release(); destroy(plugin); restored();
    for(int i=0;i<3;++i) {
        plugin=create(""); check(plugin && plugin->Initialize(&host,nullptr,4+i),"private runtime reloads independently");
        fixture_frame(); check(draws==2,"reloaded plugin draws from saved character settings");
        destroy(plugin); restored();
    }
    fixture_live=false; fixture_endtoend=false;
    print("Standalone integration: link arcs, draggable panel, all five detection types, context, hybrid fills, commands, five UI tabs, settings, profiling, zoning and reloads passed.\r\n");
}
