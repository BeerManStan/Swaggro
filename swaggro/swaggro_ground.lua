-- Guarded client floor query, adapted from SQLCommit/ZoneLines ground.lua.
-- See THIRD_PARTY_NOTICES.md. No hooks/patches or network activity.
local ffi, bit = require('ffi'), require('bit')
local profile = require('swaggro_profile')
local M = {}
local mem = ashita and ashita.memory
local SIG = 'D9442408538B442414568B5C2414578B7C242057' ..
    '50D91FD944241CD825????????53518BF18B4C2420D91C24518BCEE84CFFFFFF84C07521D9442414D805????????' ..
    '8B5424105768000070C153518BCED91C2452E827FFFFFF5F5E5BC21400'
local HEAD = { 0x83, 0xEC, 0x24, 0x8B, 0x44, 0x24, 0x28, 0x81, 0xC1, 0x78, 0x01, 0, 0 }
local MGR, HIT_PTR, HIT_META, META_N = 0x178, 0x1807C, 0x3413C, 0x24
ffi.cdef('typedef int32_t (__thiscall* swaggro_floor_fn)(void*, float, float, float, float, float*);')
local fn, zone_var, state, visible_at = nil, 0, 0, nil
local status = 'Waiting for the zone to settle.'
local out, keep = ffi.new('float[1]'), ffi.new('uint8_t[?]', META_N)
local function off(why) state, status = -1, why .. ' Using flat shapes.' end
local function resolve()
    if not ffi.abi('32bit') or not mem or not mem.get_base or not mem.find then
        return off('Client floor query unavailable.')
    end
    local base, size = mem.get_base('FFXiMain.dll') or 0, mem.get_size('FFXiMain.dll') or 0
    if base == 0 or size == 0 then return off('FFXiMain.dll unavailable.') end
    local hit = mem.find('FFXiMain.dll', 0, SIG, 0, 0) or 0
    if hit == 0 or mem.find('FFXiMain.dll', 0, SIG, 0, 1) ~= 0 then return off('Floor signature not unique.') end
    local callee = hit + 0x2F + 5 + mem.read_int32(hit + 0x30)
    if callee < base or callee + #HEAD > base + size then return off('Floor callee outside image.') end
    for k = 1, #HEAD do
        if mem.read_uint8(callee + k - 1) ~= HEAD[k] then return off('Floor callee differs.') end
    end
    local ca, cb = mem.read_uint32(hit + 0x1D), mem.read_uint32(hit + 0x3E)
    if ca ~= cb or ca < base or ca + 4 > base + size or math.abs(mem.read_float(ca) - 0.51) > 1e-6 then
        return off('Floor constant differs.')
    end
    local p, var, agree, other = ffi.cast('const uint8_t*', base), 0, 0, 0
    for i = 6, size - 5 do
        if p[i] == 0xE8 and i + 5 + ffi.cast('const int32_t*', p + i + 1)[0] == hit - base then
            for j = i - 6, math.max(0, i - 40), -1 do
                if p[j] == 0x8B and p[j + 1] == 0x0D then
                    local imm = tonumber(ffi.cast('const uint32_t*', p + j + 2)[0])
                    if agree == 0 then var = imm end
                    if imm == var then agree = agree + 1 else other = other + 1 end
                    break
                end
            end
        end
    end
    if agree < 3 or other ~= 0 or var < base or var + 4 > base + size then return off('Floor zone pointer ambiguous.') end
    fn, zone_var, state = ffi.cast('swaggro_floor_fn', hit), var, 1
    status = 'Terrain following ready.'
end

local function query(zone, x, y, z)
    local started=profile.begin()
    local m = zone + MGR
    local hp = ffi.cast('uint32_t*', m + HIT_PTR)
    local saved = hp[0]
    ffi.copy(keep, ffi.cast('void*', m + HIT_META), META_N)
    local r = fn(ffi.cast('void*', zone), x, y, z, 50, out)
    -- The engine query changes collision scratch results. Restore those bytes.
    hp[0] = saved
    ffi.copy(ffi.cast('void*', m + HIT_META), keep, META_N)
    profile.finish('ground_query',started)
    if bit.band(r, 0xFF) ~= 0 then return tonumber(out[0]) end
end

function M.hold() visible_at = nil end
function M.available(visible)
    if state == 0 then
        local ok, err = pcall(resolve)
        if not ok then off('Floor resolver failed: ' .. tostring(err)) end
    end
    if state ~= 1 then return false end
    if not visible then visible_at = nil; return false end
    if not visible_at then visible_at = os.clock() end
    return os.clock() - visible_at >= 1
end
function M.status()
    if state == 1 and (not visible_at or os.clock()-visible_at < 1) then return 'Waiting for the zone to settle.' end
    return status
end
function M.at(x, expect, z)
    if state ~= 1 or not visible_at or os.clock() - visible_at < 1 then return nil end
    local zone = mem.read_uint32(zone_var)
    if not zone or zone < 0x10000 then return nil end
    local low = query(zone, x, expect - 0.5, z)
    if low and math.abs(low - expect) <= 2 then return low end
    local high = query(zone, x, expect - 3, z)
    local y = low
    if high and (not low or math.abs(high - expect) < math.abs(low - expect)) then y = high end
    if y and y == y and math.abs(y - expect) <= 6 then return y end
end
return M
