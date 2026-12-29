-- Differential checks against the existing Lua terrain implementation.
local dir=debug.getinfo(1,'S').source:sub(2):match('^(.*[\\/])') or './'
package.path=dir..'../swaggro/?.lua;'..package.path
local ffi=require('ffi')
local terrain=require('swaggro_terrain')
local native=require('swaggro_native')
assert(native.available(),native.status())
local passed=0
local function ok(label,v) assert(v,label); passed=passed+1 end
local fills,lines=ffi.new('SGVertex[262144]'),ffi.new('SGVertex[262144]')
local nf,nl=0,0
local fc,lc=0x3341C3FF,0xB241C3FF
local function vertex(buf,n,x,y,z,color) buf[n].x,buf[n].y,buf[n].z,buf[n].color=x,y,z,color end
local function triangle(ax,ay,az,bx,by,bz,cx,cy,cz)
    vertex(fills,nf,ax,ay,az,fc); vertex(fills,nf+1,bx,by,bz,fc); vertex(fills,nf+2,cx,cy,cz,fc); nf=nf+3
end
local function line(ax,ay,az,bx,by,bz)
    vertex(lines,nl,ax,ay,az,lc); vertex(lines,nl+1,bx,by,bz,lc); nl=nl+2
end
local o={lift=.08,terrain_spacing=1.25,fill=.2,outline=.7}
local cases={
    {name='flat sound',kind='sound',radius=8,angle=360,ground=function() return 0 end},
    {name='sloped magic',kind='magic',radius=20,angle=360,ground=function(x,h,z) return .1*x+.04*z end},
    {name='curved sight',kind='sight',radius=15,angle=90,ground=function(x,h,z) return .3*math.sin(x*.4)+.2*math.cos(z*.3) end},
    {name='holes',kind='sound',radius=8,angle=360,ground=function(x,h,z) if x>1 and z>1 then return nil end; return 0 end},
    {name='cliffs',kind='sight',radius=15,angle=180,ground=function(x,h,z) return z>2 and 5 or 0 end},
    {name='missing center',kind='magic',radius=20,angle=360,ground=function() return nil end},
    {name='small cone',kind='sight',radius=1,angle=20,ground=function() return 0 end},
    {name='largest circle',kind='magic',radius=100,angle=360,ground=function(x,h,z) return .02*x end},
}
local function compare(label,s,field,floor)
    nf,nl=0,0
    terrain.geometry(s,o.lift,triangle,line,floor,o.terrain_spacing)
    local result=assert(native.build(s,o,field,fc,lc),native.status())
    ok(label..' vertex counts',tonumber(result.nf)==nf and tonumber(result.nl)==nl)
    for _,pair in ipairs({{fills,result.fills,nf},{lines,result.lines,nl}}) do
        for i=0,pair[3]-1 do
            local a,b=pair[1][i],pair[2][i]
            assert(math.abs(a.x-b.x)<.0001 and math.abs(a.y-b.y)<.0001 and math.abs(a.z-b.z)<.0001 and a.color==b.color,
                label..' mismatch at vertex '..i)
        end
    end
    ok(label..' vertex positions/colors',true)
end
for _,case in ipairs(cases) do
    local now=0
    local cache=terrain.cache(case.ground,function() return now end)
    local surfaces=terrain.surface(cache)
    local s={index=1,kind=case.kind,radius=case.radius,angle=case.angle,x=.23,y=-.47,z=0,yaw=.72}
    for frame=1,24 do
        now=now+.05; cache.begin(192)
        if frame>12 then s.x=s.x+.11; s.y=s.y-.07; s.yaw=s.yaw+.05 end
        local fields,_,native_fields=surfaces.prepare({s},o.terrain_spacing)
        if frame%8==0 then collectgarbage('collect'); collectgarbage('collect') end
        compare(case.name..' frame '..frame,s,native_fields[s],fields[s])
        if frame==24 and case.name=='flat sound' then
            o.fill=0
            local outline=assert(native.build(s,o,native_fields[s],fc,lc))
            ok('native outline-only opacity preserves border',outline.nf==0 and outline.nl>0)
            o.fill,o.outline=.2,0
            local fill=assert(native.build(s,o,native_fields[s],fc,lc))
            ok('native fill-only opacity preserves fill',fill.nf>0 and fill.nl==0)
            o.outline=.7
        end
    end
end
-- The exported ABI rejects invalid dimensions/parameters before indexing buffers.
local dll=ffi.load(SWAGGRO_PLUGIN.dll)
local ctx=dll.sg_create(); assert(ctx~=nil)
local shape,field,out=ffi.new('SGShape[1]'),ffi.new('SGField[1]'),ffi.new('SGResult[1]')
ok('invalid input returns error with empty output',dll.sg_build(ctx,shape,field,out)<0 and out[0].nf==0 and out[0].nl==0)
dll.sg_destroy(ctx); native.clear()
print(('Swaggro native: %d differential/ABI checks passed'):format(passed))
