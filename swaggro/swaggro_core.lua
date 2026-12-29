-- Host-independent detection, selection, and world geometry.
local M = {}
local bit = require('bit')
local detection = require('swaggro_detection')

function M.finite(n)
    return type(n) == 'number' and n == n and math.abs(n) < math.huge
end

function M.clamp(n, fallback, low, high)
    if not M.finite(n) then n = fallback end
    return math.max(low, math.min(high, n))
end

function M.options(s)
    local function number(key, fallback, low, high)
        return M.clamp(s[key] and s[key][1], fallback, low, high)
    end
    local o = {
        enabled = s.enabled[1] == true,
        mode = s.mode[1] == 'target' and 'target' or 'all',
        sight = s.sight[1] == true, sound = s.sound[1] == true,
        magic = s.magic and s.magic[1] == true,
        blood = s.blood and s.blood[1] == true, ability = s.ability and s.ability[1] == true,
        blood_range = number('blood_range', 20, 1, 100), ability_range = number('ability_range', 20, 1, 100),
        nearby_outline = s.nearby_outline and s.nearby_outline[1] == true,
        context_dim = s.context_dim and s.context_dim[1] == true,
        dim_opacity = number('dim_opacity', .25, .1, 1),
        sight_range = number('sight_range', 15, 1, 100),
        sound_range = number('sound_range', 8, 1, 100),
        magic_range = number('magic_range', 20, 1, 100),
        phoenix_ranges = s.phoenix_ranges and s.phoenix_ranges[1] == true,
        terrain = s.terrain and s.terrain[1] == true,
        terrain_spacing = number('terrain_spacing', 1.25, 0.75, 3),
        terrain_budget = math.floor(number('terrain_budget', 192, 32, 512)),
        angle = number('angle', 90, 20, 180),
        distance = number('distance', 50, 5, 100),
        height = number('height', 12, 1, 50),
        max_monsters = math.floor(number('max_monsters', 32, 1, 64)),
        fill = number('fill', 0.12, 0, 0.5),
        outline = number('outline', 0.7, 0.1, 1),
        lift = number('lift', 0.12, 0.01, 1),
        scene = math.floor(number('scene', 2, 1, 8)),
    }
    o.styles = {}
    for kind,c in pairs({ sight = {255,170,55}, true_sight = {230,90,255}, sound = {65,195,255}, magic = {100,235,135},
        blood = {255,75,105}, ability = {205,175,255} }) do
        local color, saved = {}, s[kind .. '_color'] or {}
        for i=1,3 do color[i] = math.floor(M.clamp(saved[i], c[i]/255, 0, 1)*255+0.5) end
        o.styles[kind] = { color = color, fill = number(kind .. '_fill', o.fill, 0, 1),
            outline = number(kind .. '_outline', o.outline, 0, 1) }
    end
    return o
end

function M.lookup(db, name, server_id)
    local known=db.Phoenix and db.Phoenix[server_id]
    if known and known.Aliases[name] then return known end
    return nil
end

function M.detection(info)
    if type(info) ~= 'table' or info.Aggro ~= true then return false, false, false, false, false, false end
    return info.Sight == true or info.TrueSight == true,
        info.Sound == true or info.TrueSound == true or info.TrueHearing == true,
        info.TrueSight == true, info.Magic == true, info.Blood == true, info.JA == true
end

local function index_ok(i)
    return M.finite(i) and i >= 1 and i < 0x900 and i == math.floor(i)
end

function M.collect(entity, player_index, target, db, o)
    local result, stats = {}, { unknown = 0, eligible = 0, shown = 0 }
    if not o.enabled or not index_ok(player_index) then return result, stats end
    local px, py, pz = entity:GetLocalPositionX(player_index),
        entity:GetLocalPositionY(player_index), entity:GetLocalPositionZ(player_index)
    if not M.finite(px) or not M.finite(py) or not M.finite(pz) then return result, stats end
    local candidates = {}
    local function consider(i)
        if i == player_index then return end
        local sid = entity:GetServerId(i)
        if not M.finite(sid) or sid <= 0 or sid >= 0x4000000 then return end
        if bit.band(entity:GetSpawnFlags(i) or 0, 0x10) == 0 then return end
        if bit.band(entity:GetRenderFlags0(i) or 0, 0x4000) ~= 0 then return end
        local hp, status = entity:GetHPPercent(i), entity:GetStatus(i)
        if not M.finite(hp) or hp <= 0 or status == 2 or status == 3 then return end
        local x, y, z = entity:GetLocalPositionX(i), entity:GetLocalPositionY(i), entity:GetLocalPositionZ(i)
        if not M.finite(x) or not M.finite(y) or not M.finite(z) then return end
        local dist2 = (x - px)^2 + (y - py)^2
        if dist2 > o.distance^2 or math.abs(z - pz) > o.height then return end
        local info = M.lookup(db, entity:GetName(i), sid)
        if not info then stats.unknown = stats.unknown + 1; return end
        local sight, sound, true_sight, magic, blood, ability = M.detection(info)
        sight, sound, magic = sight and o.sight, sound and o.sound, magic and o.magic
        blood, ability = blood and o.blood, ability and o.ability
        local yaw
        if sight then
            yaw = entity:GetLocalPositionYaw(i)
            if not M.finite(yaw) then sight = false end
        end
        if not sight and not sound and not magic and not blood and not ability then return end
        candidates[#candidates + 1] = { index = i, serverid = sid, name = entity:GetName(i), x = x, y = y, z = z, yaw = yaw,
            sight = sight, sound = sound, magic = magic, blood = blood, ability = ability,
            detection_source=info.DetectionSource, detection_conditional=info.DetectionConditional,
            true_sight = true_sight, true_sound = info.TrueSound==true or info.TrueHearing==true, dist2 = dist2 }
    end
    if o.mode == 'target' then
        if index_ok(target) then consider(target) end
    elseif o.indices then
        local found=false
        for _,i in ipairs(o.indices) do
            consider(i); found=found or i==target
        end
        -- A newly spawned target is immediate, even between discovery scans.
        if not found and index_ok(target) then consider(target) end
    else
        for i = 1, 0x8FF do consider(i) end
    end
    -- Include the current target first, then nearest monsters; stable ties avoid flicker.
    table.sort(candidates, function(a, b)
        if (a.index == target) ~= (b.index == target) then return a.index == target end
        if a.dist2 == b.dist2 then return a.index < b.index end
        return a.dist2 < b.dist2
    end)
    stats.eligible = #candidates
    for i = 1, math.min(#candidates, o.max_monsters) do
        local m = candidates[i]
        stats.shown = stats.shown + 1
        local function add(kind, radius, angle, style)
            local source, detail = 'Manual', nil
            if o.resolve_range then radius, source, detail = o.resolve_range(m.serverid, m.name, kind, o) end
            local true_detection=(kind=='sight' and m.true_sight) or (kind=='sound' and m.true_sound) or false
            -- Some data sets only record a TrueSight flag for true detection.
            -- Be conservative about dimming sound when any true flag is known.
            local reason=o.context_dim and detection.dim_reason(kind,true_detection or m.true_sight or m.true_sound,o.context) or nil
            local opacity=reason and o.dim_opacity or 1
            local fill=(o.nearby_outline and m.index~=target) and 0 or style.fill
            result[#result + 1] = { kind = kind, x = m.x, y = m.y, z = m.z,
                yaw = m.yaw or 0, radius = radius, angle = angle, color = style.color,
                fill = fill*opacity, outline = style.outline*opacity, index = m.index, name = m.name,
                true_detection = true_detection, dim_reason = reason,
                detection_source=m.detection_source, detection_conditional=m.detection_conditional,
                range_source = source, range_detail = detail }
        end
        if m.sound then add('sound', o.sound_range, 360, o.styles.sound) end
        if m.magic then add('magic', o.magic_range, 360, o.styles.magic) end
        if m.blood then add('blood', o.blood_range, 360, o.styles.blood) end
        if m.ability then add('ability', o.ability_range, 360, o.styles.ability) end
        if m.sight then
            add('sight', o.sight_range, o.phoenix_ranges and 90 or o.angle, o.styles[m.true_sight and 'true_sight' or 'sight'])
        end
    end
    return result, stats
end

-- Emit triangle-list fills and line-list borders in Direct3D world coordinates.
-- Ashita horizontal X/Y -> D3D X/Z; Ashita Z -> D3D Y (negative is upward).
function M.geometry(shape, lift, triangle, line)
    -- An even count includes the exact facing direction at the full radius.
    local circle = shape.kind ~= 'sight'
    local segments = circle and 64 or 2 * math.ceil(shape.angle / 12)
    local arc = math.rad(shape.angle)
    local start = circle and 0 or -shape.yaw - arc / 2
    local x, y, z = shape.x, shape.z - lift, shape.y
    local ax, az = x + math.cos(start) * shape.radius, z + math.sin(start) * shape.radius
    local first_x, first_z = ax, az
    for i = 1, segments do
        local theta = start + arc * i / segments
        local bx, bz = x + math.cos(theta) * shape.radius, z + math.sin(theta) * shape.radius
        triangle(x, y, z, ax, y, az, bx, y, bz)
        line(ax, y, az, bx, y, bz)
        ax, az = bx, bz
    end
    if shape.kind == 'sight' then
        line(x, y, z, first_x, y, first_z)
        line(x, y, z, ax, y, az)
    end
end

return M
