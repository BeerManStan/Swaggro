-- Native world-space geometry. No screen projection, textures, or memory patches.
local ffi = require('ffi')
local d3d8 = require('d3d8')
local core = require('swaggro_core')
local graphics = require('swaggro_state')
local meshes = require('swaggro_mesh').new()
local link_lines = require('swaggro_link_lines')
local bit = require('bit')
local profile = require('swaggro_profile')
local native = require('swaggro_native')
local C = ffi.C
local M = {}
local queued_buffers={}
local queue_blocked=false
local queue_limit={}
function M.clear() meshes.clear(); native.clear(); queued_buffers={}; queue_blocked=false end
function M.can_queue() return not queue_blocked end
function M.stats() return meshes.stats() end
local stride = ffi.sizeof('swaggro_vertex')
-- Fixed-size streaming batches, including subdivided terrain meshes.
local capacity = 64 * 2 * 64 * 3
local fills = ffi.new('swaggro_vertex[?]', capacity)
local lines = ffi.new('swaggro_vertex[?]', capacity)
local identity = ffi.new('D3DMATRIX[1]')
identity[0]._11, identity[0]._22, identity[0]._33, identity[0]._44 = 1, 1, 1, 1

local function check(hr, operation)
    if hr ~= 0 then error(operation .. ' failed (' .. tostring(hr) .. ')', 0) end
end

-- The SDK convenience getters return array[0] from a temporary FFI array.
-- That struct reference does not keep its array alive. Read into owned buffers
-- instead, and retain those arrays until the camera/state has been restored.
local function get_transform(device, state)
    local matrix = ffi.new('D3DMATRIX[1]')
    return device.lpVtbl.GetTransform(device, state, matrix), matrix
end

local function get_viewport(device)
    local viewport = ffi.new('D3DVIEWPORT8[1]')
    return device.lpVtbl.GetViewport(device, viewport), viewport
end

function M.release(camera)
    if camera == nil then return end
    for _, key in ipairs({ 'target', 'depth', 'backbuffer' }) do
        local surface = camera[key]
        camera[key] = nil
        if surface ~= nil then surface:Release() end
    end
end

function M.capture()
    local device = d3d8.get_device()
    if device == nil then return nil, 'No Direct3D device.' end
    local hv, view = get_transform(device, C.D3DTS_VIEW)
    local hp, projection = get_transform(device, C.D3DTS_PROJECTION)
    -- Reject UI/orthographic passes and never reuse a previous frame's camera.
    if hv ~= 0 or hp ~= 0 or
        not core.finite(tonumber(projection[0]._34)) or math.abs(projection[0]._34) < 0.01 or
        math.abs(projection[0]._44) > 0.01 then
        return nil, 'Waiting for a perspective world scene.'
    end
    local camera = { device = device, view = view, projection = projection }
    local ok, err = pcall(function()
        local hr
        hr, camera.target = device:GetRenderTarget()
        check(hr, 'Capture world target')
        hr, camera.depth = device:GetDepthStencilSurface()
        check(hr, 'Capture world depth buffer')
        hr, camera.backbuffer = device:GetBackBuffer(0, C.D3DBACKBUFFER_TYPE_MONO)
        check(hr, 'Capture back buffer')
        hr, camera.viewport = get_viewport(device)
        check(hr, 'Capture world viewport')
        if camera.target == nil or camera.depth == nil or camera.backbuffer == nil then
            error('World surfaces unavailable.', 0)
        end
    end)
    if not ok then M.release(camera); return nil, tostring(err) end
    return camera
end

-- FFXI switches to the back buffer, detaches depth, then copies the world
-- texture via DrawPrimitiveUP. Draw into the saved world target BEFORE that
-- copy. EndScene is too late on clients which composite inside the same scene.
function M.before_composite(camera)
    if camera == nil or camera.target == nil or camera.target == camera.backbuffer then return false end
    local device = d3d8.get_device()
    if device == nil or device ~= camera.device then return false end
    local hr, target = device:GetRenderTarget()
    local matches = hr == 0 and target ~= nil and target == camera.backbuffer
    if target ~= nil then target:Release() end
    return matches
end

function M.in_world_target(camera)
    if camera == nil or camera.target == nil then return false end
    local device = d3d8.get_device()
    if device == nil or device ~= camera.device then return false end
    local hr, target = device:GetRenderTarget()
    local matches = hr == 0 and target ~= nil and target == camera.target
    if target ~= nil then target:Release() end
    return matches
end

-- Build the exact same ordered batches as M.draw, without touching graphics
-- state. Pooled arrays are retained by the native queue until Present/cancel.
function M.build_batches(shapes,o)
    local geometry={batches={},owners={},drawn=0}
    local used,nf,nl=0,0,0
    local fb,lb
    local function buffer()
        used=used+1
        -- At most 15 MiB of queued vertices in this 32-bit client. Large
        -- configurations fall back to streaming the same geometry through Lua.
        if used>40 then error(queue_limit,0) end
        local b=queued_buffers[used]
        if not b then b=ffi.new('swaggro_vertex[?]',capacity); queued_buffers[used]=b end
        geometry.owners[#geometry.owners+1]=b
        return b
    end
    local function emit(is_fill)
        local n=is_fill and nf or nl
        if n==0 then return end
        local primitives=n/(is_fill and 3 or 2)
        profile.count(is_fill and 'triangles' or 'lines',primitives)
        geometry.batches[#geometry.batches+1]={kind=is_fill and C.D3DPT_TRIANGLELIST or C.D3DPT_LINELIST,
            count=primitives,vertices=is_fill and fb or lb}
        if is_fill then nf,fb=0,nil else nl,lb=0,nil end
    end
    local function append(source,count,is_fill)
        local offset=0
        while offset<count do
            local size=is_fill and nf or nl
            if size==capacity then emit(is_fill); size=0 end
            if is_fill then if not fb then fb=buffer() end elseif not lb then lb=buffer() end
            local n=math.min(count-offset,capacity-size)
            local started=profile.begin()
            ffi.copy((is_fill and fb or lb)+size,source+offset,n*stride)
            profile.finish('stage_copy',started)
            if is_fill then nf=size+n else nl=size+n end
            offset=offset+n
        end
    end
    meshes.begin()
    local ok,err=pcall(function()
        for i,shape in ipairs(shapes) do
            local floor=o.surfaces and o.surfaces[shape] or o.floor
            local version=o.surface_versions and o.surface_versions[shape]
            local started=profile.begin()
            local mesh=meshes.get(i,shape,o,floor,version,o.native_surfaces and o.native_surfaces[shape])
            profile.finish('mesh',started)
            append(mesh.fills,mesh.nf,true); append(mesh.lines,mesh.nl,false)
            if mesh.nf+mesh.nl>0 then geometry.drawn=geometry.drawn+1 end
        end
        if o.link_lines then link_lines.emit(o.link_lines,append) end
        emit(true); emit(false)
    end)
    meshes.finish()
    if not ok and err==queue_limit then
        queue_blocked=true; queued_buffers={}; return nil
    end
    if not ok then error(err,0) end
    return geometry
end

function M.draw(shapes, o, camera)
    if #shapes == 0 and not o.link_lines then return true, 0 end
    local device = d3d8.get_device()
    if device == nil or camera == nil or camera.device ~= device or camera.target == nil or camera.depth == nil then
        return false, 'No captured world scene.'
    end
    local nf, nl, submitted = 0, 0, 0
    local function flush_fills()
        if nf > 0 then
            profile.count('triangles',nf/3)
            if not o.profile_no_draw then
                local started=profile.begin()
                local hr=device:DrawPrimitiveUP(C.D3DPT_TRIANGLELIST, nf / 3, fills, stride)
                profile.finish('draw_submit',started); profile.count('draw_calls')
                check(hr,'Draw fill')
            end
            nf=0
        end
    end
    local function flush_lines()
        if nl > 0 then
            profile.count('lines',nl/2)
            if not o.profile_no_draw then
                local started=profile.begin()
                local hr=device:DrawPrimitiveUP(C.D3DPT_LINELIST, nl / 2, lines, stride)
                profile.finish('draw_submit',started); profile.count('draw_calls')
                check(hr,'Draw outline')
            end
            nl=0
        end
    end
    local function append(buffer,count,is_fill)
        local offset=0
        while offset<count do
            local size=is_fill and nf or nl
            if size==capacity then
                if is_fill then flush_fills() else flush_lines() end
                size=0
            end
            local n=math.min(count-offset,capacity-size)
            local started=profile.begin()
            ffi.copy((is_fill and fills or lines)+size,buffer+offset,n*stride)
            profile.finish('stage_copy',started)
            if is_fill then nf=size+n else nl=size+n end
            offset=offset+n
        end
    end
    -- Refuse to draw unless all touched state has been captured. Restore state
    -- through explicit setters instead of applying a blanket D3DSBT_ALL block.
    local save_time=profile.begin()
    local hw, world = get_transform(device, C.D3DTS_WORLD)
    local hv, view = get_transform(device, C.D3DTS_VIEW)
    local hp, projection = get_transform(device, C.D3DTS_PROJECTION)
    if hw ~= 0 or hv ~= 0 or hp ~= 0 then return false, 'Cannot save world transforms.' end
    local saved_state, save_error = graphics.capture(device)
    profile.finish('state_save',save_time)
    if saved_state == nil then return false, save_error end
    -- Render targets, depth surfaces, and viewport must be restored explicitly.
    -- The compositor normally has NO depth surface, which is valid and expected.
    local current_target, current_depth, current_viewport
    local rebound = false
    meshes.begin()
    local ok, err = pcall(function()
        local setup_time=profile.begin()
        local hr
        hr, current_target = device:GetRenderTarget()
        check(hr, 'Save render target')
        if current_target == nil then error('Current render target unavailable.', 0) end
        hr, current_depth = device:GetDepthStencilSurface()
        -- FFI headers may expose HRESULT as signed or unsigned. A detached
        -- compositor depth surface is valid in either representation.
        if hr ~= 0 and bit.tobit(hr) ~= bit.tobit(C.D3DERR_NOTFOUND) then check(hr, 'Save depth surface') end
        hr, current_viewport = get_viewport(device)
        check(hr, 'Save viewport')
        -- Touch only stage 0. Its texture-only state block restores the world's
        -- copy texture; unrelated texture slots are never changed.
        check(device:SetTexture(0, nil), 'Clear texture')
        rebound = true
        check(device:SetRenderTarget(camera.target, camera.depth), 'Bind world target and depth')
        check(device:SetViewport(camera.viewport), 'Set world viewport')
        check(device:SetTransform(C.D3DTS_WORLD, identity), 'Set world transform')
        check(device:SetTransform(C.D3DTS_VIEW, camera.view), 'Set view transform')
        check(device:SetTransform(C.D3DTS_PROJECTION, camera.projection), 'Set projection transform')
        graphics.prepare(device)
        profile.finish('state_setup',setup_time)
        for i, shape in ipairs(shapes) do
            local floor = o.surfaces and o.surfaces[shape] or o.floor
            local version = o.surface_versions and o.surface_versions[shape]
            local mesh_time=profile.begin()
            local mesh=meshes.get(i,shape,o,floor,version,o.native_surfaces and o.native_surfaces[shape])
            profile.finish('mesh',mesh_time)
            append(mesh.fills,mesh.nf,true); append(mesh.lines,mesh.nl,false)
            if mesh.nf+mesh.nl>0 then submitted=submitted+1 end
        end
        if o.link_lines then link_lines.emit(o.link_lines,append) end
        flush_fills(); flush_lines()
    end)
    meshes.finish()
    local restore_time=profile.begin()
    -- Cleanup is attempted independently, including when a draw raises a Lua error.
    local target_ok, viewport_ok = true, true
    if rebound then
        local success, hr = pcall(device.SetRenderTarget, device, current_target, current_depth)
        target_ok = success and hr == 0
        success, hr = pcall(device.SetViewport, device, current_viewport)
        viewport_ok = success and hr == 0
    end
    local restore_ok, restored = pcall(graphics.restore, device, saved_state)
    local transforms_ok = true
    for _, t in ipairs({ { C.D3DTS_WORLD, world }, { C.D3DTS_VIEW, view }, { C.D3DTS_PROJECTION, projection } }) do
        local success, hr = pcall(device.SetTransform, device, t[1], t[2])
        transforms_ok = transforms_ok and success and hr == 0
    end
    if current_target ~= nil then current_target:Release() end
    if current_depth ~= nil then current_depth:Release() end
    profile.finish('state_restore',restore_time)
    if not target_ok or not viewport_ok or not restore_ok or not restored or not transforms_ok then
        return false, 'Direct3D state cleanup failed; reload Swaggro before retrying.'
    end
    if not ok then return false, tostring(err) end
    return true, submitted
end

return M
