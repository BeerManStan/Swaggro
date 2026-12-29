-- Direct assistance to a selected monster. Phoenix checks the *helper's*
-- radius, senses and facing. A monster need not be aggressive to link.
local bit=require('bit')
local core=require('swaggro_core')
local M={}
local compass={'E','NE','N','NW','W','SW','S','SE'}
local function direction(dx,dy)
    if dx*dx+dy*dy<=.01 then return 'here' end
    return compass[math.floor(math.atan2(dy,dx)*4/math.pi+.5)%8+1]
end

-- Phoenix worldAngle truncates to 256 heading units. Client yaw is already
-- signed like server rotation, but in radians and interpolated while turning.
local function facing(dx,dy,yaw)
    if dx*dx+dy*dy<=.01 then return true end
    if not core.finite(yaw) then return nil end
    local bearing=math.modf(-math.atan2(dy,dx)*128/math.pi)
    local heading=math.floor(yaw*128/math.pi+.5)
    return math.abs((bearing-heading+128)%256-128)<32
end

local function grouped(target,helper)
    if target.Allegiance~=helper.Allegiance then return false end
    if target.Superlink or helper.Superlink then return target.Superlink==helper.Superlink end
    if target.SpecialGroup or helper.SpecialGroup then return false end
    local same_family=target.Family==helper.Family
    if same_family and not target.Link then return false end
    return (same_family and helper.Link) or (target.Sublink~=0 and target.Sublink==helper.Sublink)
end

-- dx/dy/dz point from helper to target. Server LOS, current AI state and
-- actual party membership are unavailable. Never present a guaranteed pull.
function M.match(target,helper,dx,dy,dz,yaw)
    if target.OneWay or not grouped(target,helper) then return false end
    if target.Superlink then return 'Superlink' end
    if helper.NoLink or dx*dx+dy*dy+dz*dz>helper.LinkRadius^2 then return false end
    if helper.Sound then return 'Sound' end
    if not helper.Sight then return 'Proximity' end
    local looking=facing(dx,dy,yaw)
    if looking then return 'Sight' end
    return looking -- nil when orientation is unknown, false when facing away
end

local function live(entity,i)
    if bit.band(entity:GetSpawnFlags(i) or 0,0x10)==0 or
        bit.band(entity:GetRenderFlags0(i) or 0,0x4000)~=0 then return false end
    local hp,status=entity:GetHPPercent(i),entity:GetStatus(i)
    return core.finite(hp) and hp>0 and status~=2 and status~=3 and status~=4
end
local function position(entity,i)
    local x,y,z=entity:GetLocalPositionX(i),entity:GetLocalPositionY(i),entity:GetLocalPositionZ(i)
    if core.finite(x) and core.finite(y) and core.finite(z) then return x,y,z end
end
local function identity(db,sid,name)
    local row=db.Phoenix and db.Phoenix[sid]
    if row and row.Aliases[name] then return row end
end
local function idle(entity,i)
    return entity:GetStatus(i)==0 and
        (not entity.GetClaimStatus or bit.band(entity:GetClaimStatus(i) or 0,0xffff)==0)
end

-- Between discovery ticks a helper can move, disappear or have its slot reused.
function M.helper_position(entity,item)
    local i=item.index
    if entity:GetServerId(i)==item.id and live(entity,i) and idle(entity,i) then
        return position(entity,i)
    end
end
M.position=position

local function scan(entity,db,index,sid,discover)
    local name=entity:GetName(index)
    if not name or name=='' then return end
    local report={name=name,index=index,id=sid,items={}}
    local target=identity(db,sid,name)
    if not target then report.unavailable='Unknown link group'; return report end
    if target.SpecialGroup and not target.Superlink then
        report.unavailable='Encounter controls linking'; return report
    end
    if target.DynamicLink then report.partial=true end
    if target.OneWay or not (target.Link or target.Sublink~=0 or target.Superlink) then
        if report.partial then report.unavailable='Script controls linking'
        else report.no_group=true end
        return report
    end
    local x,y,z=position(entity,index)
    if not x then report.unavailable='Position unavailable'; return report end
    local indices=discover(entity)
    local pets={}
    if entity.GetPetTargetIndex then
        for _,i in ipairs(indices) do
            local pet=entity:GetPetTargetIndex(i)
            if pet and pet>0 and pet<0x900 then pets[pet]=i end
        end
        if pets[index] then report.unavailable='Pet and master rules apply'; return report end
        local pet=entity:GetPetTargetIndex(index)
        if pet and pets[pet]==index then report.pet=true end
    end
    for _,i in ipairs(indices) do
        if i~=index and not pets[i] then
            local id=entity:GetServerId(i)
            if id and id>0 and id~=sid and live(entity,i) and idle(entity,i) then
                local hx,hy,hz=position(entity,i)
                if hx then
                    local dx,dy,dz=x-hx,y-hy,z-hz
                    local d2=dx*dx+dy*dy+dz*dz
                    if target.Superlink or d2<=(db.MaxLinkRadius or 15)^2 then
                        local other=entity:GetName(i)
                        local helper=identity(db,id,other)
                        if not helper then
                            report.partial=true
                        elseif grouped(target,helper) then
                            local yaw
                            if helper.Sight and not helper.Sound then yaw=entity:GetLocalPositionYaw(i) end
                            local mode=M.match(target,helper,dx,dy,dz,yaw)
                            if mode==nil or helper.DynamicLink or helper.DetectionConditional then report.partial=true end
                            if mode then
                                report.items[#report.items+1]={name=other,index=i,id=id,distance=math.sqrt(d2),
                                    bearing=direction(-dx,-dy),mode=mode}
                            end
                        end
                    end
                else report.partial=true end
            end
        end
    end
    table.sort(report.items,function(a,b)
        if a.distance==b.distance then return a.id<b.id end
        return a.distance<b.distance
    end)
    return report
end

-- Cache only one selected target. A target switch, a recycled slot or new
-- zone data bypasses the timer. No discovery at all for non-linking targets.
function M.new()
    local index,sid,database,at,report
    local function clear() index,sid,database,at,report=nil,nil,nil,nil,nil end
    local function update(entity,db,target,now,discover)
        if not core.finite(target) or target<1 or target>=0x900 or target%1~=0 then clear(); return end
        local id=entity:GetServerId(target)
        if not id or id<=0 or not live(entity,target) then clear(); return end
        if target~=index or id~=sid or db~=database or now<at or now-at>=100 then
            index,sid,database,at=target,id,db,now
            report=scan(entity,db,target,id,discover)
        end
        return report
    end
    return {update=update,clear=clear}
end
return M
