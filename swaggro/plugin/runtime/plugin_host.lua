-- SPDX-License-Identifier: GPL-3.0-or-later
-- A small private host, not an Addons plugin client. No host Lua state, events,
-- command injection, packet modification or external Lua modules are used.
local ffi=require('ffi')
ffi.cdef[[
void sp_message(const char*); void sp_subscription(int); void* sp_device(void);
double sp_entity(uint32_t,uint32_t); const char* sp_name(uint32_t);
uint32_t sp_monsters(uint16_t*,uint32_t);
uint32_t sp_player(uint32_t);
uint32_t sp_context(void); int sp_hold(uint32_t,uint32_t);
void* __stdcall GetModuleHandleA(const char*);
int __stdcall CreateDirectoryA(const char*,void*);
int __stdcall MoveFileExA(const char*,const char*,uint32_t);
int __stdcall QueryPerformanceCounter(int64_t*);
int __stdcall QueryPerformanceFrequency(int64_t*);
]]
local host=ffi.load(SWAGGRO_PLUGIN.dll)
SWAGGRO_PLUGIN.host=host
function SWAGGRO_PLUGIN.held(key,modifiers) return host.sp_hold(key,modifiers)~=0 end
local bit=require('bit')
function SWAGGRO_PLUGIN.context()
    local value=tonumber(host.sp_context())
    return {hp=bit.band(value,1)~=0 and bit.band(bit.rshift(value,8),255) or nil,
        invisible=bit.band(value,2)~=0 and bit.band(value,4)~=0 or nil,
        sneak=bit.band(value,2)~=0 and bit.band(value,8)~=0 or nil}
end
local kernel=ffi.load('kernel32')
local install=SWAGGRO_PLUGIN.install:gsub('\\','/'):gsub('/+$','')
SWAGGRO_PLUGIN.install=install
SWAGGRO_PLUGIN.reports=install..'/logs/swaggro'
function SWAGGRO_PLUGIN.mkdir(path)
    local current=''
    for part in path:gsub('\\','/'):gmatch('[^/]+') do
        current=current=='' and part or current..'/'..part
        if not current:match('^[A-Za-z]:$') then kernel.CreateDirectoryA(current,nil) end
    end
end
function SWAGGRO_PLUGIN.replace(from,to) return kernel.MoveFileExA(from,to,9)~=0 end
SWAGGRO_PLUGIN.mkdir(SWAGGRO_PLUGIN.reports)
T=function(t) return t end
package.preload.common=function() return {} end
package.preload.chat=function()
    return {header=function(name) return {append=function(_,s) return '['..name..'] '..s end} end,
        message=function(s) return s end}
end
package.preload.settings=function() return require('plugin_settings') end
package.preload.imgui=function() return require('plugin_imgui') end
function print(...)
    local items={...}; for i=1,#items do items[i]=tostring(items[i]) end
    host.sp_message(table.concat(items,'\t'))
end
function string:args() local a={}; for s in self:gmatch('%S+') do a[#a+1]=s end; return a end
addon={path=install..'/plugins/swaggro/'}
local entity={}
for field,name in ipairs({'GetServerId','GetSpawnFlags','GetRenderFlags0','GetHPPercent',
    'GetStatus','GetLocalPositionX','GetLocalPositionY','GetLocalPositionZ','GetLocalPositionYaw',
    'GetClaimStatus','GetPetTargetIndex'}) do
    entity[name]=function(_,index) return tonumber(host.sp_entity(index,field)) end
end
local indices=ffi.new('uint16_t[?]',0x8FF)
function SWAGGRO_PLUGIN.monsters()
    local count=tonumber(host.sp_monsters(indices,0x8FF))
    local result={}
    for i=1,count do result[i]=tonumber(indices[i-1]) end
    return result
end
function entity:GetName(index) return ffi.string(host.sp_name(index)) end
local player={GetIsZoning=function() return tonumber(host.sp_player(1)) end}
local party={GetMemberTargetIndex=function() return tonumber(host.sp_player(2)) end,
    GetMemberZone=function() return tonumber(host.sp_player(3)) end}
local target={GetTargetIndex=function() return tonumber(host.sp_player(4)) end}
local memory={GetEntity=function() return entity end,GetPlayer=function() return player end,
    GetParty=function() return party end,GetTarget=function() return target end}
AshitaCore={GetMemoryManager=function() return memory end,
    GetDirect3DDevice=function() return host.sp_device() end}
local counter,frequency=ffi.new('int64_t[1]'),ffi.new('int64_t[1]')
assert(kernel.QueryPerformanceFrequency(frequency)~=0,'Performance clock unavailable')
local scale=1000/tonumber(frequency[0])
local function now() kernel.QueryPerformanceCounter(counter); return tonumber(counter[0])*scale end
local events={}
ashita={time={clock=function() return {ms=now()} end},events={},memory={}}
function ashita.events.register(event,name,fn)
    events[event]=events[event] or {}; events[event][name]=fn
    if event=='d3d_dpup' then host.sp_subscription(1) end
end
function ashita.events.unregister(event,name)
    if events[event] then events[event][name]=nil end
    if event=='d3d_dpup' then host.sp_subscription(events[event] and next(events[event]) and 1 or 0) end
end
function swaggro_dispatch(event,command,id)
    if event=='d3d_present' then require('plugin_settings').poll() end
    local data=event=='command' and {command=command,blocked=false} or {id=id}
    if events[event] then for _,fn in pairs(events[event]) do fn(data) end end
    return data.blocked==true
end
local mem=ashita.memory
function mem.get_base(name) return tonumber(ffi.cast('uintptr_t',kernel.GetModuleHandleA(name))) end
function mem.get_size(name)
    local base=mem.get_base(name); if base==0 then return 0 end
    local p=ffi.cast('const uint8_t*',base)
    if p[0]~=0x4D or p[1]~=0x5A then return 0 end
    local pe=tonumber(ffi.cast('const uint32_t*',p+0x3c)[0])
    if pe>0x100000 or ffi.cast('const uint32_t*',p+pe)[0]~=0x4550 then return 0 end
    return tonumber(ffi.cast('const uint32_t*',p+pe+24+56)[0])
end
for suffix,type_name in pairs({uint8='uint8_t',uint32='uint32_t',int32='int32_t',float='float'}) do
    mem['read_'..suffix]=function(address) return tonumber(ffi.cast('const '..type_name..'*',address)[0]) end
end
function mem.find(name,offset,signature,adjust,occurrence)
    local base,size=mem.get_base(name),mem.get_size(name)
    if base==0 or size==0 then return 0 end
    local pattern={}; for pair in signature:gmatch('..') do pattern[#pattern+1]=tonumber(pair,16) or -1 end
    local p=ffi.cast('const uint8_t*',base); local found=0
    for i=offset or 0,size-#pattern do
        local match=true
        for j=1,#pattern do if pattern[j]>=0 and p[i+j-1]~=pattern[j] then match=false; break end end
        if match then
            if found==(occurrence or 0) then return base+i+(adjust or 0) end
            found=found+1
        end
    end
    return 0
end
return SWAGGRO_PLUGIN
