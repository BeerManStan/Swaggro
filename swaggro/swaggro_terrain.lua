-- Host-independent bounded floor cache and terrain mesh generation.
local M = {}
local profile=require('swaggro_profile')
function M.cache(query, clock, limit)
    clock, limit = clock or os.clock, limit or 32768
    local entries, slots, cursor, count = {}, {}, 1, 0
    local columns,legacy = {},false
    local changes = {}
    local used, hits, pending, failed, elapsed, budget = 0, 0, 0, 0, 0, 192
    local result = {}
    function result.clear()
        entries, slots, cursor, count = {}, {}, 1, 0
        columns={}
        changes = {}
    end
    function result.begin(max_queries)
        used, hits, pending, failed, elapsed, budget = 0, 0, 0, 0, 0, max_queries or 192
        changes = {}
    end
    function result.legacy(value) legacy=value==true end
    local function address(x, expect, z)
        local qx, qz = math.floor(x * 1000 + 0.5), math.floor(z * 1000 + 0.5)
        return qx,qz,math.floor(expect / 2 + 0.5)
    end
    local function lookup(qx,qz,band,expect,now)
        local prefix,row
        if legacy then prefix=qx..':'..qz..':'
        else local column=columns[qx]; row=column and column[qz] end
        local exact=legacy and entries[prefix..band] or row and row[band]
        local best,difference=nil,math.huge
        -- Reuse a nearby layer across height-band boundaries on slopes, but do
        -- not borrow a distant floor just because its X/Z coordinates match.
        for i=band-1,band+1 do
            local e=legacy and entries[prefix..i] or row and row[i]
            if e and e.y and now-e.time < 30 then
                local delta = math.abs(e.y-expect)
                if delta<=6 and (i==band or delta<=2) and delta<difference then best,difference=e,delta end
            end
        end
        if best then return best.y, 'ready', best.time end
        if exact and not exact.y and now-exact.time<1 then return nil,'missing',exact.time end
        return nil,'pending'
    end
    function result.peek(x, expect, z)
        local qx,qz,band=address(x,expect,z)
        return lookup(qx,qz,band,expect,clock())
    end
    function result.at(x, expect, z)
        local qx,qz,band=address(x,expect,z)
        local now=clock()
        local value,status,stamp=lookup(qx,qz,band,expect,now)
        if status~='pending' then
            hits = hits + 1
            return value,status,stamp
        end
        -- A budget miss is NOT cached: it will be retried on the next frame.
        -- Charge native sampling time, not mesh-building/rendering time.
        if used >= budget or elapsed >= 0.002 then pending = pending + 1; return nil,'pending' end
        used = used + 1
        local y = query(qx/1000, expect, qz/1000)
        elapsed = elapsed + math.max(0,clock()-now)
        if type(y) ~= 'number' or y ~= y or math.abs(y - expect) > 6 then y = nil end
        if not y then failed = failed + 1 end
        local key=qx..':'..qz..':'..band
        if not entries[key] then
            if slots[cursor] then
                local old=entries[slots[cursor]]
                local column=columns[old.qx]
                local row=column[old.qz]
                row[old.band]=nil
                if not next(row) then column[old.qz]=nil end
                if not next(column) then columns[old.qx]=nil end
                entries[slots[cursor]]=nil
            else count=count+1 end
            slots[cursor], cursor = key, cursor % limit + 1
        end
        -- Both indexes share entries and eviction. The string index is used
        -- only by the comparison mode; normal reads allocate no key strings.
        local entry=entries[key] or {qx=qx,qz=qz,band=band}
        entry.y,entry.time=y or false,now
        entries[key]=entry
        local column=columns[qx]
        if not column then column={}; columns[qx]=column end
        local row=column[qz]
        if not row then row={}; column[qz]=row end
        row[band]=entry
        changes[#changes+1]={x=qx/1000,z=qz/1000}
        return y,y and 'ready' or 'missing',now
    end
    function result.time() return clock() end
    function result.exhausted() return used >= budget or elapsed >= 0.002 end
    function result.changes() return changes end
    function result.stats() return { queries = used, hits = hits, pending = pending, failed = failed, cached = count } end
    return result
end

-- A world-aligned coarse height field is available immediately; finer samples
-- are queued independently of the moving/rotating mesh. Deferred work must not
-- masquerade as a hole in the ground. Actual failed collision queries still do.
function M.surface(cache)
    local requests, queued, head, tail = {}, {}, 1, 0
    local saved = {}
    local result = {}
    function result.clear() requests,queued,saved,head,tail={},{},{},1,0 end
    local function enqueue(x,y,z)
        local id=('%0.3f:%0.3f:%d'):format(x,z,math.floor(y/2+.5))
        if not queued[id] and tail-head+1<32768 then
            tail=tail+1
            queued[id]=true; requests[tail]={x=x,y=y,z=z,id=id}
        end
    end
    local function plane(points, fallback)
        local a=points[1]
        if not a then return function() return fallback end,0,0 end
        for i=2,#points do for j=i+1,#points do
            local b,c=points[i],points[j]
            local bx,bz,cx,cz=b.x-a.x,b.z-a.z,c.x-a.x,c.z-a.z
            local determinant=bx*cz-cx*bz
            if math.abs(determinant)>.0001 then
                local gx=((b.y-a.y)*cz-(c.y-a.y)*bz)/determinant
                local gz=(bx*(c.y-a.y)-cx*(b.y-a.y))/determinant
                if math.abs(gx)<=1.5 and math.abs(gz)<=1.5 then
                    return function(x,z) return a.y+(x-a.x)*gx+(z-a.z)*gz end,gx,gz
                end
            end
        end end
        return function() return a.y end,0,0
    end
    local function gap(a,b,limit) return a and b and math.abs(a-b)>limit end
    local function cell(x,z,step,get)
        local ix,iz=math.floor(x/step),math.floor(z/step)
        local u,v=x/step-ix,z/step-iz
        local wa,wb,wc,wd=(1-u)*(1-v),u*(1-v),(1-u)*v,u*v
        local a,sa,ta=get(ix,iz)
        local b,sb,tb=get(ix+1,iz)
        local c,sc,tc=get(ix,iz+1)
        local d,sd,td=get(ix+1,iz+1)
        -- A corner with zero weight cannot remove a point on the other edge.
        if (wa>1e-8 and sa=='missing') or (wb>1e-8 and sb=='missing') or
            (wc>1e-8 and sc=='missing') or (wd>1e-8 and sd=='missing') then return nil,'missing' end
        if (wa>1e-8 and sa~='ready') or (wb>1e-8 and sb~='ready') or
            (wc>1e-8 and sc~='ready') or (wd>1e-8 and sd~='ready') then return nil,'pending' end
        -- Never interpolate over a known cliff / different floor.
        local limit=1+step*1.5
        if gap(a,b,limit) or gap(a,c,limit) or gap(b,d,limit) or gap(c,d,limit) then return nil,'missing' end
        return (a or 0)*wa+(b or 0)*wb+(c or 0)*wc+(d or 0)*wd,'ready',math.max(ta or 0,tb or 0,tc or 0,td or 0)
    end
    local function field(s,spacing,legacy,previous,recycle)
        -- The coarse step is a power-of-two multiple of the detail grid. Its
        -- full circular footprint also covers future turns of a sight cone.
        local fine=math.max(spacing,s.radius/24)
        local step=fine
        while step<s.radius/3 do step=step*2 end
        local seeds={}
        local fx,fz=math.floor(s.x/fine),math.floor(s.y/fine)
        local hint=s.z
        for _,p in ipairs({{fx,fz},{fx+1,fz},{fx,fz+1},{fx+1,fz+1}}) do
            local x,z=p[1]*fine,p[2]*fine
            local y=cache.at(x,hint,z)
            if y then seeds[#seeds+1]={x=x,y=y,z=z}; hint=y end
        end
        local predict,gx,gz=plane(seeds,s.z)
        local nodes,ordered={},{}
        local function node(grid,ix,iz)
            local column=grid[ix]
            return column and column[iz]
        end
        -- One extra cell of ground around the radius is shared by moving mobs.
        local lowx,highx=math.floor((s.x-s.radius)/step)-1,math.ceil((s.x+s.radius)/step)+1
        local lowz,highz=math.floor((s.y-s.radius)/step)-1,math.ceil((s.y+s.radius)/step)+1
        for ix=lowx,highx do for iz=lowz,highz do
            local x,z=ix*step,iz*step
            ordered[#ordered+1]={ix=ix,iz=iz,x=x,z=z,d=(x-s.x)^2+(z-s.y)^2}
        end end
        table.sort(ordered,function(a,b)
            if a.d==b.d then if a.ix==b.ix then return a.iz<b.iz end; return a.ix<b.ix end
            return a.d<b.d
        end)
        local deferred,missing=false,false
        for _,p in ipairs(ordered) do
            hint=predict(p.x,p.z)
            -- Carry the local sampled floor outward, retaining the seed slope.
            for _,offset in ipairs({{-1,0},{1,0},{0,-1},{0,1}}) do
                local neighbor=node(nodes,p.ix+offset[1],p.iz+offset[2])
                if neighbor and neighbor.status=='ready' then
                    hint=neighbor.y-offset[1]*step*gx-offset[2]*step*gz; break
                end
            end
            local y,status,stamp=cache.at(p.x,hint,p.z)
            deferred=deferred or status=='pending'
            missing=missing or status=='missing'
            p.y,p.status,p.stamp=y,status,stamp
            nodes[p.ix]=nodes[p.ix] or {}; nodes[p.ix][p.iz]=p
        end
        local function get_coarse(ix,iz)
            local p=node(nodes,ix,iz)
            if p then return p.y,p.status,p.stamp end
            return nil,'pending'
        end
        local function coarse(x,z)
            local y,status=cell(x,z,step,get_coarse)
            if status=='pending' then return predict(x,z),'estimated' end
            return y,status
        end
        -- Detail preparation needs only the coarse height hint, not its status
        -- or timestamp. Read four nodes directly instead of repeatedly entering
        -- the generic interpolation/getter closures for every requested corner.
        -- Keep the exact weights, missing-floor and cliff decisions of cell().
        local function coarse_hint(x,z)
            local ix,iz=math.floor(x/step),math.floor(z/step)
            local u,v=x/step-ix,z/step-iz
            local wa,wb,wc,wd=(1-u)*(1-v),u*(1-v),(1-u)*v,u*v
            local left,right=nodes[ix],nodes[ix+1]
            local a,b=left and left[iz],right and right[iz]
            local c,d=left and left[iz+1],right and right[iz+1]
            if (wa>1e-8 and (not a or a.status~='ready')) or
                (wb>1e-8 and (not b or b.status~='ready')) or
                (wc>1e-8 and (not c or c.status~='ready')) or
                (wd>1e-8 and (not d or d.status~='ready')) then return predict(x,z) end
            local ay,by,cy,dy=a and a.y,b and b.y,c and c.y,d and d.y
            local limit=1+step*1.5
            if gap(ay,by,limit) or gap(ay,cy,limit) or gap(by,dy,limit) or gap(cy,dy,limit) then return predict(x,z) end
            return (ay or 0)*wa+(by or 0)*wb+(cy or 0)*wc+(dy or 0)*wd
        end
        local detail_nodes,frame_time={},cache.time()
        -- A refresh still re-reads every requested fine height. If the coarse
        -- evidence and prediction plane are identical, its height hints and
        -- storage can be reused instead of allocating thousands of new tables.
        local anchor=seeds[1]
        local plane_x,plane_z,plane_y=anchor and anchor.x,anchor and anchor.z,anchor and anchor.y or s.z
        local old=previous and previous.native
        local same=recycle and not legacy and old and not previous.legacy and old.fine==fine and old.step==step
            and old.lowx==lowx and old.highx==highx and old.lowz==lowz and old.highz==highz
            and old.gx==gx and old.gz==gz and old.plane_x==plane_x and old.plane_z==plane_z and old.plane_y==plane_y
        if same then
            for ix=lowx,highx do for iz=lowz,highz do
                local a,b=nodes[ix][iz],old.coarse_nodes[ix][iz]
                if a.y~=b.y or a.status~=b.status then same=false; break end
            end; if not same then break end end
        end
        if same then
            detail_nodes=old.detail_nodes
            local recycled=0
            for _,column in pairs(detail_nodes) do for _,p in pairs(column) do
                p.stale=true; p.native_dirty=nil; recycled=recycled+1
            end end
            profile.count('terrain_detail_recycles'); profile.count('terrain_details_reused',recycled)
        end
        local blend_until=0
        local f={x=s.x,y=s.y,z=s.z,radius=s.radius,spacing=spacing,step=step,pending=deferred,legacy=legacy,recycle=recycle,
            expires=frame_time+(missing and 1 or 10),version=0,revision=0,frame_time=frame_time}
        local dirty_nodes={}
        function f.take_dirty()
            if #dirty_nodes==0 then return end
            local result=dirty_nodes; dirty_nodes={}
            for _,p in ipairs(result) do p[3].native_dirty=nil end
            return result
        end
        function f.invalidate(changes)
            if legacy or not changes then
                detail_nodes={}; dirty_nodes={}
                if f.native then f.native.detail_nodes=detail_nodes end
                f.version=f.version+1; f.revision=f.revision+1
                profile.count('terrain_full_resets')
                return
            end
            local changed=false
            for _,p in ipairs(changes) do
                local ix,iz=math.floor(p.x/fine+.5),math.floor(p.z/fine+.5)
                -- Floor-cache positions are rounded to .001. A sample on a
                -- different grid (or a different corner) cannot invalidate us.
                if math.abs(ix*fine-p.x)<=.000501 and math.abs(iz*fine-p.z)<=.000501 then
                    local old=node(detail_nodes,ix,iz)
                    if old and not old.stale then
                        old.stale=true; changed=true
                        if f.native_snapshot and not old.native_dirty then
                            old.native_dirty=true; dirty_nodes[#dirty_nodes+1]={ix,iz,old}
                        end
                        profile.count('terrain_nodes_invalidated')
                    end
                end
            end
            if changed then f.version=f.version+1 end
        end
        function f.tick()
            if frame_time<blend_until then f.version=f.version+1 end
            frame_time=cache.time()
            f.frame_time=frame_time
        end
        local function get_detail(ix,iz,fast)
                local column=detail_nodes[ix]
                if not column then column={}; detail_nodes[ix]=column end
                local old=column[iz]
                if old and not old.stale then return old.y,old.status,old.stamp end
                local px,pz=ix*fine,iz*fine
                local estimate,estimate_status=old and old.hint,nil
                if estimate==nil then
                    if fast then estimate=coarse_hint(px,pz)
                    else estimate,estimate_status=coarse(px,pz) end
                end
                -- A rejected coarse tile may simply straddle a wall or ledge.
                -- It cannot veto a known detail sample or prevent a new query
                -- on the valid portion of that tile. Use the local slope only
                -- as a height hint; the exact query still decides floor/miss.
                if estimate_status=='missing' then estimate=predict(px,pz) end
                local y,state,at=cache.peek(px,estimate,pz)
                if at then blend_until=math.max(blend_until,at+.15) end
                if state=='pending' then enqueue(px,estimate,pz) end
                if state=='missing' then f.expires=math.min(f.expires,(at or frame_time)+1) end
                if legacy then column[iz]={y=y,status=state,stamp=at}
                else
                    old=old or {}
                    old.y,old.status,old.stamp,old.hint,old.stale=y,state,at,estimate,false
                    column[iz]=old
                end
                return y,state,at
        end
        local function sample(x,expect,z)
            local detail,status,stamp=cell(x,z,fine,get_detail)
            if status=='missing' then return nil end
            if status=='ready' and frame_time-(stamp or 0)>=.15 then return detail end
            local rough,rough_status=coarse(x,z)
            if status=='ready' then
                -- Blend in fresh detail without changing the shape's footprint.
                if rough then
                    local alpha=math.min(1,math.max(0,(frame_time-(stamp or 0))/.15))
                    return rough+(detail-rough)*alpha,alpha<1
                end
                return detail
            end
            -- Fine sampling is still pending in a rejected coarse tile. Keep
            -- the local surface estimate until finer collision evidence exists.
            -- A real miss from the detail grid was handled above.
            if rough_status=='missing' then return predict(x,z) end
            return rough
        end
        function f.sample(x,expect,z)
            -- Complete stationary meshes are cached by the renderer. Moving
            -- vertices should not format strings and grow a second point cache.
            return sample(x,expect,z)
        end
        f.native={fine=fine,step=step,lowx=lowx,highx=highx,lowz=lowz,highz=highz,
            gx=gx,gz=gz,predict=predict,get_coarse=get_coarse,get_detail=get_detail,
            plane_x=plane_x,plane_z=plane_z,plane_y=plane_y,coarse_nodes=nodes,detail_nodes=detail_nodes}
        return f
    end
    function result.prepare(shapes,spacing,legacy,recycle)
        legacy=legacy==true
        recycle=recycle~=false and not legacy
        if cache.legacy then cache.legacy(legacy) end
        local previous_tail=tail
        local fields,versions,active,native_fields={},{},{},{}
        -- Coarse coverage for the current target comes before background detail.
        spacing=spacing or 1.25
        for i,s in ipairs(shapes) do
            local id=(s.index or i) .. ':' .. s.kind
            local f=saved[id]
            -- The field has an extra coarse-cell margin. Movement within that
            -- margin can reuse its world-space heights, including while turning.
            if not f or math.abs(f.x-s.x)>f.step*.5 or math.abs(f.y-s.y)>f.step*.5 or
                math.abs(f.z-s.z)>1 or f.radius~=s.radius or
                f.spacing~=spacing or f.legacy~=legacy or f.recycle~=recycle or f.pending or cache.time()>=f.expires then
                f=field(s,spacing,legacy,f,recycle); profile.count('terrain_fields_created')
            end
            f.tick(); f.last_used=cache.time(); saved[id]=f; active[id]=true; fields[s]=f.sample
            native_fields[s]=f
        end
        local retained=0
        for id in pairs(saved) do retained=retained+1 end
        for id,f in pairs(saved) do
            if not active[id] and (retained>192 or cache.time()-f.last_used>2) then
                saved[id]=nil; retained=retained-1
            end
        end
        local function contains(f,p)
            return math.abs(p.x-f.x)<=f.radius+f.step*2 and math.abs(p.z-f.y)<=f.radius+f.step*2
        end
        local examined=0
        while head<=previous_tail and not cache.exhausted() and examined<1024 do
            local p=requests[head]
            requests[head]=nil; head=head+1; queued[p.id]=nil; examined=examined+1
            local relevant=false
            for id,f in pairs(saved) do if active[id] and contains(f,p) then relevant=true; break end end
            if relevant then
                local _,status=cache.at(p.x,p.y,p.z)
                if status=='pending' then enqueue(p.x,p.y,p.z) end
            end
        end
        if head>tail then requests,head,tail={},1,0 end
        for _,f in pairs(saved) do
            if legacy then
                for _,p in ipairs(cache.changes()) do
                    if contains(f,p) then f.invalidate(); break end
                end
            else f.invalidate(cache.changes()) end
        end
        for i,s in ipairs(shapes) do versions[s]=saved[(s.index or i) .. ':' .. s.kind].version end
        return fields,versions,native_fields
    end
    return result
end

-- Drape concentric rings over sampled floors. Clip each triangle to the true
-- 3D distance sphere; interpolation approximates its intersection with terrain.
function M.geometry(s, lift, triangle, line, floor, spacing)
    spacing = spacing or 1.25
    local circle = s.kind ~= 'sight'
    local arc = math.rad(s.angle)
    local n = math.min(192, 2 * math.ceil(math.max(circle and 16 or 8, arc * s.radius / spacing / 2)))
    local rings = math.min(80, math.max(1, math.ceil(s.radius / spacing)))
    local start = circle and 0 or -s.yaw - arc / 2
    local radius2=s.radius^2
    local function point(x,y,z)
        return {x,y,z,(x-s.x)^2+(y-s.z)^2+(z-s.y)^2<=radius2+1e-8}
    end
    local center_h = floor(s.x, s.z, s.y)
    if not center_h then return end
    local center = point(s.x, center_h, s.y)
    local cosines,sines={},{}
    for i=0,n do
        local theta=start+arc*i/n
        cosines[i],sines[i]=math.cos(theta),math.sin(theta)
    end
    local previous = {}
    for i = 0, n do previous[i] = center end
    local function connected(a, b)
        if not a or not b then return false end
        local height=math.abs(a[2]-b[2])-1
        return height<=0 or height*height<=2.25*((a[1]-b[1])^2+(a[3]-b[3])^2)
    end
    local function intersection(a, b)
        -- a is inside, b outside. The sphere is convex.
        local dx,dy,dz=b[1]-a[1],b[2]-a[2],b[3]-a[3]
        local ax,ay,az=a[1]-s.x,a[2]-s.z,a[3]-s.y
        local aa=dx*dx+dy*dy+dz*dz
        if aa==0 then return a end
        local bb=ax*dx+ay*dy+az*dz
        local cc=ax*ax+ay*ay+az*az-radius2
        local t=math.max(0,math.min(1,(-bb+math.sqrt(math.max(0,bb*bb-aa*cc)))/aa))
        return {a[1]+dx*t,a[2]+dy*t,a[3]+dz*t,true}
    end
    local function edge(a, b)
        if connected(a, b) then line(a[1], a[2]-lift, a[3], b[1], b[2]-lift, b[3]) end
    end
    local function face(a, b, c)
        if not connected(a,b) or not connected(b,c) or not connected(c,a) then return end
        if a[4] and b[4] and c[4] then
            triangle(a[1],a[2]-lift,a[3],b[1],b[2]-lift,b[3],c[1],c[2]-lift,c[3])
            return
        end
        if not a[4] and not b[4] and not c[4] then return end
        local poly, cuts = {}, {}
        local input = {a,b,c}
        for i = 1, 3 do
            local p, q = input[i], input[i % 3 + 1]
            local ip, iq = p[4],q[4]
            if ip then poly[#poly+1] = p end
            if ip ~= iq then
                local v = ip and intersection(p,q) or intersection(q,p)
                poly[#poly+1], cuts[#cuts+1] = v, v
            end
        end
        if #cuts == 2 then edge(cuts[1], cuts[2]) end
        for i = 2, #poly - 1 do
            local p,q,r = poly[1],poly[i],poly[i+1]
            triangle(p[1],p[2]-lift,p[3],q[1],q[2]-lift,q[3],r[1],r[2]-lift,r[3])
        end
    end
    local function border(a,b)
        if not connected(a,b) then return end
        local ia, ib = a[4],b[4]
        if ia and ib then edge(a,b)
        elseif ia then edge(a,intersection(a,b))
        elseif ib then edge(intersection(b,a),b) end
    end
    for ring = 1, rings do
        local current, radius = {}, s.radius * ring / rings
        for i = 0, n do
            if circle and i == n then current[i] = current[0]
            elseif previous[i] then
                local x, z = s.x + cosines[i]*radius, s.y + sines[i]*radius
                local y = floor(x, previous[i][2], z)
                if y then current[i] = point(x,y,z) end
            end
        end
        for i = 1, n do
            face(previous[i-1], current[i-1], current[i])
            if ring > 1 then face(previous[i-1], current[i], previous[i]) end
            if ring == rings then border(current[i-1], current[i]) end
        end
        if s.kind == 'sight' then border(previous[0], current[0]); border(previous[n], current[n]) end
        previous = current
    end
end
return M
