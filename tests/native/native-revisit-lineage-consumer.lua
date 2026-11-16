local Bridge=require "KnoxAtlas/Bridge"
local Memory=require "KnoxAtlas/Memory"
local Continuity=require "KnoxAtlas/ContainerContinuity"
local Json=require "KnoxAtlas/Json"

local bridge=Bridge.new(0)
bridge.sessionId="lineage-native-session"
bridge.scopeId="lineage-native-world"
bridge.mapSignature="lineage-native-map"
bridge.containerContinuity=Continuity.new(bridge.sessionId)
Events.OnObjectAboutToBeRemoved.Add(function(object) bridge:containerLocationChanged(object,"observed_object_removal") end)
Events.OnObjectAdded.Add(function(object) bridge:containerLocationChanged(object,"observed_object_addition") end)
getPlayerLoot=function() return {inventoryPane={inventory=nativeContainer},isVisible=function() return true end} end
local settings={["memory.dwellSeconds"]=0,["memory.settleMs"]=0}
local function observed(hours,newInspection)
    bridge.gameHours,bridge.sessionMs=hours,hours*3600000
    if newInspection then bridge.inspection=nil;bridge:beginInspection(nativeContainer) end
    return assert(bridge:visibleInventorySample(settings))
end
local rules=bridge:rules()
nativeClearItems()
nativeAddItem("Base.Hammer")
local first=observed(1,true)
assert(first.buildingClusterId=="native-building|lineage-native-map|98|198|150|205")
assert(first.identityQuality=="composed" and first.origin=="unknown")
local memory=Memory.new(nil,{contamination="balanced"})
local accepted=memory:accept(first,rules)
for visit=1,5 do
    nativeAddItem("Base.Nails")
    assert(memory:accept(observed(1+24*visit,true),rules).interval.learning.accepted)
end
local mechanics=Json.encode(memory:summary().learning.mechanics)
local cluster=memory:serialize().containers[accepted.containerId].learningClusterId
for alias=1,20 do
    nativeSetBuildingId(alias)
    local sample=observed(121+alias,false)
    assert(sample.buildingId==tostring(alias) and sample.buildingClusterId==cluster)
    memory:accept(sample,rules)
end
nativeAddItem("Base.Nails")
local relabeled=memory:accept(observed(169,true),rules)
assert(relabeled.interval.learning.accepted and not relabeled.interval.learning.heldOut
    and not relabeled.interval.learning.forecastScored)
assert(memory:summary().learning.calibration.prospectiveOutcomes==0)
memory=Memory.new(assert(Json.decode(Json.encode(memory:serialize()))))
local before=memory:serialize().containers[accepted.containerId].baseline.counts
nativeAddItem("Base.Nails")
local direct=observed(170,false)
local own=memory:transfer({id="lineage-own-addition",confirmed=true,containerId=accepted.containerId,
    gameHours=170,sessionMs=170*3600000,sessionId=bridge.sessionId,deltas={["Base.Nails"]=1},
    beforeCounts=before,afterCounts=direct.counts})
assert(own.changed)
local revision=memory:summary().learning.revision
memory:accept(direct,rules)
local baseline=memory:serialize().containers[accepted.containerId].baseline
assert(baseline.countSource=="native_direct_entries" and #baseline.intervalExclusions==0)
assert(memory:summary().learning.revision==revision,"confirmed own actions and reconciliation are not revisit trials")
local afterOwn=memory:accept(observed(193,true),rules)
assert(afterOwn.interval.learning.accepted and afterOwn.interval.added==0 and afterOwn.interval.removed==0
    and afterOwn.interval.outcome==false,"the next revisit compares the direct post-action baseline")
nativeSetBuildingBounds(98,198,152,205)
local changedBounds=observed(194,false)
assert(changedBounds.buildingClusterId~=cluster)
memory:accept(changedBounds,rules)
nativeSelectFixture(1)
nativeAddItem("Base.Hammer")
local other=memory:accept(observed(195,true),rules)
nativeAddItem("Base.Nails")
local shared=memory:accept(observed(217,true),rules)
assert(shared.interval.learning.accepted and not shared.interval.learning.heldOut,
    "a new fixture follows the retained physical building alias after bounds change")
local stored=memory:serialize()
local aliasEntry=stored.learning.lineages.entries[stored.containers[other.containerId].learningLineageId]
assert(aliasEntry.clusterId==cluster and memory:summary().learning.calibration.buildings==0)
assert(Json.encode(memory:summary().learning.mechanics)==mechanics)
local reloaded=Memory.new(assert(Json.decode(Json.encode(stored))))
nativeSelectFixture(0)
nativeReplaceFixture()
reloaded:accept(observed(241,true),rules)
nativeAddItem("Base.Nails")
local replaced=reloaded:accept(observed(265,true),rules)
assert(replaced.interval.learning.accepted and not replaced.interval.learning.heldOut,
    "observed fixture replacement cannot move a physical tile to a different fold")
bridge.sessionId="lineage-native-next-session"
bridge.containerContinuity=Continuity.new(bridge.sessionId)
local nextSession=Memory.new(assert(Json.decode(Json.encode(reloaded:serialize()))))
nextSession:accept(observed(289,true),rules)
nativeAddItem("Base.Nails")
local continued=nextSession:accept(observed(313,true),rules)
assert(continued.interval.learning.accepted and not continued.interval.learning.heldOut,
    "a new continuity session preserves the persisted physical building fold")
nativeSetBuildingBounds(0,0,0,0)
local noGeometry=Memory.new(nil,{contamination="balanced"})
nativeSelectFixture(3)
nativeSetBuildingId(1)
noGeometry:accept(observed(337,true),rules)
for visit=1,5 do
    nativeAddItem("Base.Nails")
    assert(noGeometry:accept(observed(337+24*visit,true),rules).interval.learning.accepted)
end
nativeSelectFixture(2)
nativeSetBuildingId(2)
noGeometry:accept(observed(481,true),rules)
nativeAddItem("Base.Nails")
local unlabeled=noGeometry:accept(observed(505,true),rules)
assert(unlabeled.interval.learning.heldOut and not unlabeled.interval.learning.forecastScored
    and unlabeled.interval.learning.scoreReason=="independent_building_geometry_unavailable",
    "a previously unseen native building ID cannot prove independent geometry")
assert(noGeometry:summary().learning.calibration.prospectiveOutcomes==0)
bridge:shutdown()
return "PASS native geometry, twenty metadata aliases, distinct fixtures, persisted aliases, bounds corrections, replacement and session lineage, missing-geometry abstention, confirmed own-action reconciliation, unchanged mechanics, and zero fabricated calibration"
