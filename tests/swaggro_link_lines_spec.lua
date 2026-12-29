local dir=debug.getinfo(1,'S').source:sub(2):match('^(.*[\\/])') or './'
package.path=dir..'../swaggro/?.lua;'..package.path
local ffi=require('ffi')
require('swaggro_mesh')
local lines=require('swaggro_link_lines')
local passed=0
local function check(value,message) assert(value,message); passed=passed+1 end
local function near(a,b) return math.abs(a-b)<.0001 end
local positions={}
for i=1,7 do positions[i]={id=i+100,x=(i-1)*1.5,y=15,z=0} end
local entity={}
for method,field in pairs({GetServerId='id',GetLocalPositionX='x',GetLocalPositionY='y',
    GetLocalPositionZ='z',GetClaimStatus='claim',GetStatus='status',GetRenderFlags0='hidden'}) do
    entity[method]=function(_,i) return positions[i][field] or 0 end
end
function entity:GetSpawnFlags() return 0x10 end
function entity:GetHPPercent() return 100 end
local function report(index,...)
    local r={index=index,id=positions[index].id,items={}}
    for _,i in ipairs({...}) do r.items[#r.items+1]={index=i,id=positions[i].id} end
    return r
end
local view={_11=1,_12=0,_13=0,_21=0,_22=1,_23=0,_31=0,_32=0,_33=1,_41=0,_42=0,_43=0}
local projection={_22=1.5,_34=1,_44=0}
local frame={entity=entity,color={1,.58,.16},opacity=.95,camera={view={[0]=view},projection={[0]=projection}}}
local function draw(now)
    frame.now=now
    local result={}
    lines.emit(frame,function(p,n,fill)
        assert(fill and n%3==0 and n<=816)
        for i=0,n-1 do
            assert(math.abs(p[i].x)<200 and math.abs(p[i].y)<200 and math.abs(p[i].z)<200,'finite vertices')
        end
        result[#result+1]=ffi.string(p,n*ffi.sizeof('swaggro_vertex'))
    end)
    return result
end
local r=report(1,2,3,4,5,6,7)
local state=lines.track(nil,r,1000)
frame.state=state
check(lines.track(state,r,1030)==state,'reused report avoids allocation')
check(not lines.track(state,nil,1040) and not lines.track(state,report(1),1040),'off and empty reset animation')
local first=draw(1000)
check(#first==6 and first[1]~=first[6],'all six helpers receive separate arcs')
local moving=draw(1240)
check(first[1]~=moving[1],'glint moves along path')
local still=draw(1600)
check(#still[1]==768*16 and #moving[1]>#still[1],'only glint disappears')
local p=ffi.cast('const swaggro_vertex*',still[6])
local function center(i,x,y,z)
    return near(p[i].x,x) and near(p[i].y,y) and near(p[i].z,z)
end
check(center(11,0,-.85,15) and center(31*24+8,9,-.85,15),'centers attach to both monsters')
check(p[15*24+8].y < -2 and p[15*24+8].z>15,'lift and slight sideways bend')
check(p[0].color<0x1000000 and p[11].color>0xe0000000,'transparent edges and bright core')
local reordered=lines.track(state,report(1,7,2),1650)
frame.state=reordered
check(draw(1650)[1]==still[6],'no glint replay when helpers reorder')
frame.state=lines.track(reordered,report(1,2,7,3),1750)
local again=draw(1750)
check(again[1]==still[1] and again[3]~=still[2],'only returning helper animates')
check(lines.track(state,report(4,2),1800).starts[102]==1800,'new target restarts its own arcs')
frame.state=lines.track(state,report(1,7),1810)
positions[7].claim=22; check(#draw(1810)==0,'claim drops immediately')
positions[7].claim=0; positions[7].id=500
check(#draw(1810)==0,'slot reuse drops immediately')
positions[7].id=107; positions[7].x=6
check(draw(1811)[1]~=still[6],'movement follows between refreshes')
positions[7].x=9; frame.opacity=.4
check(draw(1811)[1]~=still[6],'opacity changes geometry colors')
frame.opacity=.95; frame.color={.1,.5,.8}
check(draw(1811)[1]~=still[6],'tint changes geometry colors')
positions[7].x=0/0; check(#draw(1812)==0,'unavailable position skipped')
positions[7].x=0; check(#draw(1813)==0,'coincident endpoints skipped')
positions[7].y=-10
check(#draw(1815)==1,'finite steep arc crossing camera plane')
positions[1].y=-18
check(#draw(1816)==0,'behind camera skipped')
print(('Swaggro link lines: %d checks passed'):format(passed))
