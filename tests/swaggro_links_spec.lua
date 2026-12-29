local dir=debug.getinfo(1,'S').source:sub(2):match('^(.*[\\/])') or './'
package.path=dir..'../swaggro/?.lua;'..package.path
local catalog,links=require('swaggro_catalog'),require('swaggro_links')
local passed=0
local function check(value,message) assert(value,message); passed=passed+1 end
local function zone(sid) return catalog.zone(math.floor(sid/4096)%4096) end
local grove,_,radius=zone(17358849)
local grunt,orc,bats=grove[17358849],grove[17358851],grove[17358856]
local match=links.match
check(grunt.Family==orc.Family and orc.LinkRadius==10 and radius>=10,'Yughott family and radius from Phoenix')
check(match(grunt,orc,10,0,0,0)=='Sight','different names of the same family at exact radius')
check(not match(grunt,orc,10,0,.1,0),'height counts toward link radius')
check(not match(grunt,orc,5,0,0,math.pi),'helper facing away')
check(match(grunt,orc,0,7,0,-math.pi/2)=='Sight' and not match(grunt,orc,0,7,0,math.pi/2),'calibrated north heading')
check(match(grunt,orc,-5,0,0,-math.pi+.01)=='Sight','yaw wraps cleanly')
check(not match(grunt,orc,2,2,0,0) and match(grunt,orc,2,1.95,0,0)=='Sight','strict Phoenix cone edge')
check(match(grunt,orc,0,0,0,math.pi)=='Sight','coincident horizontal positions')
check(match(grunt,orc,5,0,0,0/0)==nil,'unreadable facing is uncertain')
check(not match(grunt,bats,4,0,0,0),'nearby unrelated family')
check(match(bats,bats,9,0,0,math.pi)=='Sound','sound beyond normal aggro radius and behind helper')
check(not match(bats,bats,10.01,0,0,0),'sound outside link range')
local function row(t)
    return setmetatable(t,{__index=orc})
end
check(match(grunt,row{Sound=true},9,0,0,math.pi)=='Sound','hearing bypasses facing on a dual-sense mob')
check(match(grunt,row{Family=999,Link=false},5,0,0,0)=='Sight','cross-family sublink')
check(not match(row{Link=false},orc,5,0,0,0),'no self-link even if the sublink matches')
check(not match(grunt,row{Allegiance=1},5,0,0,0),'different allegiance')
check(not match(grunt,row{NoLink=true},5,0,0,0),'no-link helper')
check(not match(row{OneWay=true},orc,5,0,0,0) and match(grunt,row{OneWay=true},5,0,0,0),'one-way restriction is directional')
local demon=zone(17236015)[17236015]
check(demon.LinkRadius==15 and match(demon,demon,14,0,0,0)=='Sight','non-default Phoenix link radius')
local group=zone(17350662)
check(match(group[17350662],group[17350664],40,0,0,math.pi)=='Superlink','known scripted superlink bypasses facing and range')
check(not match(group[17350662],orc,2,0,0,0),'unrelated helpers never inherit a superlink')
check(zone(17244539)[17244539].OneWay,'Cactrot Rapido one-way script recognized')
local crawler=zone(17285205)[17285205]
check(not crawler.Aggro and match(crawler,crawler,9,0,0,0)=='Sound','passive monsters can link')

local mobs={
    [2]={id=17358849,name='Orcish Grunt',x=30},
    [3]={id=17358851,name='Orcish Stonechucker',x=22},
    [4]={id=17358854,name='Orcish Stonechucker',x=33,yaw=math.pi},
    [5]={id=17358856,name='Grotto Bats',x=31},
}
local entity={}
for method,field in pairs({GetServerId='id',GetName='name',GetLocalPositionX='x',GetLocalPositionY='y',
    GetLocalPositionZ='z',GetLocalPositionYaw='yaw',GetStatus='status',GetRenderFlags0='hidden',
    GetClaimStatus='claim',GetPetTargetIndex='pet'}) do
    entity[method]=function(_,i) return mobs[i] and mobs[i][field] or 0 end
end
function entity:GetSpawnFlags(i) return mobs[i].flags or 0x10 end
function entity:GetHPPercent(i) return mobs[i].hp or 100 end
local db={Phoenix=grove,MaxLinkRadius=radius}
local scans,clock=0,0
local function discover() scans=scans+1; return {2,3,4,5} end
local cache=links.new()
local function refresh(index,advance)
    clock=clock+(advance or 101)
    return cache.update(entity,db,index,clock,discover)
end
local a=refresh(2)
check(#a.items==2 and a.items[1].distance==3 and a.items[1].bearing=='E' and a.items[2].bearing=='W','sorted same-name mobs with bearings from target')
check(refresh(2,50)==a and scans==1,'no per-frame nearby scan')
mobs[4].yaw=0
check(#refresh(2,50).items==1,'turning changes prediction at 100 ms')
check(#refresh(5,0).items==0 and scans==3,'target switch clears old links immediately')
check(refresh(0)==nil and scans==3,'empty target never discovers')
for _,state in ipairs({{'hp',0},{'hidden',0x4000},{'status',1},{'status',2},{'claim',92},{'flags',1}}) do
    mobs[3][state[1]]=state[2]
    check(#refresh(2).items==0,'exclude unavailable or busy helper: '..state[1])
    mobs[3][state[1]]=nil
end
mobs[2].pet=3
local pet=refresh(2)
check(pet.pet and #pet.items==0,'owned pet is separate from ordinary links')
mobs[2].pet=nil
mobs[3].name='Different'
local uncertain=refresh(2)
check(uncertain.partial and #uncertain.items==0,'unknown nearby identity cannot confirm an empty pull')
mobs[2].id=999
check(refresh(2,0).unavailable,'recycled slot, unknown identity')
mobs[2].id=17358849; mobs[3].name='Orcish Stonechucker'
check(#refresh(2,0).items==1,'slot recovers without waiting')
db={Phoenix={}}
check(refresh(2,0).unavailable,'zone reload invalidates cached matches')
local before=scans
db={Phoenix=zone(17186822)}; mobs[2]={id=17186822,name='Wild Rabbit',x=30}
check(refresh(2).no_group and scans==before,'non-linking target needs no entity scan')
check(refresh(1)==nil,'missing entity cannot display old results')
local total=0
for zid in pairs(require('swaggro_phoenix_detection').zones) do
    local entries,count,max=catalog.zone(zid)
    local unique=0
    for _,v in pairs(entries) do
        assert(v.Family and v.Allegiance and v.Sublink and v.LinkRadius<=max and v.LinkRadius>=0)
        unique=unique+1
    end
    assert(count==unique)
    total=total+count
end
check(total==70623,'all pinned Phoenix records decode')
print(('Swaggro links: %d checks passed'):format(passed))
