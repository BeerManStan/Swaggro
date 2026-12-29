-- Offline public-source profile; never presented as live server telemetry.
local profile = require('swaggro_phoenix')
local detection = require('swaggro_detection')
local M = { revision = profile.revision, profile = profile }
function M.resolve(id, name, zone, kind, o)
    if not o.phoenix_ranges then return o[kind .. '_range'], 'Manual', nil end
    if kind=='blood' or kind=='ability' then
        return detection[kind..'_range'], 'Public detection rule', detection.source
    end
    local row = profile.monsters[id]
    if row and (row.name ~= name or row.zone ~= zone) then row = nil end
    if row and row[kind] then return row[kind], 'Public override', row.source end
    if row and row.uncertain and row.uncertain:find(kind, 1, true) then
        return profile.defaults[kind], 'Dynamic / default estimate', row.source
    end
    return profile.defaults[kind], 'Public default estimate', nil
end
return M
