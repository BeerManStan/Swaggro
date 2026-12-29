-- Decode only the current zone. Per-frame resolution is two table lookups;
-- no filesystem reads, YAML parsing, name searches or source fetching.
local profile=require('swaggro_phoenix_detection')
local bit=require('bit')
local M={revision=profile.revision}
local fields={Aggro=1,Sight=2,Sound=4,Blood=8,Magic=16,JA=32,TrueSight=64,TrueSound=128,Scent=256,Link=512}
function M.zone(zone)
    local result,count,max_radius={},0,0
    local source=profile.zones[zone]
    if not source then return result,count,max_radius end
    for flags,conditional,links,names,ids in source:gmatch('(%d+)\t([01])\t([^\t\n]+)\t([^\t\n]+)\t([^\n]+)\n') do
        local family,side,radius,sub,super,policy=links:match('^(%d+),(%d+),(%d+),(%d+),([^,]+),(%d+)$')
        policy=tonumber(policy)
        local row={Aliases={},DetectionSource='Phoenix public source',DetectionRevision=profile.revision,
            Family=tonumber(family),Allegiance=tonumber(side),LinkRadius=tonumber(radius),
            Sublink=tonumber(sub),Superlink=super~='0' and super or nil,
            NoLink=bit.band(policy,1)~=0,OneWay=bit.band(policy,2)~=0,
            SpecialGroup=bit.band(policy,4)~=0,DynamicLink=bit.band(policy,8)~=0,
            DetectionConditional=conditional=='1'}
        flags=tonumber(flags)
        max_radius=math.max(max_radius,row.LinkRadius)
        for field,mask in pairs(fields) do row[field]=bit.band(flags,mask)~=0 end
        for name in names:gmatch('[^|]+') do row.Aliases[name]=true; row.Name=row.Name or name end
        for id in ids:gmatch('%d+') do result[tonumber(id)]=row; count=count+1 end
    end
    return result,count,max_radius
end
return M
