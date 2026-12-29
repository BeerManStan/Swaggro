-- SPDX-License-Identifier: GPL-3.0-or-later
-- Independent per-character settings. Legacy files are read only once when a
-- plugin profile is absent; they are never modified. Saves replace atomically.
local ffi=require('ffi')
local P=SWAGGRO_PLUGIN
local host=P.host
local M={}
local current,defaults,key,callback,last_poll
local root=P.install..'/config/plugins/swaggro/'
local legacy=P.install..'/config/addons/swaggro/'
local function copy(t)
    local r={}; for k,v in pairs(t) do r[k]=type(v)=='table' and copy(v) or v end; return r
end
local function merge(target,source)
    for k,v in pairs(target) do
        local value=source[k]
        if type(value)==type(v) then
            if type(v)=='table' then merge(v,value) else target[k]=value end
        end
    end
end
local function character()
    if host.sp_player(1)~=0 then return nil end
    local index,id=tonumber(host.sp_player(2)),tonumber(host.sp_player(5))
    if index<=0 or index>=0x900 or id<=0 then return nil end
    local name=ffi.string(host.sp_name(index))
    if name=='' or not name:match('^[A-Za-z0-9_%-]+$') then return nil end
    return name..'_'..id
end
local function read(path)
    local file,err,code=io.open(path,'rb')
    if not file then
        if code==2 then return nil end
        error('Cannot read settings: '..path..': '..tostring(err))
    end
    local text=file:read('*a'); file:close()
    assert(text and #text<=1024*1024,'Settings file is too large or unreadable: '..path)
    local fn,why=loadstring(text,'@'..path)
    assert(fn,'Invalid settings file '..path..': '..tostring(why))
    setfenv(fn,{T=function(t)return t end,require=function(name) assert(name=='common'); return {} end})
    local ok,value=pcall(fn)
    assert(ok and type(value)=='table','Invalid settings data: '..path..': '..tostring(value))
    return value
end
local function load_profile(profile)
    local found=read(root..profile..'/settings.lua')
    if not found then found=read(legacy..profile..'/settings.lua') end
    if not found and profile~='defaults' then
        found=read(root..'defaults/settings.lua') or read(legacy..'defaults/settings.lua')
    end
    local result=copy(defaults)
    if found then merge(result,found) end
    return result
end
local function serialize(value)
    if type(value)=='table' then
        local keys={}; for k in pairs(value) do keys[#keys+1]=k end
        table.sort(keys,function(a,b)return tostring(a)<tostring(b)end)
        local parts={'{\n'}
        for _,k in ipairs(keys) do parts[#parts+1]='['..serialize(k)..']='..serialize(value[k])..',\n' end
        parts[#parts+1]='}'; return table.concat(parts)
    elseif type(value)=='string' then return string.format('%q',value)
    elseif type(value)=='boolean' then return tostring(value)
    elseif type(value)=='number' and value==value and math.abs(value)<math.huge then return ('%.17g'):format(value)
    else error('Unsupported settings value') end
end
function M.load(d)
    defaults=copy(d); key=character() or 'defaults'; current=load_profile(key)
    return current
end
function M.register(_,_,fn) callback=fn end
function M.save()
    if not current then return end
    local dir=root..key; P.mkdir(dir)
    local path=dir..'/settings.lua'; local temp=path..'.tmp'
    local file,why=io.open(temp,'wb'); assert(file,'Cannot save settings: '..tostring(why))
    local ok,err=file:write('-- Swaggro standalone plugin settings.\nreturn '..serialize(current)..'\n')
    local closed,closeerr=file:close()
    assert(ok and closed,'Cannot finish settings save: '..tostring(err or closeerr))
    assert(P.replace(temp,path),'Cannot replace settings file: '..path)
end
function M.poll()
    local now=os.clock(); if last_poll and now-last_poll<.5 then return end; last_poll=now
    local next_key=character()
    if next_key and next_key~=key then
        -- Load before changing ownership; a malformed new profile cannot cause
        -- the current character's settings to overwrite another character.
        local next_settings=load_profile(next_key)
        M.save(); key,current=next_key,next_settings
        if callback then callback(current) end
    end
end
return M
