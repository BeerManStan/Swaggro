-- Opt-in live measurements. No device queries, disk writes or clocks while idle.
-- Timings are CPU wall time (including driver waits), NOT GPU execution time.
local M = { active=false, mode='normal' }
local clock, notify, writer, output_root
local session, phase, last_present, phase_start, frame = nil,nil,nil,nil,{}
local stages = { 'begin_scene', 'discover', 'links', 'link_lines', 'collect', 'context', 'legend', 'capture', 'visibility', 'hook_lifecycle', 'composite_check', 'native_queue',
    'flush', 'terrain', 'ground_query', 'renderer', 'state_save', 'state_setup',
    'mesh', 'native_prepare', 'native_snapshot', 'native_detail', 'native_build', 'stage_copy', 'draw_submit', 'state_restore' }
local counters = { 'shapes', 'shapes_sight', 'shapes_sound', 'shapes_magic', 'shapes_blood', 'shapes_ability',
    'visible_shapes', 'culled_shapes', 'drawn', 'link_arcs', 'hook_calls', 'hook_idle_calls', 'hook_checks',
    'native_hook_arms', 'native_hook_events', 'native_hook_checks', 'native_completed_frames', 'ground_queries',
    'ground_misses', 'mesh_builds', 'mesh_reuses', 'triangles', 'lines', 'draw_calls',
    'terrain_fields_created', 'terrain_full_resets', 'terrain_nodes_invalidated', 'terrain_detail_recycles', 'terrain_details_reused',
    'native_grids_created', 'native_grid_resets', 'native_nodes_requested', 'native_passes' }
local function default_clock()
    local ffi = require('ffi')
    ffi.cdef[[int __stdcall QueryPerformanceCounter(int64_t*);
        int __stdcall QueryPerformanceFrequency(int64_t*);]]
    local kernel = ffi.load('kernel32')
    local counter, frequency = ffi.new('int64_t[1]'),ffi.new('int64_t[1]')
    assert(kernel.QueryPerformanceFrequency(frequency)~=0, 'Performance clock unavailable')
    local scale=1000/tonumber(frequency[0])
    return function() kernel.QueryPerformanceCounter(counter); return tonumber(counter[0])*scale end
end
local function metric() return { sum=0,max=0,min=math.huge,values={} } end
local function add(m,v)
    m.sum=m.sum+v; m.max=math.max(m.max,v); m.min=math.min(m.min,v)
    -- Bound report memory even with an uncapped or stalled client.
    if #m.values<20000 then m.values[#m.values+1]=v end
end
local function p95(m)
    if #m.values==0 then return 0 end
    table.sort(m.values); return m.values[math.ceil(#m.values*.95)]
end
local function make_phase(mode)
    local p={mode=mode,frames=0,with_shapes=0,metrics={frame_ms=metric()}}
    for _,k in ipairs(stages) do p.metrics[k]=metric() end
    for _,k in ipairs(counters) do p.metrics[k]=metric() end
    return p
end
local function reset_frame() for k in pairs(frame) do frame[k]=0 end end
function M.configure(o)
    assert(not M.active, 'Cannot configure a running profile')
    clock,notify,writer,output_root=o.clock,o.notify,o.write,o.root
    if output_root and not output_root:match('[\\/]$') then output_root=output_root..'/' end
end
function M.begin() if M.active then return clock() end end
function M.finish(name,started)
    if M.active and started then frame[name]=(frame[name] or 0)+math.max(0,clock()-started) end
end
function M.count(name,n) if M.active then frame[name]=(frame[name] or 0)+(n or 1) end end
function M.metadata(name,value) if session then session.metadata[name]=value end end
function M.report(reason)
    if not session then return 'No profile captured.' end
    local lines={ 'Swaggro live profile', 'Result: '..(reason or session.reason or 'running'),
        'Times: CPU wall milliseconds, including driver waits; not GPU timings.',
        'Nested timings: begin_scene includes links/discover/collect/capture/visibility and some hook_lifecycle. Links may include discovery. Flush includes terrain/renderer.',
        'terrain includes ground_query. The renderer includes state, mesh, link_lines, stage_copy and draw_submit.',
        'link_lines includes its staging copies. link_arcs counts emitted arcs separately from aggro shapes.',
        'mesh includes native_prepare/native_build when using the native backend.',
        'native_prepare includes native_snapshot and native_detail (grid refresh and requested-height filling).',
        'Do not sum parent and child timings. Frame time includes the game and other addons.',
        'baseline: Swaggro work off; hooks: selection/camera/hook only; nodraw: full CPU work and state, no draw calls;',
        'flat: no terrain following; full: normal backend; lua: force Lua meshes. Warmup frames excluded.',
        'legacy_cache: same native DLL with whole-field invalidation, string-key reads and old detail preparation.',
        'legacy_render: v0.4.1 hook lifetime and no camera culling; legacy_hooks: old hook lifetime only;',
        'unculled: camera culling off only. Geometry quality/settings unchanged in these comparisons.',
        'legacy_pipeline: EndScene callback removal and legacy input preparation; legacy_callbacks: EndScene removal only;',
        'legacy_prepare: old input loop and fresh detail records. All retain the same DLL, camera filtering and geometry rules.',
        'legacy_bridge: Lua callbacks and rendering. Full uses the native renderer.',
        'Native begin_scene includes native_queue (terrain/mesh/staging); native polling/state/draw time is outside Lua timers.',
        'Bridge baseline retains the loaded plugin with its queue disarmed. No plugin events are used for native drawing.',
        'Callbacks before Lua dispatch and asynchronous GPU work are outside stage timers.',
        'Percentiles use at most the first 20000 measured frames in each phase.' }
    local keys={}; for k in pairs(session.metadata) do keys[#keys+1]=k end; table.sort(keys)
    for _,k in ipairs(keys) do lines[#lines+1]=k..': '..tostring(session.metadata[k]):gsub('[\r\n]',' ') end
    lines[#lines+1]='phase\tmode\tframes\tframes_with_shapes\tfps\tmetric\tmean\tp95\tmax\tmin'
    local names={'frame_ms'}; for _,k in ipairs(stages) do names[#names+1]=k end
    for _,k in ipairs(counters) do names[#names+1]=k end
    for i,p in ipairs(session.phases) do
        for _,k in ipairs(names) do
            local m=p.metrics[k]
            lines[#lines+1]=('%d\t%s\t%d\t%d\t%.3f\t%s\t%.6f\t%.6f\t%.6f\t%.6f'):format(
                i,p.mode,p.frames,p.with_shapes,p.metrics.frame_ms.sum>0 and 1000*p.frames/p.metrics.frame_ms.sum or 0,
                k,p.frames>0 and m.sum/p.frames or 0,p95(m),m.max,p.frames>0 and m.min or 0)
        end
    end
    return table.concat(lines,'\n')..'\n'
end
local function save(report)
    if writer then return writer(report) end
    local base=(output_root or './')..'swaggro-profile-'..os.date('%Y%m%d-%H%M%S')
    local path=base..'.txt'
    for i=1,100 do
        local exists=io.open(path,'rb')
        if not exists then break end
        exists:close(); path=base..'-'..i..'.txt'
        if i==100 then return nil,'Too many reports with this timestamp' end
    end
    local f,err=io.open(path,'wb'); if not f then return nil,err end
    local ok,write_err=f:write(report); local closed,close_err=f:close()
    if not ok or not closed then return nil,write_err or close_err end
    return path
end
function M.stop(reason)
    if not M.active then return end
    M.active,M.mode=false,'normal'
    session.reason=reason or 'stopped'
    local ok,path,err=pcall(save,M.report(session.reason))
    if not ok then err,path=path,nil end
    session.path=path
    if notify then
        notify('Profile '..session.reason..'. Normal display restored.')
        notify(path and ('Report saved: '..path) or ('Could not save report: '..tostring(err)))
    end
    return path,err
end
function M.start(metadata,options)
    if M.active then return false,'A profile is already running.' end
    if not clock then
        local ok,result=pcall(default_clock)
        if not ok then return false,tostring(result) end
        clock=result
    end
    options=options or {}
    session={metadata=metadata or {},phases={},sequence=options.sequence or
        {'baseline','full','nodraw','hooks','flat','full','baseline'},
        warmup=options.warmup or 2000,duration=options.duration or 10000}
    local jitlib=require('jit')
    session.metadata.jit_enabled=jitlib.status()
    session.metadata.jit_version=jitlib.version
    session.metadata.arch=jitlib.arch
    session.metadata.warmup_ms=session.warmup
    session.metadata.measure_ms=session.duration
    local start=clock(); for _=1,1000 do clock() end
    session.metadata.clock_call_us=(clock()-start)
    phase=make_phase(session.sequence[1]); session.phases[1]=phase
    M.active,M.mode=true,phase.mode
    phase_start,last_present=clock(),nil; reset_frame()
    if notify then notify(('Profile started (about %d seconds). Keep camera/player still near highlights; /swaggro profile stop cancels.'):format(
        #session.sequence*(session.warmup+session.duration)/1000)) end
    return true
end
function M.status()
    if M.active then return ('Profile %d/%d: %s (%d measured frames).'):format(#session.phases,#session.sequence,M.mode,phase.frames) end
    return session and ('Last profile: '..(session.path or session.reason or 'unsaved')) or 'Profiler idle.'
end
function M.present()
    if not M.active then return end
    local now=clock()
    -- Discard the interval crossing the warmup boundary, including the first frame.
    if last_present and last_present-phase_start>=session.warmup then
        phase.frames=phase.frames+1
        add(phase.metrics.frame_ms,math.max(0,now-last_present))
        if (frame.shapes or 0)>0 then phase.with_shapes=phase.with_shapes+1 end
        for _,k in ipairs(stages) do add(phase.metrics[k],frame[k] or 0) end
        for _,k in ipairs(counters) do add(phase.metrics[k],frame[k] or 0) end
    end
    last_present=now; reset_frame()
    if now-phase_start>=session.warmup+session.duration then
        local next_mode=session.sequence[#session.phases+1]
        if not next_mode then M.stop('complete'); return true end
        phase=make_phase(next_mode); session.phases[#session.phases+1]=phase
        M.mode=next_mode; phase_start,last_present=now,nil
        if notify then notify(('Profile %d/%d: %s.'):format(#session.phases,#session.sequence,next_mode)) end
        return true
    end
end
return M
