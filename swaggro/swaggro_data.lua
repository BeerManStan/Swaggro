-- Only the embedded Phoenix snapshot supplies monster definitions.
local catalog = require('swaggro_catalog')
local M = {}

function M.load(zone)
    if type(zone) ~= 'number' or zone <= 0 or zone ~= math.floor(zone) then
        return {}, 'Waiting for a zone.'
    end
    local phoenix, known, max_radius = catalog.zone(zone)
    return {Phoenix=phoenix, MaxLinkRadius=max_radius},
        ('Phoenix %s: %d spawn definitions for zone %d.'):format(catalog.revision:sub(1,10), known, zone)
end

return M
