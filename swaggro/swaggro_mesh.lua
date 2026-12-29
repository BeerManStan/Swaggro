-- CPU vertex cache. No Direct3D resources or game-memory access.
local ffi=require('ffi')
local core=require('swaggro_core')
local terrain=require('swaggro_terrain')
local profile=require('swaggro_profile')
local native=require('swaggro_native')
ffi.cdef[[typedef struct { float x, y, z; uint32_t color; } swaggro_vertex;]]
local M={}
local stride=ffi.sizeof('swaggro_vertex')
function M.new(limit)
    limit=limit or 524288 -- At most 8 MiB of retained vertices, plus scratch.
    local entries,used,frame,builds,hits={},0,0,0,0
    local fills,lines=ffi.new('swaggro_vertex[?]',4096),ffi.new('swaggro_vertex[?]',512)
    local fill_capacity,line_capacity=4096,512
    local function capacity(n)
        local size=32
        while size<n do size=size*2 end
        return size
    end
    local function grow(buffer,old,n)
        local size=capacity(n)
        assert(size<=262144,'Swaggro mesh limit exceeded.')
        local next_buffer=ffi.new('swaggro_vertex[?]',size)
        ffi.copy(next_buffer,buffer,old*stride)
        return next_buffer,size
    end
    local result={}
    function result.clear() entries,used,frame,builds,hits={},0,0,0,0 end
    function result.begin() frame=frame+1 end
    function result.finish()
        for id,e in pairs(entries) do if e.frame~=frame then
            used=used-e.fc-e.lc; entries[id]=nil
        end end
    end
    function result.stats() return { builds=builds,hits=hits,bytes=used*stride } end
    function result.get(i,s,o,floor,version,native_field)
        local id=(s.index or i)..':'..s.kind
        local e=entries[id]
        local yaw=s.kind=='sight' and s.yaw or 0
        local rgb=s.color[1]*65536+s.color[2]*256+s.color[3]
        local fa,la=s.fill or o.fill,s.outline or o.outline
        local fc,lc=math.floor(fa*255)*16777216+rgb,math.floor(la*255)*16777216+rgb
        local use_native=floor and native_field~=nil and not o.profile_lua and native.available() or false
        if e and (not floor or version~=nil) and e.x==s.x and e.y==s.y and e.z==s.z and
            e.yaw==yaw and e.radius==s.radius and e.angle==s.angle and e.lift==o.lift and
            e.spacing==o.terrain_spacing and e.floor==floor and e.version==version and
            e.fill_color==fc and e.line_color==lc and e.native==use_native then
            e.frame=frame; hits=hits+1; profile.count('mesh_reuses'); return e
        end
        builds=builds+1
        profile.count('mesh_builds')
        local nf,nl=0,0
        local function vertex(buffer,n,x,y,z,color)
            local v=buffer[n]; v.x,v.y,v.z,v.color=x,y,z,color
        end
        local function triangle(ax,ay,az,bx,by,bz,cx,cy,cz)
            if fa==0 then return end
            if nf+3>fill_capacity then fills,fill_capacity=grow(fills,fill_capacity,nf+3) end
            vertex(fills,nf,ax,ay,az,fc); vertex(fills,nf+1,bx,by,bz,fc); vertex(fills,nf+2,cx,cy,cz,fc)
            nf=nf+3
        end
        local function line(ax,ay,az,bx,by,bz)
            if la==0 then return end
            if nl+2>line_capacity then lines,line_capacity=grow(lines,line_capacity,nl+2) end
            vertex(lines,nl,ax,ay,az,lc); vertex(lines,nl+1,bx,by,bz,lc); nl=nl+2
        end
        local generated=use_native and native.build(s,o,native_field,fc,lc)
        local source_fills,source_lines
        if generated then
            nf,nl=tonumber(generated.nf),tonumber(generated.nl)
            source_fills,source_lines=generated.fills,generated.lines
        else
            if floor then terrain.geometry(s,o.lift,triangle,line,floor,o.terrain_spacing)
            else core.geometry(s,o.lift,triangle,line) end
            source_fills,source_lines=fills,lines
        end
        local old_size=e and e.fc+e.lc or 0
        -- Round retained meshes in small blocks. Power-of-two allocation here
        -- wastes most of the 8 MiB budget on the larger magic-detection circles.
        local new_fc=math.max(e and e.fc or 0,32,math.ceil(nf/512)*512)
        local new_lc=math.max(e and e.lc or 0,32,math.ceil(nl/512)*512)
        if used-old_size+new_fc+new_lc>limit then
            entries[id]=nil; used=used-old_size
            -- Consumed synchronously before the next get; never retained.
            return {fills=source_fills,lines=source_lines,nf=nf,nl=nl}
        end
        e=e or {}
        if new_fc~=e.fc then e.fills=ffi.new('swaggro_vertex[?]',new_fc) end
        if new_lc~=e.lc then e.lines=ffi.new('swaggro_vertex[?]',new_lc) end
        if nf>0 then ffi.copy(e.fills,source_fills,nf*stride) end
        if nl>0 then ffi.copy(e.lines,source_lines,nl*stride) end
        used=used-old_size+new_fc+new_lc
        e.fc,e.lc,e.nf,e.nl,e.frame=new_fc,new_lc,nf,nl,frame
        e.x,e.y,e.z,e.yaw,e.radius,e.angle=s.x,s.y,s.z,yaw,s.radius,s.angle
        e.lift,e.spacing,e.floor,e.version=o.lift,o.terrain_spacing,floor,version
        e.fill_color,e.line_color=fc,lc
        e.native=use_native
        entries[id]=e
        return e
    end
    return result
end
return M
