addon.name = 'swaggro'
addon.author = 'Milkmandan'
addon.version = SWAGGRO_PLUGIN.version
addon.desc = 'Estimated detection areas and labels in the game world.'
addon.commands = { '/swaggro' }

require('common')
local settings = require('settings')
local chat = require('chat')
local core = require('swaggro_core')
local data = require('swaggro_data')
local renderer = require('swaggro_renderer')
local ground = require('swaggro_ground')
local terrain = require('swaggro_terrain')
local config = require('swaggro_config')
local ranges = require('swaggro_ranges')
local ui = require('swaggro_ui')
local profile = require('swaggro_profile')
local native = require('swaggro_native')
local visibility = require('swaggro_visibility')
local bridge = require('swaggro_draw')
local controls = require('swaggro_controls')
local catalog = require('swaggro_catalog')
local links = require('swaggro_links').new()
local link_lines = require('swaggro_link_lines')

local s = settings.load(config.defaults())
config.migrate(s)
local floors = terrain.cache(ground.at)
local surfaces = terrain.surface(floors)
local focus = {}
local editor = T{ false }
local db, zone = {}, nil
local db_status = 'Waiting for a zone.'
local render_status = 'Waiting for a world scene.'
local stats = { unknown = 0, eligible = 0, shown = 0 }
local scene, camera, fault, pending = 0, nil, nil, nil
local hook_active = false
local native_queued, native_selected = false, 0
local before_composite
local draw_count, last_draw_count = 0, 0
local dirty_at
local nearby, nearby_at = nil, 0
local link_report,line_state
local function clear_links()
    links.clear()
    link_report,line_state=nil,nil
end
local function discover()
    local now=ashita.time.clock().ms
    if not nearby or now<nearby_at or now-nearby_at>=100 then
        local started=profile.begin()
        nearby_at=now
        nearby=SWAGGRO_PLUGIN.monsters()
        profile.finish('discover',started)
    end
    return nearby
end
local effective_enabled, effective_mode, held = s.enabled[1], s.mode[1], false
local function keep_hook()
    return profile.mode == 'legacy_hooks' or profile.mode == 'legacy_render'
end
local function defer_unhook()
    return keep_hook() or profile.mode=='legacy_callbacks' or profile.mode=='legacy_pipeline'
end
local function unhook()
    bridge.cancel()
    native_queued=false
    if hook_active then
        local started=profile.begin()
        ashita.events.unregister('d3d_dpup', 'swaggro_composite')
        hook_active = false
        profile.finish('hook_lifecycle',started)
    end
end

local function lua_hook()
    if not hook_active then
        local started=profile.begin()
        ashita.events.register('d3d_dpup', 'swaggro_composite', before_composite)
        hook_active=true
        profile.finish('hook_lifecycle',started)
    end
end

local function say(message)
    print(chat.header('Swaggro'):append(chat.message(message)))
end
profile.configure({ notify=say, root=SWAGGRO_PLUGIN.reports })

local function invalidate()
    clear_links()
    floors.clear(); surfaces.clear(); ground.hold(); focus = {}
    renderer.release(camera)
    db, zone, camera, pending = {}, nil, nil, nil
    unhook()
    renderer.clear()
    nearby, nearby_at = nil, 0
    stats = { unknown = 0, eligible = 0, shown = 0 }
    db_status = 'Waiting for a zone.'
    render_status = 'Waiting for a world scene.'
    draw_count, last_draw_count = 0, 0
end

local function ready()
    local memory = AshitaCore:GetMemoryManager()
    local player, party, entity = memory:GetPlayer(), memory:GetParty(), memory:GetEntity()
    if player == nil or party == nil or entity == nil or player:GetIsZoning() ~= 0 then return end
    local index, zid = party:GetMemberTargetIndex(0), party:GetMemberZone(0)
    if not core.finite(index) or index <= 0 or index >= 0x900 or not core.finite(zid) or zid <= 0 then return end
    if (entity:GetServerId(index) or 0) == 0 or entity:GetStatus(index) == 4 then return end
    return memory, entity, index, zid
end

local function load_zone(zid)
    if zone ~= zid then
        clear_links()
        if zone then profile.stop('cancelled by zone change') end
        unhook()
        floors.clear(); surfaces.clear(); ground.hold()
        renderer.clear(); nearby, nearby_at = nil, 0
        db, db_status = data.load(zid)
        zone = zid
    end
end

local function pause(err)
    profile.stop('cancelled by rendering error: '..tostring(err))
    renderer.release(camera)
    camera, pending, fault = nil, nil, tostring(err)
    unhook()
    render_status = 'Rendering paused: ' .. fault
    say(render_status .. ' Use /swaggro retry after fixing the problem.')
end

local function prepare_frame(frame,entity,index)
    if frame.prepared then return end
    local o,shapes=frame.options,frame.shapes
    if profile.mode=='flat' then o.terrain=false end
    o.profile_no_draw=profile.mode=='nodraw'
    o.profile_lua=profile.mode=='lua'
    o.profile_legacy_prepare=profile.mode=='legacy_prepare' or profile.mode=='legacy_pipeline'
    if #shapes==0 then frame.prepared=true; return end
    local started=profile.begin()
    floors.begin(o.terrain_budget)
    if o.terrain and ground.available((entity:GetRenderFlags0(index) or 0)~=0) then
        o.surfaces,o.surface_versions,o.native_surfaces=surfaces.prepare(shapes,o.terrain_spacing,
            profile.mode=='legacy_cache',not o.profile_legacy_prepare)
    end
    profile.finish('terrain',started)
    if profile.active then
        local t=floors.stats()
        profile.count('ground_queries',t.queries); profile.count('ground_misses',t.failed)
    end
    frame.prepared=true
end

local function arm_hook(entity,index)
    if not defer_unhook() and profile.mode~='legacy_bridge' and bridge.available() and renderer.can_queue() then
        unhook() -- Retire any previous queue BEFORE reusing vertex storage.
        local started=profile.begin()
        local geometry,flags
        if profile.mode=='hooks' then geometry,flags={batches={},owners={},drawn=0},2
        else
            prepare_frame(pending,entity,index)
            geometry=renderer.build_batches(pending.shapes,pending.options)
            flags=profile.mode=='nodraw' and 1 or 0
        end
        local queued=geometry and bridge.queue(camera,geometry,flags)
        profile.finish('native_queue',started)
        if queued then
            native_queued,native_selected=true,#pending.shapes
            profile.count('native_hook_arms')
            return
        end
    end
    lua_hook()
end

-- Hold the world's surfaces until just before its copy to the back buffer.
-- Some clients detach depth and composite BEFORE EndScene, even within scene 2.
ashita.events.register('d3d_beginscene', 'swaggro_begin', function()
    scene = scene + 1
    if scene ~= math.floor(core.clamp(s.scene[1],2,1,8)) then return end
    effective_enabled,effective_mode,held=controls.effective(s,editor[1] or profile.active,
        SWAGGRO_PLUGIN.held)
    if fault or not effective_enabled then focus={}; clear_links(); return end
    if profile.mode == 'baseline' then clear_links(); unhook(); return end
    local begin_time = profile.begin()
    local ok, err = pcall(function()
        local memory, entity, index, zid = ready()
        if not zid then invalidate(); return end
        load_zone(zid)
        renderer.release(camera)
        camera, pending = nil, nil
        local target_manager = memory:GetTarget()
        local target = target_manager and target_manager:GetTargetIndex(0) or 0
        focus = {}
        local opacity=s.link_lines[1] and core.clamp(s.link_line_opacity[1],.95,0,1) or 0
        local now
        if ((s.labels[1] and s.links[1]) or opacity>0) and target~=0 and target~=index then
            local started=profile.begin()
            now=ashita.time.clock().ms
            link_report=links.update(entity,db,target,now,discover)
            line_state=link_lines.track(line_state,opacity>0 and link_report,now)
            profile.finish('links',started)
        else clear_links() end
        -- No native drawing hook, camera capture, terrain work or style-table
        -- construction while target mode has no monster to display.
        if effective_mode == 'target' and (target == 0 or target == index) then
            stats = { unknown=0, eligible=0, shown=0 }
            render_status = 'Idle; no monster targeted.'
            unhook(); return
        end
        local o = core.options(s)
        o.enabled,o.mode=effective_enabled,effective_mode
        if o.context_dim and SWAGGRO_PLUGIN.context then
            local context_time=profile.begin()
            o.context=SWAGGRO_PLUGIN.context()
            profile.finish('context',context_time)
        end
        if o.mode == 'all' then
            -- Recheck positions, life/status, range and facing every frame;
            -- only discovery of other newly spawned monsters runs at 10 Hz.
            o.indices=discover()
        end
        o.resolve_range = function(id, name, kind, options) return ranges.resolve(id, name, zid, kind, options) end
        local shapes
        local collect_time=profile.begin()
        shapes, stats = core.collect(entity, index, target, db, o)
        profile.finish('collect',collect_time)
        profile.count('shapes',#shapes)
        for _,shape in ipairs(shapes) do
            if shape.index == target then focus[#focus+1] = shape end
            if profile.active then profile.count('shapes_'..shape.kind) end
        end
        if #shapes == 0 and not line_state then
            render_status = 'Idle; no eligible shapes.'
            unhook(); return
        end
        local capture_time=profile.begin()
        camera, render_status = renderer.capture()
        profile.finish('capture',capture_time)
        if profile.active and camera then
            profile.metadata('viewport',('%dx%d'):format(camera.viewport[0].Width,camera.viewport[0].Height))
        end
        if camera then
            local selected=#shapes
            local cull_time=profile.begin()
            if profile.mode~='unculled' and profile.mode~='legacy_render' then
                shapes=visibility.filter(shapes,camera.view[0],camera.projection[0],o.lift)
            end
            profile.finish('visibility',cull_time)
            profile.count('visible_shapes',#shapes); profile.count('culled_shapes',selected-#shapes)
            if #shapes==0 and not line_state then
                renderer.release(camera); camera,pending=nil,nil; unhook()
                render_status='Idle; selected detection areas are outside the camera view.'
                return
            end
            if line_state then
                o.link_lines={state=line_state,now=now,entity=entity,camera=camera,
                    color=s.link_line_color,opacity=opacity}
            end
            pending = { shapes=shapes, options=o }
            render_status = 'World scene captured; waiting for screen copy.'
            arm_hook(entity,index)
        else
            pending=nil; unhook()
        end
    end)
    profile.finish('begin_scene',begin_time)
    if not ok then pause(err) end
end)

local function flush()
    local current_camera, frame = camera, pending
    -- This is the final callback we need for this frame. Use Ashita's named
    -- subscription API before submitting our own primitives; the callback
    -- itself remains owned by before_composite for the next BeginScene.
    -- Keep camera owned here until unregister succeeds so the outer error
    -- handler can still release its surfaces if host event removal fails.
    if current_camera~=nil and not defer_unhook() then unhook() end
    camera, pending = nil, nil -- Disarm BEFORE drawing: our own DrawPrimitiveUP can reenter.
    if current_camera == nil then return end
    if fault or not effective_enabled then renderer.release(current_camera); return end
    if profile.mode == 'hooks' then renderer.release(current_camera); return end
    local flush_time=profile.begin()
    local ok, err = pcall(function()
        local memory, entity, index, zid = ready()
        if not zid or zid ~= zone then invalidate(); return end
        if not frame then return end
        local o, shapes = frame.options, frame.shapes
        prepare_frame(frame,entity,index)
        local render_time=profile.begin()
        local success, result = renderer.draw(shapes, o, current_camera)
        profile.finish('renderer',render_time)
        if not success then error(result, 0) end
        draw_count = result
        profile.count('drawn',result)
        render_status = ('World rendering ready; %d of %d selected shapes emitted.'):format(result,#shapes)
    end)
    renderer.release(current_camera)
    profile.finish('flush',flush_time)
    if not ok then pause(err) end
end

before_composite = function()
    profile.count('hook_calls')
    if camera == nil then profile.count('hook_idle_calls'); return end
    local ok, err = pcall(function()
        local check_time=profile.begin()
        local matches=renderer.before_composite(camera)
        profile.finish('composite_check',check_time); profile.count('hook_checks')
        if matches then flush() end
    end)
    if not ok then pause(err) end
end

ashita.events.register('d3d_endscene', 'swaggro_end', function()
    if native_queued then
        if bridge.available() then return end -- Native EndScene owns its fallback.
        unhook(); lua_hook() -- Plugin was unloaded; camera and meshes remain valid.
    end
    -- Fallback cleanup, and the previous EndScene retirement used by profiles.
    -- Keep the subscription if composition is still pending in a later scene.
    if camera == nil then if not keep_hook() then unhook() end; return end
    -- Fallback for clients that leave the world target bound through EndScene.
    -- If composition occurs in a later scene, retain the surfaces until then.
    local ok, err = pcall(function()
        if renderer.in_world_target(camera) then flush() end
    end)
    if not ok then pause(err) end
    if camera == nil and not keep_hook() then unhook() end
end)

local function reload_data()
    clear_links()
    unhook(); renderer.release(camera); camera,pending=nil,nil
    zone = nil
    floors.clear()
    surfaces.clear()
    renderer.clear()
end
local function retry_renderer() fault = nil; invalidate() end
local function draw_editor()
    if not editor[1] then return end
    if SWAGGRO_PLUGIN.host.sp_ui_available()==0 then return end
    if ui.draw(s, editor, { stats=stats, focus=focus, db=db_status, render=render_status,
        ground=ground.status(), terrain=floors.stats(), drawn=last_draw_count, fault=fault },
        { reload=reload_data, retry=retry_renderer }) then
        profile.stop('cancelled by settings change'); dirty_at = ashita.time.clock().ms
    end
end

ashita.events.register('d3d_present', 'swaggro_present', function()
    if native_queued then
        local r=bridge.result()
        if r then
            profile.count('native_hook_checks',r.checks)
            profile.count('draw_calls',r.draws)
            if r.status==2 then
                draw_count=r.drawn
                profile.count('drawn',r.drawn); profile.count('native_completed_frames')
                render_status=('Native world rendering ready; %d of %d selected shapes emitted.'):format(r.drawn,native_selected)
            elseif r.status==3 then
                pause(('Native graphics operation %d failed (%d); cleanup was attempted.'):format(r.error,r.hr))
            else render_status='Native world copy unavailable this frame.' end
        end
    elseif camera ~= nil then render_status = 'No world copy observed this frame; check the scene pass.' end
    renderer.release(camera)
    scene, camera, pending = 0, nil, nil
    bridge.cancel()
    native_queued=false
    if hook_active and (fault or not effective_enabled or not keep_hook()) then
        unhook()
    end
    last_draw_count, draw_count = draw_count, 0
    if not effective_enabled then focus = {} end
    if not ready() then profile.stop('cancelled: player unavailable'); invalidate() end
    draw_editor()
    if s.labels[1] and not fault and effective_enabled and profile.mode~='baseline' and
        (not SWAGGRO_PLUGIN or SWAGGRO_PLUGIN.host.sp_ui_available()~=0) then
        local legend_time=profile.begin()
        if ui.legend(s,focus,editor[1],held,link_report) then
            profile.stop('cancelled by settings change'); dirty_at=ashita.time.clock().ms
        end
        profile.finish('legend',legend_time)
    end
    if dirty_at and ashita.time.clock().ms - dirty_at >= 500 then
        settings.save(); dirty_at = nil
    end
    if profile.present() and profile.mode == 'baseline' then unhook() end
end)

settings.register('settings', 'swaggro_settings', function(new_settings)
    profile.stop('cancelled by settings reload')
    if new_settings then s = new_settings; config.migrate(s) end
    invalidate()
end)

ashita.events.register('packet_in', 'swaggro_zone', function(e)
    if e.id == 0x00A or e.id == 0x00B then profile.stop('cancelled by zoning'); invalidate() end
end)

ashita.events.register('unload', 'swaggro_unload', function()
    profile.stop('cancelled by unload')
    renderer.release(camera)
    camera = nil
    unhook()
    renderer.clear()
    settings.save()
end)

ashita.events.register('command', 'swaggro_command', function(e)
    local args = e.command:args()
    if #args == 0 or args[1]:lower() ~= '/swaggro' then return end
    e.blocked = true
    local cmd = args[2] and args[2]:lower() or ''
    if cmd == 'profile' then
        local action=args[3] and args[3]:lower() or 'start'
        if action=='stop' then profile.stop('cancelled by user'); return end
        if action=='status' then say(profile.status()); return end
        if action~='start' and action~='compare' and action~='cache' and action~='render' and action~='spikes' and action~='bridge' then say('/swaggro profile [start|compare|cache|render|spikes|bridge|stop|status]'); return end
        if action=='bridge' and not bridge.available() then
            say('Native renderer unavailable. Reload the Swaggro plugin.'); return
        end
        if not s.enabled[1] or fault then say('Enable Swaggro and clear rendering errors before profiling.'); return end
        if not ready() then say('Enter the game before profiling.'); return end
        local o=core.options(s)
        local metadata={version=addon.version,zone=zone or 'unknown',native_backend=native.status(),native_bridge=bridge.status(),
            detection_labels=s.labels[1],link_preview=s.links[1],link_lines=s.link_lines[1],
            detection_revision=catalog.revision,hold_key='disabled during capture'}
        for k,v in pairs(o) do if type(v)~='table' and type(v)~='function' then metadata[k]=v end end
        local options=action=='compare' and {sequence={'baseline','full','lua','full','baseline'}} or nil
        if action=='cache' then options={sequence={'baseline','full','legacy_cache','full','baseline'}} end
        if action=='render' then options={sequence={'baseline','full','legacy_render','legacy_hooks','unculled','full','baseline'}} end
        if action=='spikes' then options={duration=8000,sequence={
            'baseline','full','legacy_pipeline','full','legacy_callbacks','legacy_prepare','full','legacy_pipeline','baseline'}} end
        if action=='bridge' then options={sequence={'baseline','full','legacy_bridge','full','legacy_bridge','full','baseline'}} end
        local ok,err=profile.start(metadata,options)
        if not ok then say(err) else editor[1]=false; renderer.release(camera); camera,pending=nil,nil; unhook() end
        return
    end
    if cmd == '' or cmd == 'config' then editor[1] = not editor[1]; return end
    if cmd == 'status' then
        say(('v%s | %s | %s | %d shapes last frame'):format(addon.version,
            s.enabled[1] and 'on' or 'off', s.mode[1], last_draw_count))
        say(db_status); say(render_status); say(ground.status())
        say(native.status())
        say(bridge.status())
        local t=floors.stats()
        say(('Ground: %d cached, %d sampled, %d deferred, %d missed this frame.'):format(t.cached,t.queries,t.pending,t.failed))
        local m=renderer.stats()
        say(('Meshes since cache reset: %d rebuilt, %d reused; %.2f MiB retained.'):format(m.builds,m.hits,m.bytes/1048576))
        say(profile.status())
        return
    end
    profile.stop('cancelled by command')
    if cmd == 'reload' then reload_data(); say('Monster data will reload on the next world scene.'); return end
    if cmd == 'retry' then fault = nil; invalidate(); say('Renderer retry requested.'); return end
    if cmd == 'on' or cmd == 'show' then s.enabled[1] = true
    elseif cmd == 'off' or cmd == 'hide' then s.enabled[1] = false; unhook(); renderer.release(camera); camera = nil
    elseif cmd == 'all' or cmd == 'target' then s.mode[1], s.enabled[1] = cmd, true
    else
        say('/swaggro [config|on|off|all|target|status|reload|retry|profile]')
        return
    end
    settings.save(); dirty_at = nil
    say((s.enabled[1] and 'Enabled' or 'Disabled') .. ' (' .. s.mode[1] .. ').')
end)
