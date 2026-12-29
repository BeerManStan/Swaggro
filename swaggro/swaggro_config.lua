local core = require('swaggro_core')
local M = {}
M.colors = { sight = {255/255,170/255,55/255}, true_sight = {230/255,90/255,1}, sound = {65/255,195/255,1}, magic = {100/255,235/255,135/255},
    blood = {1,75/255,105/255}, ability = {205/255,175/255,1} }
function M.defaults()
    local d = T{
        schema = 0, enabled = T{true}, mode = T{'all'}, sight = T{true}, sound = T{true}, magic = T{true},
        sight_range = T{15}, sound_range = T{8}, magic_range = T{20}, angle = T{90}, phoenix_ranges = T{true},
        blood = T{true}, ability = T{true}, blood_range = T{20}, ability_range = T{20},
        nearby_outline = T{false}, labels = T{true}, links = T{true}, context_dim = T{false}, dim_opacity = T{0.25},
        lock_panel = T{false}, link_lines = T{false}, link_line_color = T{1,0.58,0.16}, link_line_opacity = T{0.95},
        hold_key = T{0}, hold_ctrl = T{false}, hold_alt = T{false}, hold_shift = T{false},
        distance = T{50}, height = T{12}, max_monsters = T{32},
        fill = T{0.12}, outline = T{0.7}, lift = T{0.12}, scene = T{2},
        terrain = T{true}, terrain_spacing = T{1.25}, terrain_budget = T{192},
    }
    for kind,c in pairs(M.colors) do
        d[kind .. '_color'] = T{c[1],c[2],c[3]}
        d[kind .. '_fill'] = T{0.12}
        d[kind .. '_outline'] = T{0.7}
    end
    return d
end
function M.migrate(s)
    -- Additive settings also apply to profiles already on the latest schema.
    local defaults = M.defaults()
    for key,value in pairs(defaults) do if s[key]==nil then s[key]=value end end
    local schema=tonumber(s.schema) or 0
    if schema >= 4 then return end
    -- settings.load merges defaults first; schema zero identifies old profiles.
    if schema < 2 then
        for kind in pairs(M.colors) do
            s[kind .. '_fill'][1] = core.clamp(s.fill[1], 0.12, 0, 1)
            s[kind .. '_outline'][1] = core.clamp(s.outline[1], 0.7, 0, 1)
        end
        if s.sight_range[1] ~= 15 or s.sound_range[1] ~= 8 or s.angle[1] ~= 90 then s.phoenix_ranges[1] = false end
    end
    s.schema = 4
end
function M.reset_colors(s)
    local defaults=M.defaults()
    for i=1,3 do s.link_line_color[i]=defaults.link_line_color[i] end
    s.link_line_opacity[1]=defaults.link_line_opacity[1]
    for kind,c in pairs(M.colors) do
        for i=1,3 do s[kind .. '_color'][i] = c[i] end
        s[kind .. '_fill'][1], s[kind .. '_outline'][1] = 0.12,0.7
    end
end
return M
