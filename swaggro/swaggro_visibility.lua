-- Conservative camera rejection, before any terrain sampling or mesh work.
-- Mesh vertices (including clipped terrain edges) lie within the detection
-- sphere, translated upward by lift. Use that entire sphere for cones too.
local finite = require('swaggro_core').finite
local M = {}
local fields = { '_11','_12','_13','_14', '_21','_22','_23','_24',
    '_31','_32','_33','_34', '_41','_42','_43','_44' }
function M.frustum(view, projection)
    if not view or not projection then return end
    local v,p,c = {},{},{}
    for i,k in ipairs(fields) do
        v[i],p[i] = tonumber(view[k]),tonumber(projection[k])
        if not finite(v[i]) or not finite(p[i]) then return end
    end
    -- D3D row vectors: world * view * projection; clip inequalities are
    -- -w <= x,y <= w and 0 <= z <= w. A 12% guard band prewarms edge shapes.
    for row=0,3 do for col=1,4 do
        local n=0
        for k=1,4 do n=n+v[row*4+k]*p[(k-1)*4+col] end
        c[row*4+col]=n
    end end
    local planes={}
    for _,spec in ipairs({{1,1,1.12},{1,-1,1.12},{2,1,1.12},{2,-1,1.12},{3,1,0},{3,-1,1}}) do
        local a={}
        for row=0,3 do a[row+1]=spec[3]*c[row*4+4]+spec[2]*c[row*4+spec[1]] end
        local length=math.sqrt(a[1]^2+a[2]^2+a[3]^2)
        -- Unknown/degenerate camera: keep every shape instead of hiding one.
        if not finite(length) or length<1e-10 or not finite(a[4]) then return end
        for i=1,4 do a[i]=a[i]/length end
        planes[#planes+1]=a
    end
    return planes
end
function M.visible(s, planes, lift)
    if not planes then return true end
    if not finite(s.x) or not finite(s.y) or not finite(s.z) or not finite(s.radius)
        or s.radius<0 or not finite(lift) then return true end
    -- An extra two yalms protect against float rounding and start preparation
    -- before the complete shape reaches the edge. This never shrinks geometry.
    local radius=s.radius+2
    for _,p in ipairs(planes) do
        if p[1]*s.x+p[2]*(s.z-lift)+p[3]*s.y+p[4] < -radius then return false end
    end
    return true
end
function M.filter(shapes, view, projection, lift)
    local planes=M.frustum(view,projection)
    if not planes then return shapes end
    local result={}
    for _,s in ipairs(shapes) do if M.visible(s,planes,lift) then result[#result+1]=s end end
    return result
end
return M
