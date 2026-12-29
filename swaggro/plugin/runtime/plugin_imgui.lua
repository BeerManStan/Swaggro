-- SPDX-License-Identifier: GPL-3.0-or-later
local ffi=require('ffi')
ffi.cdef[[int sp_ui_constant(const char*); int sp_ui_available(void);
double sp_ui(int,const char*,float*,int,const char*);]]
local host=SWAGGRO_PLUGIN.host
-- Names are extracted from the real UI source at build time. Values come from
-- the SDK used to compile this plugin, keeping the Lua UI independent of ABI.
for name in require('plugin_ui_names'):gmatch('%S+') do
    local value=host.sp_ui_constant(name); assert(value>=0,'Unknown UI constant '..name); _G[name]=tonumber(value)
end
local v=ffi.new('float[4]')
local M={}
local function call(op,label,arg,format) return tonumber(host.sp_ui(op,label,v,arg or 0,format)) end
function M.PushStyleColor(key,c) for i=1,4 do v[i-1]=c[i] or 1 end; call(1,nil,key) end
function M.PopStyleColor(n) call(2,nil,n or 1) end
function M.PushStyleVar(key,x)
    if type(x)=='table' then v[0],v[1]=x[1],x[2]; call(4,nil,key)
    else v[0]=x; call(3,nil,key) end
end
function M.PopStyleVar(n) call(5,nil,n or 1) end
function M.SetNextWindowSize(x,cond) v[0],v[1]=x[1],x[2]; call(6,nil,cond) end
function M.SetNextWindowSizeConstraints(a,b) v[0],v[1],v[2],v[3]=a[1],a[2],b[1],b[2]; call(7) end
function M.Begin(label,open,flags) v[0]=open[1] and 1 or 0; local shown=call(8,label,flags)~=0; open[1]=v[0]~=0; return shown end
function M.End() call(9) end
function M.GetContentRegionAvail() return call(10) end
function M.PushTextWrapPos(x) v[0]=x; call(11) end
function M.TextUnformatted(s) call(12,s) end
function M.PopTextWrapPos() call(13) end
function M.Button(label,size) size=size or {0,0}; v[0],v[1]=size[1],size[2]; return call(14,label)~=0 end
function M.Spacing() call(15) end
function M.SameLine() call(16) end
function M.Separator() call(17) end
function M.Checkbox(label,ref) v[0]=ref[1] and 1 or 0; local changed=call(18,label)~=0; ref[1]=v[0]~=0; return changed end
function M.SetNextItemWidth(x) v[0]=x; call(19) end
local function slider(op,label,ref,low,high,format)
    v[0],v[1],v[2]=ref[1],low,high; local changed=call(op,label,0,format)~=0
    -- Preserve exact stored doubles when the user hasn't moved the slider.
    if changed then ref[1]=tonumber(v[0]) end; return changed
end
function M.SliderInt(label,ref,low,high) return slider(20,label,ref,low,high) end
function M.SliderFloat(label,ref,low,high,format) return slider(21,label,ref,low,high,format or '%.3f') end
function M.PushID(id) call(22,id) end
function M.PopID() call(23) end
function M.ColorEdit3(label,ref,flags)
    for i=1,3 do v[i-1]=ref[i] end; local changed=call(24,label,flags)~=0
    if changed then for i=1,3 do ref[i]=tonumber(v[i-1]) end end; return changed
end
function M.BeginCombo(label,preview,flags) return call(25,label,flags,preview)~=0 end
function M.EndCombo() call(26) end
function M.Selectable(label,selected) v[0]=selected and 1 or 0; return call(27,label)~=0 end
function M.SetNextWindowPos(pos,cond) v[0],v[1]=pos[1],pos[2]; call(28,nil,cond) end
return M
