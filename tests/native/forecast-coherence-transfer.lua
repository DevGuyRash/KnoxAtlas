local Bridge=require "KnoxAtlas/Bridge"
local Memory=require "KnoxAtlas/Memory"
local Continuity=require "KnoxAtlas/ContainerContinuity"
local bridge=Bridge.new(0)
bridge.sessionId="transfer-conflict-session"
bridge.scopeId="transfer-conflict-world"
bridge.mapSignature="transfer-conflict-map"
bridge.containerContinuity=Continuity.new(bridge.sessionId)
local loot={inventoryPane={inventory=nativeContainer},isVisible=function() return true end}
getPlayerLoot=function() return loot end
local settings={["memory.dwellSeconds"]=0,["memory.settleMs"]=0}
local function observed(hours,newInspection)
    bridge.gameHours,bridge.sessionMs=hours,hours*3600000
    if newInspection then bridge.inspection=nil;bridge:beginInspection(nativeContainer) end
    return assert(bridge:visibleInventorySample(settings))
end
nativeClearItems()
nativeAddItem("Base.Hammer")
local memory=Memory.new(nil,{contamination="balanced"})
local rules=bridge:rules()
local first=memory:accept(observed(1,true),rules)
for visit=1,5 do
    nativeAddItem("Base.Nails")
    assert(memory:accept(observed(1+visit*24,true),rules).interval.learning.accepted)
end
local function estimated()
    local count=0
    for _,record in ipairs(memory:records()) do
        for _,forecast in pairs(record.properties.forecasts or {}) do
            if forecast.status=="estimated" then count=count+1 end
        end
    end
    return count
end
local beforeForecasts=estimated()
assert(beforeForecasts>0)
nativeAddItem("Base.Nails")
local before=assert(bridge:containerCounts(nativeContainer))
nativeAddItem("Base.Nails")
local after=assert(bridge:containerCounts(nativeContainer))
local result=memory:transfer({id="confirmed-transfer-conflicting-baseline",confirmed=true,containerId=first.containerId,
    scopeId=bridge.scopeId,sessionId=bridge.sessionId,gameHours=122,sessionMs=122*3600000,
    deltas={["Base.Nails"]=1},beforeCounts=before,afterCounts=after,playerOrigin=true})
assert(result.stateChanged and result.reason=="transfer_snapshot_does_not_match_baseline")
loot.inventoryPane.inventory=nil
local sample=bridge:visibleInventorySample(settings)
assert(sample==nil,"the next poll cannot reconcile a closed loot pane")
local saved=memory:serialize()
local summary="reason="..result.reason.." unresolved="..tostring(saved.containers[first.containerId].unresolvedOwnAction)
    .." publicEstimatedBefore="..beforeForecasts.." publicEstimatedAfter="..estimated().." validNextSample="..tostring(sample~=nil)
bridge:shutdown()
assert(estimated()==0,"a confirmed transfer conflict must withdraw forecasts derived from its unverified baseline before App publishes the changed state\n"..summary)
return "PASS "..summary
