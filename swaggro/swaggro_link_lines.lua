-- Camera-facing ribbons in the existing depth-tested world triangle batch.
-- The prediction cache owns membership. Movement only updates the endpoints.
local ffi=require('ffi')
local core=require('swaggro_core')
local links=require('swaggro_links')
local profile=require('swaggro_profile')
require('swaggro_mesh') -- shared swaggro_vertex declaration
local M={}

-- Keep each spark's start time across 10 Hz updates and distance reordering.
-- Dropping the target or disabling the feature drops all animation state.
function M.track(previous,report,now)
    if not report or #report.items==0 then return end
    if previous and previous.report==report then return previous end
    local starts={}
    local keep=previous and previous.report.id==report.id and previous.report.index==report.index
    for _,item in ipairs(report.items) do
        local since=keep and previous.starts[item.id]
        starts[item.id]=since and since<=now and since or now
    end
    return {report=report,starts=starts}
end

local steps,sides=32,16
local offsets={-4.5,-1.4,0,1.4,4.5}
local vertices,strip
local function set(v,x,y,z,color)
    v.x,v.y,v.z,v.color=x,y,z,color
end
local function palette(color,alpha)
    local r,g,b=core.clamp(color[1],1,0,1),core.clamp(color[2],.58,0,1),core.clamp(color[3],.16,0,1)
    local function byte(v) return math.floor(v*255+.5) end
    local function tint(white,a)
        return byte(a*alpha)*16777216 + byte(r+(1-r)*white)*65536 +
            byte(g+(1-g)*white)*256 + byte(b+(1-b)*white)
    end
    local edge,glow=tint(0,0),tint(0,.7)
    return {edge,glow,tint(.78,1),glow,edge,tint(.96,1)}
end

-- A short, one-shot glint travels from the selected monster to a new helper.
-- Keep the whole line readable even on the first frame.
local function spark(n,x,y,z,r,v,c)
    local px,py,pz=x+r*v._11,y+r*v._21,z+r*v._31
    for i=1,sides do
        local a=i*2*math.pi/sides
        local u,w=r*math.cos(a),r*math.sin(a)
        local qx,qy,qz=x+u*v._11+w*v._12,y+u*v._21+w*v._22,z+u*v._31+w*v._32
        set(vertices[n],x,y,z,c[6])
        set(vertices[n+1],px,py,pz,c[1])
        set(vertices[n+2],qx,qy,qz,c[1])
        n=n+3
        px,py,pz=qx,qy,qz
    end
    return n
end

local function arc(ax,ay,az,bx,by,bz,v,p,pixel,c,age)
    local dx,dy,dz=bx-ax,by-ay,bz-az
    local distance=math.sqrt(dx*dx+dy*dy+dz*dz)
    if distance<.01 or not core.finite(distance) then return 0 end
    -- Negative world Y is up. A small sideways bend keeps arcs legible
    -- from above, and scales down for pairs standing close together.
    local rise=math.min(1.8,.32+distance*.14)
    local bow=math.min(.055,.42/distance)
    local hx,hy,hz=-dz*bow,-rise,dx*bow
    local n,prev,row=0,5,0
    local nx,ny=0,1
    local visible=false
    for i=0,steps do
        local t=i/steps
        local f,d=4*t*(1-t),4-8*t
        local x,y,z=ax+t*dx+f*hx,ay+t*dy+f*hy,az+t*dz+f*hz
        local u=x*v._11+y*v._21+z*v._31+v._41
        local w=x*v._12+y*v._22+z*v._32+v._42
        local depth=(x*v._13+y*v._23+z*v._33+v._43)*p._34+p._44
        if not core.finite(depth) or not core.finite(u) or not core.finite(w) then return 0 end
        if depth>0 then visible=true end
        -- Differentiate the projected curve without dividing by depth near
        -- the camera. Let Direct3D clip the actual triangles at the near plane.
        local tx,ty,tz=dx+d*hx,dy+d*hy,dz+d*hz
        local dd=(tx*v._13+ty*v._23+tz*v._33)*p._34
        local du=(tx*v._11+ty*v._21+tz*v._31)*depth-u*dd
        local dw=(tx*v._12+ty*v._22+tz*v._32)*depth-w*dd
        local len=math.sqrt(du*du+dw*dw)
        if len>1e-7 then
            if -dw*nx+du*ny<0 then len=-len end
            nx,ny=-dw/len,du/len
        end
        local size=math.max(depth,0)*pixel
        local rx,ry,rz=(nx*v._11+ny*v._12)*size,(nx*v._21+ny*v._22)*size,(nx*v._31+ny*v._32)*size
        for j=1,5 do
            local offset=offsets[j]
            set(strip[row+j-1],x+offset*rx,y+offset*ry,z+offset*rz,c[j])
        end
        if i>0 then
            for j=0,3 do
                local a,b=prev+j,row+j
                vertices[n],vertices[n+1],vertices[n+2]=strip[a],strip[b],strip[b+1]
                vertices[n+3],vertices[n+4],vertices[n+5]=strip[a],strip[b+1],strip[a+1]
                n=n+6
            end
        end
        prev,row=row,prev
    end
    if not visible then return 0 end
    if age>=0 and age<480 then
        local t=age/480
        local f=4*t*(1-t)
        local x,y,z=ax+t*dx+f*hx,ay+t*dy+f*hy,az+t*dz+f*hz
        local depth=(x*v._13+y*v._23+z*v._33+v._43)*p._34+p._44
        if depth>0 then n=spark(n,x,y,z,depth*pixel*8*f,v,c) end
    end
    return n
end

function M.emit(frame,append)
    local report,entity=frame.state.report,frame.entity
    local v,p=frame.camera.view[0],frame.camera.projection[0]
    if not core.finite(p._22) or math.abs(p._22)<.001 then return end
    if entity:GetServerId(report.index)~=report.id then return end
    local x,y,z=links.position(entity,report.index)
    if not x then return end
    local started=profile.begin()
    if not vertices then
        -- One scratch arc. Both batch paths copy it before the next helper.
        vertices=ffi.new('swaggro_vertex[?]',steps*24+sides*3)
        strip=ffi.new('swaggro_vertex[10]')
    end
    local c=palette(frame.color,frame.opacity)
    -- Scale with the final picture, independent of internal supersampling.
    local pixel=2/(1440*math.abs(p._22))
    for _,item in ipairs(report.items) do
        local bx,by,bz=links.helper_position(entity,item)
        if bx then
            local count=arc(x,z-.85,y,bx,bz-.85,by,v,p,pixel,c,frame.now-frame.state.starts[item.id])
            if count>0 then
                append(vertices,count,true)
                profile.count('link_arcs')
            end
        end
    end
    profile.finish('link_lines',started)
end
return M
