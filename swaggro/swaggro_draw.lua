-- Native submission queue. Geometry stays owned by Lua until native cancel
-- returns; no plugin-event or FFI-to-Lua callback participates in drawing.
local ffi=require('ffi')
ffi.cdef[[
typedef struct { uint32_t type,count; const void* vertices; uint32_t stride; } SDBatch;
typedef struct { uint32_t X,Y,Width,Height; float MinZ,MaxZ; } SDViewport;
typedef struct { void *device,*target,*depth,*screen; float view[16],projection[16];
    SDViewport viewport; const SDBatch* batches; uint32_t count,token,flags; } SDFrame;
typedef struct { uint32_t token,status,checks,draws,error; int32_t hr; } SDResult;
uint32_t __cdecl sd_layout(uint32_t);
uint32_t __cdecl sd_ready(void);
uint32_t __cdecl sd_queue(const SDFrame*);
void __cdecl sd_cancel(uint32_t);
void __cdecl sd_result(SDResult*);
]]
local M={}
local library,attempted,serial,held=nil,false,0,nil
local output=ffi.new('SDResult[1]')
local function load()
    attempted=true
    local ok,dll=pcall(ffi.load,SWAGGRO_PLUGIN.dll)
    if not ok then return end
    local valid=pcall(function()
        assert(dll.sd_layout(0)==1)
        assert(dll.sd_layout(1)==ffi.sizeof('SDBatch'))
        assert(dll.sd_layout(2)==ffi.sizeof('SDFrame'))
        assert(dll.sd_layout(3)==ffi.sizeof('SDResult'))
        assert(dll.sd_layout(4)==ffi.offsetof('SDFrame','batches'))
    end)
    if valid then library=dll end
end
function M.available()
    if not attempted then load() end
    return library~=nil and library.sd_ready()==1
end
function M.status()
    if M.available() then return 'Native synchronous renderer ready.' end
    return 'Native renderer unavailable.'
end
function M.cancel()
    if held then
        -- Do not drop any borrowed arrays before the native queue is cleared.
        library.sd_cancel(held.token)
        held=nil
    end
end
function M.queue(camera,geometry,flags)
    M.cancel()
    if not M.available() or #geometry.batches>2048 then return false end
    serial=serial%4294967295+1
    local owner={token=serial,geometry=geometry,camera=camera,
        frame=ffi.new('SDFrame[1]'),batches=ffi.new('SDBatch[?]',math.max(1,#geometry.batches))}
    local f=owner.frame[0]
    f.device,f.target,f.depth,f.screen=camera.device,camera.target,camera.depth,camera.backbuffer
    ffi.copy(f.view,camera.view,64); ffi.copy(f.projection,camera.projection,64)
    ffi.copy(ffi.cast('uint8_t*',owner.frame)+ffi.offsetof('SDFrame','viewport'),camera.viewport,24)
    f.batches,f.count,f.token,f.flags=owner.batches,#geometry.batches,serial,flags or 0
    for i,b in ipairs(geometry.batches) do
        local dest=owner.batches[i-1]
        dest.type,dest.count,dest.vertices,dest.stride=b.kind,b.count,b.vertices,16
    end
    if library.sd_queue(owner.frame)~=1 then return false end
    held=owner -- All frame/vertex owners survive GC and native draw callbacks.
    return true
end
function M.result()
    if not held then return end
    library.sd_result(output)
    local r=output[0]
    if r.token~=held.token then return {status=4,checks=0,draws=0,drawn=0} end
    return {status=tonumber(r.status),checks=tonumber(r.checks),draws=tonumber(r.draws),
        error=tonumber(r.error),hr=tonumber(r.hr),drawn=held.geometry.drawn}
end
return M
