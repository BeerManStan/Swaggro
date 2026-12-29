local imgui = require('imgui')
local config = require('swaggro_config')
local ranges = require('swaggro_ranges')
local detection = require('swaggro_detection')
local controls = require('swaggro_controls')
local bit = require('bit')
local M, tab = {}, 'Display'
local function rgb(hex, a)
    return {tonumber(hex:sub(1,2),16)/255,tonumber(hex:sub(3,4),16)/255,tonumber(hex:sub(5,6),16)/255,a or 1}
end
local C = { bg=rgb('101c22',.97), surface=rgb('192b32'), raised=rgb('223b43'), accent=rgb('287f80'),
    hover=rgb('349b98'), text=rgb('edf6f3'), muted=rgb('9bb5b8'), border=rgb('7ab5ba',.23),
    gold=rgb('e5bc75'), success=rgb('78cdb4') }
local colors = {
    {ImGuiCol_WindowBg,C.bg},{ImGuiCol_Text,C.text},{ImGuiCol_TextDisabled,C.muted},
    {ImGuiCol_TitleBg,C.surface},{ImGuiCol_TitleBgActive,C.raised},{ImGuiCol_Border,C.border},
    {ImGuiCol_Separator,C.border},{ImGuiCol_FrameBg,C.surface},{ImGuiCol_FrameBgHovered,C.raised},
    {ImGuiCol_FrameBgActive,C.raised},{ImGuiCol_Button,C.accent},{ImGuiCol_ButtonHovered,C.hover},
    {ImGuiCol_ButtonActive,C.accent},{ImGuiCol_Header,C.raised},{ImGuiCol_HeaderHovered,C.accent},
    {ImGuiCol_HeaderActive,C.hover},{ImGuiCol_CheckMark,C.success},{ImGuiCol_SliderGrab,C.success},
    {ImGuiCol_SliderGrabActive,C.hover},{ImGuiCol_ScrollbarBg,C.bg},{ImGuiCol_ScrollbarGrab,C.raised},
}
local styles = {
    {ImGuiStyleVar_WindowRounding,8},{ImGuiStyleVar_FrameRounding,4},
    {ImGuiStyleVar_WindowPadding,{16,14}},{ImGuiStyleVar_ItemSpacing,{8,8}},
    {ImGuiStyleVar_FramePadding,{8,5}},
}
local function text(value, color)
    if color then imgui.PushStyleColor(ImGuiCol_Text,color) end
    imgui.PushTextWrapPos(0); imgui.TextUnformatted(value); imgui.PopTextWrapPos()
    if color then imgui.PopStyleColor() end
end
local function choice(label, selected, width)
    imgui.PushStyleColor(ImGuiCol_Button,selected and C.accent or C.surface)
    imgui.PushStyleColor(ImGuiCol_Text,selected and C.text or C.muted)
    local clicked = imgui.Button(label,{width,0})
    imgui.PopStyleColor(2)
    return clicked
end
local function heading(label) imgui.Spacing(); text(label,C.gold) end

function M.draw(s, open, info, actions)
    if not open[1] then return false end
    for _,v in ipairs(colors) do imgui.PushStyleColor(v[1],v[2]) end
    for _,v in ipairs(styles) do imgui.PushStyleVar(v[1],v[2]) end
    imgui.SetNextWindowSize({720,610},ImGuiCond_FirstUseEver)
    imgui.SetNextWindowSizeConstraints({680,410},{1100,1000})
    local dirty = false
    local function change(v) dirty = v or dirty end
    if imgui.Begin('Swaggro###swaggro_settings',open) then
        local width = imgui.GetContentRegionAvail()
        text('SWAGGRO  /  ' .. addon.version,C.gold)
        text('See the reach. Choose your approach.',C.muted)
        change(imgui.Checkbox('Show aggro areas',s.enabled))
        imgui.SameLine()
        text(s.enabled[1] and (tostring(info.stats.shown) .. ' monsters in view') or 'Paused',C.muted)
        imgui.Separator()
        for i,name in ipairs({'Display','Appearance','Ranges','Controls','Advanced'}) do
            if i>1 then imgui.SameLine() end
            if choice(name,tab==name,(width-32)/5) then tab=name end
        end
        imgui.Spacing()
        if tab=='Display' then
            heading('SHOW AREAS FOR')
            if choice('Nearby monsters',s.mode[1]=='all',(width-8)/2) then s.mode[1]='all'; dirty=true end
            imgui.SameLine()
            if choice('My target',s.mode[1]=='target',(width-8)/2) then s.mode[1]='target'; dirty=true end
            change(imgui.Checkbox('Nearby outlines / filled target',s.nearby_outline))
            text('Nearby monsters use borders only. Your target keeps its configured fill and border opacity.',C.muted)
            change(imgui.Checkbox('Show target detection labels',s.labels))
            if s.labels[1] then
                change(imgui.Checkbox('Lock target panel',s.lock_panel))
                text('Drag the title bar to move the panel. Lock it to let clicks pass through while settings are closed.',C.muted)
                change(imgui.Checkbox('Show possible links',s.links))
                if s.links[1] then
                    text('Lists nearby helpers in the target panel, even for passive monsters. Distance and compass direction are measured from your target. Walls and server behavior can change the result.',C.muted)
                end
            end
            change(imgui.Checkbox('Draw link lines',s.link_lines))
            text('Connect your target to every possible helper, even with labels hidden. Adjust the lines under Appearance.',C.muted)
            heading('DETECTION TYPES')
            change(imgui.Checkbox('Sight and true-sight cones',s.sight))
            change(imgui.Checkbox('Sound circles',s.sound))
            change(imgui.Checkbox('Magic circles',s.magic))
            change(imgui.Checkbox('Blood circles',s.blood))
            change(imgui.Checkbox('JA / WS circles',s.ability))
            text('Magic circles show potential detection reach while casting spells that have an MP cost.',C.muted)
            text('Blood: HP below 75%. JA / WS: using a job ability or weapon skill.',C.muted)
            heading('GROUND & VISIBILITY')
            change(imgui.Checkbox('Follow terrain',s.terrain))
            text('Drape areas over slopes and uneven ground. Shapes appear at full size while the ground detail refines.',C.muted)
            imgui.SetNextItemWidth(width*.55)
            change(imgui.SliderInt('Show within (yalms)',s.distance,5,100))
            imgui.SetNextItemWidth(width*.55)
            change(imgui.SliderInt('Maximum monsters',s.max_monsters,1,64))
            text('Your target takes priority, followed by the nearest monsters.',C.muted)
            heading('WHAT THE AREAS MEAN')
            text('Known aggro types remain visible even when you outlevel a monster or use stealth. These areas estimate detection reach; they do not predict whether a monster will attack.',C.muted)
        elseif tab=='Appearance' then
            text('Each detection type has its own color and opacity. Changes appear immediately.',C.muted)
            for _,item in ipairs({{'sight','SIGHT'},{'true_sight','TRUE SIGHT'},{'sound','SOUND / TRUE HEARING'},
                {'magic','MAGIC'},{'blood','BLOOD'},{'ability','JA / WS'}}) do
                local key,label=item[1],item[2]
                imgui.PushID(key)
                heading(label)
                imgui.SetNextItemWidth(width*.55)
                change(imgui.ColorEdit3('Color',s[key..'_color'],ImGuiColorEditFlags_NoInputs))
                imgui.SetNextItemWidth(width*.55)
                change(imgui.SliderFloat('Fill opacity',s[key..'_fill'],0,1,'%.2f'))
                imgui.SetNextItemWidth(width*.55)
                change(imgui.SliderFloat('Border opacity',s[key..'_outline'],0,1,'%.2f'))
                imgui.PopID()
            end
            heading('LINK LINES')
            imgui.SetNextItemWidth(width*.55)
            change(imgui.ColorEdit3('Line color',s.link_line_color,ImGuiColorEditFlags_NoInputs))
            imgui.SetNextItemWidth(width*.55)
            change(imgui.SliderFloat('Line opacity',s.link_line_opacity,0,1,'%.2f'))
            imgui.Spacing()
            if imgui.Button('Restore appearance defaults') then config.reset_colors(s); dirty=true end
        elseif tab=='Ranges' then
            heading('RANGE SOURCE')
            if choice('Phoenix profile',s.phoenix_ranges[1],(width-8)/2) then s.phoenix_ranges[1]=true; dirty=true end
            imgui.SameLine()
            if choice('Manual distances',not s.phoenix_ranges[1],(width-8)/2) then s.phoenix_ranges[1]=false; dirty=true end
            if s.phoenix_ranges[1] then
                text('Uses a local snapshot of Phoenix public source, including species settings and static monster overrides.',C.muted)
                heading('DEFAULT REACH')
                text('Sight 15 yalms / 90 degrees     Sound 8 yalms')
                text('Magic 20 yalms / all directions')
                text('Blood 20 yalms / HP below 75%')
                text('JA / WS 20 yalms / while using an ability or weapon skill')
                text('Public source ' .. ranges.revision:sub(1,10),C.muted)
                text('Blood and JA / WS rules ' .. detection.revision:sub(1,10),C.muted)
            else
                text('Use the same distances for every monster. Your manual values are retained when switching profiles.',C.muted)
                imgui.SetNextItemWidth(width*.55)
                change(imgui.SliderInt('Sight reach (yalms)',s.sight_range,1,100))
                imgui.SetNextItemWidth(width*.55)
                change(imgui.SliderInt('Cone width (degrees)',s.angle,20,180))
                imgui.SetNextItemWidth(width*.55)
                change(imgui.SliderInt('Sound reach (yalms)',s.sound_range,1,100))
                imgui.SetNextItemWidth(width*.55)
                change(imgui.SliderInt('Magic reach (yalms)',s.magic_range,1,100))
                imgui.SetNextItemWidth(width*.55)
                change(imgui.SliderInt('Blood reach (yalms)',s.blood_range,1,100))
                imgui.SetNextItemWidth(width*.55)
                change(imgui.SliderInt('JA / WS reach (yalms)',s.ability_range,1,100))
            end
            heading('CURRENT TARGET')
            if #info.focus==0 then text('Target a known aggro monster within the display limits.',C.muted)
            else
                text(info.focus[1].name)
                text('Detection: '..(info.focus[1].detection_source or 'Phoenix public source')..
                    (info.focus[1].detection_conditional and ' (conditional script; base estimate)' or ''),C.muted)
                for _,shape in ipairs(info.focus) do
                    local label=detection.label(shape)
                    text(('%s: %g yalms / %s'):format(label,shape.radius,shape.range_source))
                end
            end
            heading('ESTIMATES, NOT LIVE SERVER VALUES')
            text('Scripts, server updates, stealth, level checks and line of sight can change the outcome. Shared or conditional scripts are not fully resolved. Terrain following uses 3D distance; flat mode shows the horizontal footprint.',C.muted)
        elseif tab=='Controls' then
            heading('HOLD TO SHOW NEARBY AREAS')
            imgui.SetNextItemWidth(width*.55)
            if imgui.BeginCombo('Hold key',controls.key_name(s.hold_key[1])) then
                for _,item in ipairs(controls.keys) do
                    if imgui.Selectable(item[2],s.hold_key[1]==item[1]) then s.hold_key[1]=item[1]; dirty=true end
                end
                imgui.EndCombo()
            end
            change(imgui.Checkbox('Require Ctrl',s.hold_ctrl)); imgui.SameLine()
            change(imgui.Checkbox('Require Alt',s.hold_alt)); imgui.SameLine()
            change(imgui.Checkbox('Require Shift',s.hold_shift))
            text('Hold to temporarily show nearby monsters, even when areas are off or target-only. Release to restore your saved mode. Detection filters and display limits still apply.',C.muted)
            text('Works while the game is focused, outside chat, settings and profiling. The key still reaches the game; choose a key or chord that does not conflict with your controls.',C.muted)
            heading('CONTEXT-SENSITIVE DIMMING')
            change(imgui.Checkbox('Dim when known conditions are inactive',s.context_dim))
            imgui.SetNextItemWidth(width*.55)
            change(imgui.SliderFloat('Dimmed opacity multiplier',s.dim_opacity,.1,1,'%.2f'))
            text('Dim blood areas at 75% HP or higher, ordinary sight with Invisible, and ordinary hearing with Sneak. True detection stays bright. Areas remain visible.',C.muted)
            text('Magic and JA / WS areas stay bright: the client cannot reliably predict server action timing. Other stealth effects and monster eligibility are not inferred. Dimming is a cue, not a safety guarantee.',C.muted)
            heading('DETECTION LABELS')
            change(imgui.Checkbox('Show target detection labels',s.labels))
            text('The target legend names each type, reach and trigger. Drag the legend while these settings are open; it ignores mouse input during normal play.',C.muted)
        else
            heading('TERRAIN QUALITY')
            imgui.SetNextItemWidth(width*.55)
            change(imgui.SliderFloat('Mesh spacing (yalms)',s.terrain_spacing,.75,3,'%.2f'))
            text('Lower spacing follows smaller bumps and needs more samples.',C.muted)
            imgui.SetNextItemWidth(width*.55)
            change(imgui.SliderFloat('Lift above ground (yalms)',s.lift,.01,1,'%.2f'))
            imgui.SetNextItemWidth(width*.55)
            change(imgui.SliderInt('Ground samples per frame',s.terrain_budget,32,512))
            heading('DISPLAY LIMITS')
            imgui.SetNextItemWidth(width*.55)
            change(imgui.SliderInt('Height difference (yalms)',s.height,1,50))
            imgui.SetNextItemWidth(width*.55)
            change(imgui.SliderInt('World scene pass',s.scene,1,8))
            text('Keep scene 2 unless calibrating another client.',C.muted)
            heading('DIAGNOSTICS')
            text(info.db,C.muted); text(info.render,C.muted); text(info.ground,C.muted)
            local t=info.terrain
            text(('Ground: %d cached / %d sampled / %d pending / %d misses'):format(t.cached,t.queries,t.pending,t.failed),C.muted)
            text(('%d eligible monsters / %d missing data / %d shapes submitted'):format(info.stats.eligible,info.stats.unknown,info.drawn),C.muted)
            if imgui.Button('Refresh ground & data') then actions.reload() end
            if info.fault then imgui.SameLine(); if imgui.Button('Retry renderer') then actions.retry() end end
        end
    end
    imgui.End()
    imgui.PopStyleVar(#styles); imgui.PopStyleColor(#colors)
    return dirty
end
local function draw_links(report)
    local count=#report.items
    local heading
    if report.unavailable then heading='Links unknown  |  '..report.unavailable
    elseif count>0 then heading=('Possible links (%d)  |  From target'):format(count)
    elseif report.partial then heading='Links uncertain  |  Incomplete data'
    elseif report.no_group then heading='No ordinary link group'
    else heading='No direct links seen nearby' end
    imgui.PushStyleColor(ImGuiCol_Text,(count>0 or report.partial or report.unavailable) and C.gold or C.muted)
    imgui.TextUnformatted(heading)
    imgui.PopStyleColor()
    for i=1,math.min(count,4) do
        local item=report.items[i]
        imgui.TextUnformatted(('  %s  |  %.1f y %s  |  %s'):format(item.name,item.distance,item.bearing,item.mode))
    end
    if count>4 then imgui.TextUnformatted(('  +%d more'):format(count-4)) end
    if report.pet then imgui.TextUnformatted('  Pet may also assist') end
    if count>0 and report.partial then imgui.TextUnformatted('  Some link data is uncertain') end
end
function M.legend(s,focus,editing,held,report)
    if not s.links[1] then report=nil end
    if (#focus==0 and not report) or not s.labels[1] then return false end
    local before=s.labels[1]
    local flags=bit.bor(ImGuiWindowFlags_AlwaysAutoResize,ImGuiWindowFlags_NoResize,
        ImGuiWindowFlags_NoFocusOnAppearing,ImGuiWindowFlags_NoNav)
    if s.lock_panel[1] and not editing then flags=bit.bor(flags,ImGuiWindowFlags_NoInputs) end
    imgui.PushStyleColor(ImGuiCol_WindowBg,C.bg)
    imgui.PushStyleColor(ImGuiCol_Text,C.text)
    imgui.PushStyleColor(ImGuiCol_TitleBg,C.surface)
    imgui.PushStyleColor(ImGuiCol_TitleBgActive,C.raised)
    imgui.PushStyleVar(ImGuiStyleVar_WindowRounding,8)
    imgui.SetNextWindowPos({28,180},ImGuiCond_FirstUseEver)
    if imgui.Begin('Swaggro detection###swaggro_legend',s.labels,flags) then
        imgui.TextUnformatted((focus[1] or report).name .. (held and '  [hold to show]' or ''))
        imgui.Separator()
        if report then
            draw_links(report)
            if #focus>0 then imgui.Separator() end
        end
        for _,shape in ipairs(focus) do
            local c=shape.color or {255,255,255}
            imgui.PushStyleColor(ImGuiCol_Text,{c[1]/255,c[2]/255,c[3]/255,1})
            local condition=detection.condition(shape.kind)
            imgui.TextUnformatted(('%s: %g yalms%s'):format(detection.label(shape),shape.radius,
                condition and (' | '..condition) or ''))
            imgui.PopStyleColor()
            if shape.dim_reason then
                imgui.PushStyleColor(ImGuiCol_Text,C.muted)
                imgui.TextUnformatted('  Dimmed: '..shape.dim_reason)
                imgui.PopStyleColor()
            end
        end
        imgui.PushStyleColor(ImGuiCol_Text,C.muted)
        if focus[1] then
            imgui.TextUnformatted('Detection: '..(focus[1].detection_source or 'Phoenix public source'))
            if focus[1].detection_conditional then imgui.TextUnformatted('Conditional script: showing the public base estimate.') end
        end
        imgui.TextUnformatted('Estimates only. Server line of sight and AI state can differ.')
        imgui.PopStyleColor()
    end
    imgui.End()
    imgui.PopStyleVar(); imgui.PopStyleColor(4)
    return before~=s.labels[1]
end
return M
