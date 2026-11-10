local Bridge=require "KnoxAtlas/Bridge"
local Memory=require "KnoxAtlas/Memory"
local Json=require "KnoxAtlas/Json"
local Continuity=require "KnoxAtlas/ContainerContinuity"
local Tables=require "KnoxAtlas/Tables"

local bridge=Bridge.new(0)
bridge.sessionId="native-empirical-session"
bridge.scopeId="native-empirical-world"
bridge.mapSignature="native-empirical-map"
bridge.containerContinuity=Continuity.new(bridge.sessionId)
Events.OnObjectAboutToBeRemoved.Add(function(object) bridge:containerLocationChanged(object,"observed_object_removal") end)
Events.OnObjectAdded.Add(function(object) bridge:containerLocationChanged(object,"observed_object_addition") end)
Events.LoadGridsquare.Add(function(square) bridge:containerLocationChanged(square,"loaded_tile_continuity_changed") end)
local previousLoot=getPlayerLoot
getPlayerLoot=function() return {inventoryPane={inventory=nativeContainer},isVisible=function() return true end} end
local settings={["memory.dwellSeconds"]=0,["memory.settleMs"]=0}
local function observed(hours)
    bridge.inspection=nil
    bridge.gameHours,bridge.sessionMs=hours,hours*3600000
    bridge:beginInspection(nativeContainer)
    return assert(bridge:visibleInventorySample(settings))
end
local rules=bridge:rules()
local memory=Memory.new(nil,{contamination="balanced"})
nativeAddItem("Base.Hammer")
nativeAddItem("Base.Hammer")
local first=observed(1)
assert(first.counts["Base.Hammer"]==2 and first.countsComplete==true and first.countSource=="native_direct_entries")
assert(first.buildingId=="1" and first.runtimeMode=="singleplayer" and first.sync=="verified",Json.encode(first))
assert(first.identityQuality=="composed" and first.origin=="unknown","the public sampler does not promote identity or origin")
local baseline=memory:accept(first,rules)
local mechanics=Json.encode(memory:summary().learning.mechanics)
local strict=Memory.new()
local strictBaseline=strict:accept(first,rules)
assert(strictBaseline.forecasts["24_72h"].evidenceBasis=="unverified_identity_abstention")
for visit=1,5 do
    nativeAddItem("Base.Nails")
    local sample=observed(1+24*visit)
    local result=memory:accept(sample,rules)
    assert(result.interval and result.interval.added==1 and result.interval.removed==0,"native direct entries produce one detectable addition")
    assert(result.interval.learning.accepted and result.interval.learning.mechanicsUpdated==false,"balanced native utility learns without mechanics")
    assert(result.interval.evidenceBasis=="loaded_fixture_empirical" and result.interval.contaminationContext=="unknown_origin_and_interference")
    assert(#result.interval.contamination==2,"the unknown-origin and unverified-identity reasons remain recorded")
    assert(result.interval.identityQuality=="composed" and result.interval.origin=="unknown")
    assert(result.interval.classification=="new_contents_observed_cause_uncertain")
    assert(Json.encode(memory:summary().learning.mechanics)==mechanics,"empirical utility leaves all mechanics state unchanged")
    local refused=strict:accept(sample,rules)
    assert(not refused.interval.learning.accepted,"strict mode keeps native identity abstention")
end
local forecast=memory:serialize().containers[baseline.containerId].forecasts["24_72h"]
assert(forecast.status=="estimated" and forecast.probability==nil,"five separated native revisits give a qualitative recommendation")
assert(forecast.uncertainty=="unknown_origin_and_interference_observational_and_interval_censored")
assert(forecast.evidenceBasis=="loaded_fixture_empirical" and forecast.contaminationContext=="unknown_origin_and_interference")
assert(forecast.message:find("intervening activity remain unknown",1,true),"the recommendation itself preserves uncertainty for its reader")
assert(memory:summary().learning.calibration.prospectiveOutcomes==0,"training fixtures cannot manufacture held-out calibration coverage")
local current=memory:serialize().containers[baseline.containerId]
local count=current.baseline.count
local revision=memory:summary().learning.revision
for repeatIndex=1,5 do
    local duplicate=bridge:visibleInventorySample(settings)
    assert(memory:accept(duplicate,rules).inspection=="coalesced")
end
assert(memory:summary().learning.revision==revision,"duplicate native samples do not train additional trials")
local methods=nativeContainerMetatable.__index
local getItems=methods.getItems
methods.getItems=nil
assert(bridge:visibleInventorySample(settings)==nil,"missing native list getter cannot manufacture empty contents")
methods.getItems=getItems
for _,length in ipairs({-1,0.5,4097,math.huge,0/0}) do
    methods.getItems=function() return {size=function() return length end} end
    assert(bridge:visibleInventorySample(settings)==nil,"invalid or unbounded direct-list length cannot manufacture complete counts")
end
methods.getItems=function() return {} end
assert(bridge:visibleInventorySample(settings)==nil,"a value without native list methods cannot become an empty inventory")
methods.getItems=getItems
local itemMethods=nativeItemMetatable.__index
local getFullType=itemMethods.getFullType
itemMethods.getFullType=nil
assert(bridge:visibleInventorySample(settings)==nil,"missing item type getter cannot manufacture complete counts")
itemMethods.getFullType=function() return "" end
assert(bridge:visibleInventorySample(settings)==nil,"invalid canonical type cannot make an entry disappear")
itemMethods.getFullType=getFullType
local client=isClient
isClient=nil
local unknown=bridge:visibleInventorySample(settings)
assert(unknown and unknown.sync=="incomplete" and unknown.runtimeMode=="unknown","missing mode getter cannot certify singleplayer synchronization")
assert(memory:accept(unknown,rules).inspection=="incomplete")
isClient=function() error("mode unavailable") end
local failedMode=bridge:visibleInventorySample(settings)
assert(failedMode and failedMode.sync=="incomplete" and failedMode.runtimeMode=="unknown","a failed mode getter cannot certify singleplayer synchronization")
isClient=function() return true end
local multiplayer=memory:accept(observed(145),rules)
assert(multiplayer.interval and not multiplayer.interval.learning.accepted,"ordinary multiplayer stabilization cannot train verified utility")
isClient=client
assert(memory:serialize().containers[baseline.containerId].baseline.count==count,"uncertain boundary observations do not manufacture emptiness")
nativeClearItems()
local empty=observed(146)
assert(empty.countsComplete and not Tables.any(empty.counts),"a real zero-length native list can establish complete direct emptiness")
nativeReplaceFixture()
nativeAddItem("Base.Hammer")
local replaced=memory:accept(observed(169),rules)
assert(replaced.containerId~=baseline.containerId and replaced.interval==nil,"same-sprite native replacement starts a separate baseline")
assert(memory:serialize().containers[baseline.containerId].quarantined)
nativeReloadTile()
local reloaded=memory:accept(observed(193),rules)
assert(reloaded.containerId~=replaced.containerId and reloaded.interval==nil,"native tile reload cannot train against the previous baseline")
bridge.sessionId="native-empirical-session-two"
bridge.containerContinuity=Continuity.new(bridge.sessionId)
local restarted=memory:accept(observed(217),rules)
assert(restarted.containerId~=reloaded.containerId and restarted.interval==nil,"a new session cannot train against an unverified fixture baseline")
assert(Json.encode(memory:summary().learning.mechanics)==mechanics)
getPlayerLoot=previousLoot
bridge:shutdown()
return "PASS public native direct-list observations, balanced empirical recommendation, strict abstention, no causal promotion, duplicate coalescing, missing getters, unknown mode, replacement/reload/session quarantine"
