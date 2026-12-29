-- Public Phoenix rules, separate from the older per-monster range snapshot.
local M = {
    revision = 'f92bda6e362aa0601243b1a0e5ddd86dc42672f7',
    blood_range = 20, ability_range = 20, blood_hp = 75,
    labels = {sight='Sight', sound='Sound', magic='Magic', blood='Blood', ability='JA / WS'},
}
M.source = 'https://github.com/phoenixffxi/Phoenix/blob/' .. M.revision ..
    '/src/map/ai/controllers/mob_controller.cpp#L956-L1029'
function M.label(shape)
    if shape.true_detection and shape.kind=='sight' then return 'True sight' end
    if shape.true_detection and shape.kind=='sound' then return 'True hearing' end
    return M.labels[shape.kind] or shape.kind
end
function M.condition(kind)
    if kind=='blood' then return 'HP below 75%' end
    if kind=='ability' then return 'Job ability or weapon skill' end
    if kind=='magic' then return 'Casting a spell with an MP cost' end
end
function M.dim_reason(kind, true_detection, context)
    if not context then return end
    if kind=='blood' and type(context.hp)=='number' and context.hp>=M.blood_hp then return 'HP at least 75%' end
    if not true_detection then
        if kind=='sight' and context.invisible==true then return 'Invisible active' end
        if kind=='sound' and context.sneak==true then return 'Sneak active' end
    end
end
return M
