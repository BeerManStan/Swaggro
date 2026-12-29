local dir=debug.getinfo(1,'S').source:sub(2):match('^(.*[\\/])') or './'
package.path=dir..'../swaggro/?.lua;'..package.path
local catalog,core=require('swaggro_catalog'),require('swaggro_core')
local passed=0
local function check(v,msg)assert(v,msg);passed=passed+1 end
local ww,count=catalog.zone(51)
check(count>100,'full zone decoded')
local fomor=ww[16986137]
check(fomor and fomor.Aggro and fomor.JA and fomor.Blood and fomor.Sound,'Wajaom Fomor Bard gets JA + blood + sound')
check(fomor.Aliases['Fomor Bard'] and fomor.Aliases['Fomor Bard WW BT'],'both source names are recognized')
local data=require('swaggro_data')
local old_loadfile,old_open=loadfile,io.open
local function unexpected_read() error('zone lookup attempted to read an external file') end
loadfile,io.open=unexpected_read,unexpected_read
local db,status=data.load(51)
local missing=data.load(9999)
loadfile,io.open=old_loadfile,old_open
check(db.MaxLinkRadius>0 and status:find(catalog.revision:sub(1,10)),'embedded source reported')
check(core.lookup(db,'Fomor Bard',16986137)==db.Phoenix[16986137],'exact id and name')
check(core.lookup(db,'Fomor Bard WW BT',16986137)==db.Phoenix[16986137],'known alternate name')
check(core.lookup(db,'Fomor Bard',16986138)==nil,'wrong id skipped')
check(core.lookup(db,'Wrong name',16986137)==nil,'wrong name skipped')
check(core.lookup(missing,'Fomor Bard',16986137)==nil and missing.MaxLinkRadius==0,'unknown zone skipped')
check(next((data.load(0)))==nil,'no zone yet')
local mire=catalog.zone(79); local flayer=mire[17101153]
local sight,sound,true_sight,magic,blood,ability=core.detection(flayer)
check(not sight and sound and not true_sight and magic and ability and flayer.TrueSound,'Soulflayer has true hearing, no invented cone')
local fresh=catalog.zone(51)
check(fresh~=ww and fresh[16986137]~=fomor,'each load has independent zone storage')
local unknown,n=catalog.zone(9999)
check(n==0 and next(unknown)==nil,'unknown zones are empty')
-- Verify the pinned public definitions independently of any live behavior.
for _,zone in ipairs({16,18,20}) do
    local active=0
    for _,row in pairs(catalog.zone(zone)) do
        if row.Aggro then
            active=active+1
            assert(row.Sound and row.TrueSound and not row.Sight and not row.TrueSight,
                'unexpected aggressive Promyvion sense in zone '..zone)
        end
    end
    check(active>0,'Promyvion true hearing zone '..zone)
end
local sky=catalog.zone(130)
local saw_magic,saw_both=false,false
for _,row in pairs(sky)do if row.Aliases.Groundskeeper then
    if row.Sight and row.Magic then saw_both=true end
    if not row.Sight and row.Magic then saw_magic=true end
end end
check(saw_magic and saw_both,'pool-specific Groundskeepers retain different detection rules')
check(not fomor.DetectionConditional and fomor.DetectionRevision==catalog.revision,'static source provenance')
print(('Swaggro catalog: %d identity and embedded data checks passed'):format(passed))
