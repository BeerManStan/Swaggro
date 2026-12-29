-- Independent old/new fields and queues: identical query order, expiry and
-- vertex bytes, including cold starts and missing floors that force refreshes.
local dir=debug.getinfo(1,'S').source:sub(2):match('^(.*[\\/])') or './'
package.path=dir..'../swaggro/?.lua;'..package.path
local terrain=require('swaggro_terrain')
local native=require('swaggro_native')
local ffi=require('ffi')
assert(native.available(),native.status())
local passed=0
local function ok(label,v) assert(v,label); passed=passed+1 end
local function fixture(legacy)
    local now,frame,queries=0,0,{}
    local function height(x,h,z)
        queries[#queries+1]=('%.8f:%.8f:%.8f'):format(x,h,z)
        if frame%29<10 and x>2 and z>1 then return nil end
        if frame>70 and z>4 then return 4.5 end
        return .2*math.sin(x*.3)+.1*math.cos(z*.4)
    end
    local cache=terrain.cache(height,function() return now end,4096)
    local surfaces=terrain.surface(cache)
    local shapes={}
    for i,kind in ipairs({'sight','sound','magic','magic'}) do
        shapes[i]={index=i,kind=kind,x=i*.71,y=-i*.33,z=0,yaw=.4,
            radius=kind=='sight' and 15 or kind=='sound' and 8 or i==4 and 100 or 20,
            angle=kind=='sight' and 90 or 360}
    end
    local o={lift=.08,terrain_spacing=1.25,fill=.12,outline=.7,profile_legacy_prepare=legacy}
    return function(tick)
        frame=tick; now=tick*.17; queries={}
        -- Complete traversals over 30 seconds include raw-cache expiry, one
        -- second miss retries, field renewal and fractional fine-grid spacing.
        cache.begin(frame%3==0 and 32 or 192)
        if frame==110 then cache.clear(); surfaces.clear() end
        for i,s in ipairs(shapes) do
            if frame%5~=0 then s.x=s.x+.017*i; s.yaw=s.yaw+.031 end
            s.z=frame>60 and frame<80 and 2 or 0
        end
        local fields,versions,natives=surfaces.prepare(shapes,o.terrain_spacing,false,not legacy)
        local result={}
        for i,s in ipairs(shapes) do
            local m=assert(native.build(s,o,natives[s],0x3341c3ff,0xb241c3ff),native.status())
            -- The next build reuses native scratch, so copy now.
            result[i]={fills=ffi.string(m.fills,m.nf*16),lines=ffi.string(m.lines,m.nl*16),version=versions[s]}
        end
        return result,table.concat(queries,'|'),cache.stats()
    end
end
local previous,optimized=fixture(true),fixture(false)
for frame=1,200 do
    local a,qa,sa=previous(frame)
    if frame%17==0 then collectgarbage('collect'); collectgarbage('collect') end
    local b,qb,sb=optimized(frame)
    ok('identical collision query sequence frame '..frame,qa==qb and sa.pending==sb.pending and sa.failed==sb.failed)
    for i=1,#a do
        ok('identical vertices and cache version frame '..frame..' shape '..i,
            a[i].fills==b[i].fills and a[i].lines==b[i].lines and a[i].version==b[i].version)
    end
end
-- Force a refresh with unchanged coarse heights but new fine evidence. Reuse
-- must preserve storage/hints only: expired heights still get looked up again.
local now,fine_height,coarse_height,edge_height=0,.1,0,nil
local simple={time=function() return now end,exhausted=function() return true end,changes=function() return {} end}
local function sample(x,h,z)
    if edge_height and x==10 and z==10 then return edge_height,'ready',now end
    if fine_height==false and x==2.5 and z==0 then return nil,'missing',now end
    return x==2.5 and z==0 and fine_height or coarse_height,'ready',now
end
simple.at,simple.peek=sample,sample
local surfaces=terrain.surface(simple)
local s={index=1,kind='sound',radius=8,angle=360,x=0,y=0,z=0,yaw=0}
local _,_,fields=surfaces.prepare({s},1.25)
local first=fields[s]
ok('initial fine height available',first.native.get_detail(2,0,true)==.1)
local records,record=first.native.detail_nodes,first.native.detail_nodes[2][0]
now,fine_height=11,.4
_,_,fields=surfaces.prepare({s},1.25)
local refreshed=fields[s]
ok('unchanged coarse refresh reuses existing detail storage',refreshed~=first and refreshed.native.detail_nodes==records)
ok('recycled detail is stale until its fresh lookup',record.stale==true)
ok('fine heights are refreshed even when coarse heights are unchanged',refreshed.native.get_detail(2,0,true)==.4
    and refreshed.native.detail_nodes[2][0]==record and record.stamp==11)
now,fine_height=22,false
_,_,fields=surfaces.prepare({s},1.25)
local _,missing=fields[s].native.get_detail(2,0,true)
ok('recycled record observes newly missing fine ground',missing=='missing')
now,fine_height=24,.2
_,_,fields=surfaces.prepare({s},1.25)
ok('recycled record observes recovered ground after miss expiry',fields[s].native.get_detail(2,0,true)==.2)
records=fields[s].native.detail_nodes
now,edge_height=35,2
_,_,fields=surfaces.prepare({s},1.25)
ok('changed coarse corner outside seed plane rejects recycling',fields[s].native.detail_nodes~=records)
records=fields[s].native.detail_nodes
now,coarse_height=46,1
_,_,fields=surfaces.prepare({s},1.25)
ok('a changed coarse surface does not borrow old height hints',fields[s].native.detail_nodes~=records)
records=fields[s].native.detail_nodes
fields[s].invalidate()
ok('whole-field invalidation also replaces the recyclable detail storage',fields[s].native.detail_nodes~=records)
native.clear()
print(('Swaggro preparation: %d exact-output checks passed'):format(passed))
