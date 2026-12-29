local dir=debug.getinfo(1,'S').source:sub(2):match('^(.*[\\/])') or './'
package.path=dir..'../swaggro/?.lua;'..package.path
T=function(t) return t end
local core,config=require('swaggro_core'),require('swaggro_config')
local rules,ranges,controls=require('swaggro_detection'),require('swaggro_ranges'),require('swaggro_controls')
local passed=0
local function check(value,label) assert(value,label); passed=passed+1 end
local s=config.defaults(); s.schema=3; s.sound_fill[1]=.27; s.lift[1]=.08
s.mode[1]='target'; s.phoenix_ranges[1]=false; config.migrate(s)
check(s.schema==4 and s.sound_fill[1]==.27 and s.lift[1]==.08 and s.mode[1]=='target' and not s.phoenix_ranges[1], 'migration retains custom preferences')
local previous={schema=4,links={false},labels={false},sound_fill={.43}}
config.migrate(previous)
check(not previous.link_lines[1] and not previous.lock_panel[1] and previous.link_line_opacity[1]==.95
    and not previous.links[1] and not previous.labels[1] and previous.sound_fill[1]==.43,'existing profiles retain settings and gain optional lines and panel lock')
check(s.blood[1] and s.ability[1] and s.labels[1] and not s.context_dim[1] and not s.nearby_outline[1] and s.hold_key[1]==0, 'new optional controls default off')
s.mode[1]='all'; s.phoenix_ranges[1]=true
local entry={Aggro=true,Sight=true,Sound=true,Magic=true,Blood=true,JA=true}
entry.Aliases={Test=true}
local db={Phoenix={[102]=entry,[103]=entry}}
local entity={GetServerId=function(_,i)return i==1 and 204 or 100+i end,
    GetSpawnFlags=function()return 0x10 end,GetRenderFlags0=function()return 1 end,
    GetHPPercent=function()return 100 end,GetStatus=function()return 0 end,
    GetLocalPositionX=function(_,i)return i==1 and 0 or 10 end,
    GetLocalPositionY=function()return 0 end,GetLocalPositionZ=function()return 0 end,
    GetLocalPositionYaw=function()return .3 end,GetName=function()return 'Test' end}
local function collect(context,target)
    local o=core.options(s); o.context=context; o.indices={2,3}
    o.resolve_range=function(id,name,kind,options)return ranges.resolve(id,name,1,kind,options)end
    local list=core.collect(entity,1,target or 2,db,o)
    local map={}; for _,shape in ipairs(list)do map[shape.index..':'..shape.kind]=shape end
    return map,list,o
end
local base,list,options=collect()
check(#list==10,'five independent types per monster')
for _,kind in ipairs({'blood','ability'})do
    local shape=base['2:'..kind]
    check(shape.radius==20 and shape.angle==360 and shape.range_source=='Public detection rule','Phoenix '..kind..' circle')
    local nf,nl=0,0; core.geometry(shape,.08,function()nf=nf+1 end,function()nl=nl+1 end)
    check(nf==64 and nl==64,'unchanged circle resolution for '..kind)
end
check(rules.label({kind='sight',true_detection=true})=='True sight' and rules.label({kind='sound',true_detection=true})=='True hearing','explicit true detection labels')
check(rules.label(base['2:ability'])=='JA / WS' and rules.condition('blood')=='HP below 75%','trigger labels')
s.context_dim[1]=true
local m=collect({hp=75,invisible=true,sneak=true})
for _,kind in ipairs({'sight','sound','blood'})do
    check(m['2:'..kind].fill==base['2:'..kind].fill*.25 and m['2:'..kind].outline==base['2:'..kind].outline*.25,'bounded dimming for '..kind)
end
check(m['2:magic'].fill==base['2:magic'].fill and m['2:ability'].fill==base['2:ability'].fill,'action ranges remain stable')
m=collect({hp=74})
check(m['2:blood'].fill==base['2:blood'].fill and not m['2:blood'].dim_reason,'blood is active below 75')
m=collect({})
check(m['2:blood'].fill==base['2:blood'].fill and m['2:sight'].fill==base['2:sight'].fill,'unknown context does not dim')
entry.TrueSight=true; entry.TrueHearing=true
m=collect({hp=100,invisible=true,sneak=true})
check(not m['2:sight'].dim_reason and not m['2:sound'].dim_reason and m['2:blood'].dim_reason,'true detection ignores stealth but blood still uses HP')
entry.TrueHearing=nil
m=collect({hp=100,sneak=true})
check(not m['2:sound'].dim_reason,'conservative mixed true-detection flags')
entry.TrueSight=nil; s.context_dim[1]=false; s.nearby_outline[1]=true
m=collect(nil,2)
for _,kind in ipairs({'sight','sound','magic','blood','ability'})do
    check(m['2:'..kind].fill==base['2:'..kind].fill and m['3:'..kind].fill==0,'filled target / outlined nearby '..kind)
    check(m['3:'..kind].outline==base['3:'..kind].outline and m['3:'..kind].radius==base['3:'..kind].radius,'unchanged borders and distance '..kind)
end
m=collect(nil,3); check(m['3:blood'].fill>0 and m['2:blood'].fill==0,'target changes transfer fill immediately')
s.blood[1]=false; s.ability[1]=false
m,list=collect(); check(#list==6 and not m['2:blood'] and not m['2:ability'],'independent filters')
entry.Aggro=false; m,list=collect(); check(#list==0,'passive monsters remain excluded'); entry.Aggro=true
s.phoenix_ranges[1]=false; s.blood_range[1]=17; s.ability_range[1]=19
check(ranges.resolve(1,'Test',1,'blood',core.options(s))==17 and ranges.resolve(1,'Test',1,'ability',core.options(s))==19,'manual ranges')
local polls=0; local down=false
local function poll(key,mods) polls=polls+1; check(key==119 and mods==5,'configured F8 + Ctrl + Shift only'); return down end
s.enabled[1]=false; s.mode[1]='target'
local enabled,mode,held=controls.effective(s,false,poll)
check(not enabled and mode=='target' and not held and polls==0,'disabled hotkey never polls')
s.hold_key[1]=119; s.hold_ctrl[1]=true; s.hold_shift[1]=true; down=true
enabled,mode,held=controls.effective(s,false,poll)
check(enabled and mode=='all' and held and not s.enabled[1] and s.mode[1]=='target','hold reveals nearby without editing saved values')
down=false; enabled,mode,held=controls.effective(s,false,poll)
check(not enabled and mode=='target' and not held,'release restores off and target mode')
down=true; local before=polls; enabled,mode,held=controls.effective(s,true,poll)
check(not enabled and not held and polls==before,'settings/profiler block hotkey before polling')
enabled,mode,held=controls.effective(s,false,function()return false end)
check(not enabled and not held,'native focus/chat gate is respected')
s.hold_key[1]=999; enabled,mode,held=controls.effective(s,false,poll)
check(not held and polls==before,'invalid hotkey is ignored')
check(options.terrain_spacing==1.25 and options.terrain_budget==192 and options.max_monsters==32,'terrain quality and budgets unchanged')
print(('Swaggro features: %d detection, context, migration and hold-key checks passed'):format(passed))
