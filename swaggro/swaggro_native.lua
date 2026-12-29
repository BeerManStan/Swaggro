-- Native mesh functions receive only owned height and vertex data.
local ffi=require('ffi')
local profile=require('swaggro_profile')
ffi.cdef[[
#pragma pack(push, 8)
typedef struct { float x,y,z; uint32_t color; } SGVertex;
typedef struct { double y,stamp; uint32_t state,pad; } SGNode;
typedef struct { const SGNode* nodes; int32_t x0,z0; uint32_t width,height; double step; } SGGrid;
typedef struct { SGGrid coarse,fine; double px,pz,py,gx,gz,now; } SGField;
typedef struct { double x,y,z,yaw,radius,angle,lift,spacing;
    uint32_t circle,fill_color,line_color,flags; } SGShape;
typedef struct { const SGVertex *fills,*lines; const uint32_t* requests; uint32_t nf,nl,nr; } SGResult;
#pragma pack(pop)
uint32_t __cdecl sg_layout(uint32_t id);
void* __cdecl sg_create(void);
void __cdecl sg_destroy(void* context);
int __cdecl sg_build(void* context,const SGShape* shape,const SGField* field,SGResult* result);
]]
local M={}
local dll,context,attempted,reason=nil,nil,false,'Not loaded.'
local input,output=ffi.new('SGShape[1]'),ffi.new('SGResult[1]')
local function load_library()
    attempted=true
    local arch=ffi.abi('64bit') and 'x86_64' or 'x86'
    local ok,library=pcall(ffi.load,SWAGGRO_PLUGIN.dll)
    if not ok then reason='Lua fallback: native DLL unavailable.'; return false end
    local valid,err=pcall(function()
        assert(library.sg_layout(0)==1,'ABI version mismatch')
        for i,t in ipairs({'SGVertex','SGNode','SGGrid','SGField','SGShape','SGResult'}) do
            assert(library.sg_layout(i)==ffi.sizeof(t),'ABI size mismatch: '..t)
        end
        for i,item in ipairs({{'SGGrid','step'},{'SGField','now'},{'SGResult','nf'}}) do
            assert(library.sg_layout(i+6)==ffi.offsetof(item[1],item[2]),'ABI offset mismatch')
        end
    end)
    if not valid then reason='Lua fallback: '..tostring(err); return false end
    dll,reason=library,'Native terrain mesh ('..arch..', ABI 1).'
    return true
end
-- Keep closures/pcall setup off the per-mesh fast path. LuaJIT cannot compile
-- the UCLO instruction on its early return even after loading has completed.
function M.available()
    if not attempted then load_library() end
    return dll~=nil
end
function M.status() M.available(); return reason end
function M.clear()
    if context then ffi.gc(context,nil); dll.sg_destroy(context); context=nil end
end
local function set_node(node,y,state,stamp)
    node.y,node.stamp,node.state=y or 0,stamp or 0,state=='ready' and 2 or state=='missing' and 3 or 1
end
local function snapshot(field)
    local f=field.native
    local snap=field.native_snapshot
    if not snap then
        profile.count('native_grids_created')
        snap={data=ffi.new('SGField[1]')}
        local data=snap.data[0]
        data.px,data.pz,data.py=field.x,field.y,f.predict(field.x,field.y)
        data.gx,data.gz=f.gx,f.gz
        local coarse=data.coarse
        coarse.x0,coarse.z0,coarse.width,coarse.height,coarse.step=f.lowx,f.lowz,f.highx-f.lowx+1,f.highz-f.lowz+1,f.step
        snap.coarse=ffi.new('SGNode[?]',coarse.width*coarse.height); coarse.nodes=snap.coarse
        for iz=f.lowz,f.highz do for ix=f.lowx,f.highx do
            set_node(snap.coarse[(iz-f.lowz)*coarse.width+ix-f.lowx],f.get_coarse(ix,iz))
        end end
        local fine=data.fine
        fine.x0=math.floor((field.x-field.radius-f.step*.5)/f.fine)-1
        fine.z0=math.floor((field.y-field.radius-f.step*.5)/f.fine)-1
        fine.width=math.ceil((field.x+field.radius+f.step*.5)/f.fine)+2-fine.x0
        fine.height=math.ceil((field.y+field.radius+f.step*.5)/f.fine)+2-fine.z0
        fine.step=f.fine
        assert(fine.width<=128 and fine.height<=128,'Native height grid limit')
        snap.fine=ffi.new('SGNode[?]',fine.width*fine.height); fine.nodes=snap.fine
        snap.revision=field.revision
        field.native_snapshot=snap
    end
    if snap.revision~=field.revision then
        ffi.fill(snap.fine,ffi.sizeof(snap.fine)); snap.revision=field.revision
        profile.count('native_grid_resets')
    end
    if field.take_dirty then
        local dirty=field.take_dirty()
        if dirty then
            local grid=snap.data[0].fine
            local width,height,x0,z0=tonumber(grid.width),tonumber(grid.height),tonumber(grid.x0),tonumber(grid.z0)
            for _,point in ipairs(dirty) do
                local ix,iz=point[1]-x0,point[2]-z0
                if ix>=0 and iz>=0 and ix<width and iz<height then
                    snap.fine[iz*width+ix].state=0
                end
            end
        end
    end
    snap.data[0].now=field.frame_time
    return snap
end
local function build_legacy(s,o,field,fc,lc)
    if not context then
        context=dll.sg_create()
        assert(context~=nil,'Native mesh allocation failed')
        -- Capture the library owner along with its function pointer.
        local library=dll
        context=ffi.gc(context,function(p) library.sg_destroy(p) end)
    end
    local prepare_time=profile.begin()
    local snap=snapshot(field)
    profile.finish('native_snapshot',prepare_time)
    local shape=input[0]
    shape.x,shape.y,shape.z,shape.yaw=s.x,s.y,s.z,s.yaw or 0
    shape.radius,shape.angle,shape.lift,shape.spacing=s.radius,s.angle,o.lift,o.terrain_spacing or 1.25
    shape.circle=s.kind=='sight' and 0 or 1
    shape.fill_color,shape.line_color=fc,lc
    shape.flags=((s.fill or o.fill)>0 and 1 or 0)+((s.outline or o.outline)>0 and 2 or 0)
    profile.finish('native_prepare',prepare_time)
    -- The first pass requests just the fine-grid corners touched by this mesh.
    -- Lua fills those owned nodes in bulk; the second native pass emits vertices.
    -- Confirmed misses may shorten rays, so the first request set is a superset.
    for _=1,3 do
        local native_time=profile.begin()
        local result=dll.sg_build(context,input,snap.data,output)
        profile.finish('native_build',native_time); profile.count('native_passes')
        assert(result==0,'Native mesh build failed')
        if output[0].nr==0 then return output[0] end
        profile.count('native_nodes_requested',tonumber(output[0].nr))
        local grid=snap.data[0].fine
        prepare_time=profile.begin()
        local width=tonumber(grid.width)
        for i=0,tonumber(output[0].nr)-1 do
            local index=tonumber(output[0].requests[i])
            local ix,iz=tonumber(grid.x0)+index%width,tonumber(grid.z0)+math.floor(index/width)
            set_node(snap.fine[index],field.native.get_detail(ix,iz))
        end
        profile.finish('native_detail',prepare_time)
        profile.finish('native_prepare',prepare_time)
    end
    error('Native height requests did not settle')
end
local function create_context()
    local allocated=dll.sg_create()
    assert(allocated~=nil,'Native mesh allocation failed')
    local library=dll
    context=ffi.gc(allocated,function(p) library.sg_destroy(p) end)
end
-- This function contains no setup closures. In particular, a GC-finalizer
-- closure inside this body makes the common return untraceable by LuaJIT.
local function build(s,o,field,fc,lc)
    if not context then create_context() end
    local prepare_time=profile.begin()
    local snap=snapshot(field)
    profile.finish('native_snapshot',prepare_time)
    local shape=input[0]
    shape.x,shape.y,shape.z,shape.yaw=s.x,s.y,s.z,s.yaw or 0
    shape.radius,shape.angle,shape.lift,shape.spacing=s.radius,s.angle,o.lift,o.terrain_spacing or 1.25
    shape.circle=s.kind=='sight' and 0 or 1
    shape.fill_color,shape.line_color=fc,lc
    shape.flags=((s.fill or o.fill)>0 and 1 or 0)+((s.outline or o.outline)>0 and 2 or 0)
    profile.finish('native_prepare',prepare_time)
    local data=snap.data
    local grid=data[0].fine
    local width,x0,z0=tonumber(grid.width),tonumber(grid.x0),tonumber(grid.z0)
    local nodes,detail=snap.fine,field.native.get_detail
    for _=1,3 do
        local native_time=profile.begin()
        local result=dll.sg_build(context,input,data,output)
        profile.finish('native_build',native_time); profile.count('native_passes')
        assert(result==0,'Native mesh build failed')
        local nr=tonumber(output[0].nr)
        if nr==0 then return output[0] end
        profile.count('native_nodes_requested',nr)
        local requests=output[0].requests
        prepare_time=profile.begin()
        for i=0,nr-1 do
            local index=tonumber(requests[i])
            local ix,iz=x0+index%width,z0+math.floor(index/width)
            -- Resolve Lua heights before taking a temporary FFI node reference.
            -- No cdata reference needs to survive an interpreted height lookup.
            local y,state,stamp=detail(ix,iz,true)
            set_node(nodes[index],y,state,stamp)
        end
        profile.finish('native_detail',prepare_time)
        profile.finish('native_prepare',prepare_time)
    end
    error('Native height requests did not settle')
end
function M.build(s,o,field,fc,lc)
    if not field or not field.native or not M.available() then return end
    local ok,result=pcall(o.profile_legacy_prepare and build_legacy or build,s,o,field,fc,lc)
    if ok then return result end
    M.clear(); dll=nil; reason='Lua fallback: '..tostring(result)
    profile.metadata('native_fallback',reason)
end
return M
