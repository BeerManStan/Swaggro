-- Migration, character switching and save failures must never damage legacy files.
package.path='./swaggro/plugin/runtime/?.lua;'..package.path
local files,operations={},{}
local real_io,real_clock=io,os.clock
local name,id,index,zoning,clock='Fixture',204,1,0,0
local P={install='test',host={sp_name=function() return name end,
    sp_player=function(field) return ({[1]=zoning,[2]=index,[5]=id})[field] end},
    mkdir=function() end,replace=function(from,to)
        assert(files[from]); files[to]=files[from]; files[from]=nil; operations[#operations+1]=to; return true
    end}
SWAGGRO_PLUGIN=P
io={open=function(path,mode)
    if mode=='rb' then
        if not files[path] then return nil,'missing',2 end
        return {read=function()return files[path]end,close=function()return true end}
    end
    return {write=function(_,text) files[path]=text; return true end,close=function()return true end}
end}
os.clock=function()return clock end
local old='test/config/addons/swaggro/'
local new='test/config/plugins/swaggro/'
local legacy="require('common'); local s=T{schema=3,enabled=T{false},mode=T{'target'},sound_color=T{.2,.5,.8},sound_fill=T{.27},lift=T{.08}}; return s"
files[old..'Fixture_204/settings.lua']=legacy
local defaults={schema=0,enabled={true},mode={'all'},sound_color={1,1,1},sound_fill={.12},lift={.12},magic={true}}
local module=require('plugin_settings'); local current=module.load(defaults)
assert(current.enabled[1]==false and current.mode[1]=='target' and current.lift[1]==.08)
assert(current.sound_color[1]==.2 and current.sound_fill[1]==.27 and current.magic[1])
module.save()
assert(files[old..'Fixture_204/settings.lua']==legacy,'legacy settings were touched')
local saved=assert(loadstring(files[new..'Fixture_204/settings.lua']))()
assert(saved.sound_color[1]==.2 and saved.sound_fill[1]==.27 and saved.enabled[1]==false)
module.register('settings','test',function(s) current=s end)
files[new..'Other_999/settings.lua']="return {schema=3,mode={'all'},lift={.42}}"
name,id='Other',999; clock=1; module.poll()
assert(current.lift[1]==.42 and current.mode[1]=='all')
current.lift[1]=.33; module.save()
name,id='Fixture',204; clock=2; module.poll(); assert(current.lift[1]==.08)
assert(assert(loadstring(files[new..'Other_999/settings.lua']))().lift[1]==.33)
files[new..'Broken_555/settings.lua']='this is not lua'
name,id='Broken',555; clock=3
assert(not pcall(module.poll),'malformed new profile should not replace the current profile')
assert(files[new..'Broken_555/settings.lua']=='this is not lua')
module.save(); assert(files[old..'Fixture_204/settings.lua']==legacy)
-- A failed replacement retains both the previous committed file and the temp.
local committed=files[new..'Fixture_204/settings.lua']; current.lift[1]=.9
P.replace=function()return false end
assert(not pcall(module.save)); assert(files[new..'Fixture_204/settings.lua']==committed)
assert(files[new..'Fixture_204/settings.lua.tmp'])
-- Partial/invalid value types retain valid defaults without changing other keys.
package.loaded.plugin_settings=nil; P.replace=function()return true end
name,id='Types',88; files[old..'Types_88/settings.lua']="return {enabled='bad',sound_color={.1,'bad',.3},mode={'target'}}"
local typed=require('plugin_settings').load(defaults)
assert(typed.enabled[1] and typed.sound_color[1]==.1 and typed.sound_color[2]==1 and typed.sound_color[3]==.3)
assert(typed.mode[1]=='target' and defaults.mode[1]=='all')
io=real_io; os.clock=real_clock; SWAGGRO_PLUGIN=nil
print('Swaggro plugin settings: migration, exact values, character isolation, corrupt profiles and atomic-save failure passed')
