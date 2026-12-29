// SPDX-License-Identifier: GPL-3.0-or-later
#include "runtime.h"
extern "C" {
#include "lua.h"
#include "lauxlib.h"
#include "lualib.h"
}
#include <cstring>
#include <cstdio>
#include "embedded.h"
namespace {
lua_State* state;
bool failed;
bool dispatching;
void report() {
    const char* error=lua_tostring(state,-1);
    sp_message(error?error:"Unknown private runtime error.");
    lua_pop(state,1);
}
int loader(lua_State* L) {
    const char* name=luaL_checkstring(L,1);
    for(const auto& module:modules) if(!std::strcmp(name,module.name)) {
        if(luaL_loadbuffer(L,module.code,module.size,module.source)) return lua_error(L);
        return 1;
    }
    lua_pushliteral(L,"\n\tNo embedded Swaggro module."); return 1;
}
}
extern "C" int sp_runtime_start(const char* dll,const char* install) {
    if(state) return 0;
    state=luaL_newstate(); failed=false;
    if(!state) { sp_message("Could not allocate Swaggro's private runtime."); return 0; }
    luaL_openlibs(state);
    lua_newtable(state);
    lua_pushstring(state,dll); lua_setfield(state,-2,"dll");
    lua_pushstring(state,install); lua_setfield(state,-2,"install");
    lua_pushliteral(state,"1.0.0"); lua_setfield(state,-2,"version");
    lua_setglobal(state,"SWAGGRO_PLUGIN");
    // No arbitrary Lua/C extensions. All executable modules are embedded.
    lua_getglobal(state,"package"); lua_getfield(state,-1,"loaders");
    lua_rawgeti(state,-1,1); lua_remove(state,-2); lua_newtable(state);
    lua_pushvalue(state,-2); lua_rawseti(state,-2,1); lua_remove(state,-2);
    lua_pushcfunction(state,loader); lua_rawseti(state,-2,2);
    lua_setfield(state,-2,"loaders"); lua_pop(state,1);
    const char* boot="require('plugin_host'); require('swaggro')";
    if(luaL_loadstring(state,boot) || lua_pcall(state,0,0,0)) { report(); sp_cancel(); lua_close(state); state=nullptr; return 0; }
    return 1;
}
extern "C" int sp_runtime_event(const char* name,const char* text,unsigned id) {
    if(!state || (failed && std::strcmp(name,"unload"))) return 0;
    if(dispatching) return 0;
    dispatching=true;
    const int top=lua_gettop(state);
    lua_getglobal(state,"swaggro_dispatch");
    lua_pushstring(state,name); lua_pushstring(state,text?text:""); lua_pushinteger(state,id);
    if(lua_pcall(state,3,1,0)) { report(); failed=true; sp_cancel(); lua_settop(state,top); dispatching=false; return 0; }
    int blocked=lua_toboolean(state,-1); lua_settop(state,top); dispatching=false; return blocked;
}
extern "C" int sp_runtime_busy() { return dispatching; }
extern "C" void sp_runtime_stop() {
    if(!state) return;
    sp_runtime_event("unload",nullptr,0);
    sp_cancel(); // Discard every borrowed pointer before destroying its owner.
    lua_close(state); state=nullptr; failed=false;
}
