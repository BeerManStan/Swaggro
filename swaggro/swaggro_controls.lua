-- Hold-to-show is a temporary display override. It never edits saved settings
-- or sends/consumes input. Native polling reads only the configured key/chord.
local M = {keys={{0,'Disabled'}}}
for i=1,12 do M.keys[#M.keys+1]={111+i,'F'..i} end
for i=65,90 do M.keys[#M.keys+1]={i,string.char(i)} end
for i=48,57 do M.keys[#M.keys+1]={i,string.char(i)} end
for i=0,9 do M.keys[#M.keys+1]={96+i,'Numpad '..i} end
for _,item in ipairs({{160,'Left Shift'},{161,'Right Shift'},{162,'Left Ctrl'},{163,'Right Ctrl'},
    {164,'Left Alt'},{165,'Right Alt'},{45,'Insert'},{36,'Home'},{35,'End'},{33,'Page Up'},{34,'Page Down'}}) do
    M.keys[#M.keys+1]=item
end
function M.key_name(key)
    for _,item in ipairs(M.keys) do if item[1]==key then return item[2] end end
    return 'Disabled'
end
function M.effective(s, blocked, poll)
    local held=false
    local key=s.hold_key and s.hold_key[1] or 0
    if not blocked and key~=0 and M.key_name(key)~='Disabled' and poll then
        local modifiers=(s.hold_ctrl[1] and 1 or 0)+(s.hold_alt[1] and 2 or 0)+(s.hold_shift[1] and 4 or 0)
        held=poll(key,modifiers)==true
    end
    return s.enabled[1] or held, held and 'all' or s.mode[1], held
end
return M
