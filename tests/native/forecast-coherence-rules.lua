local Bridge=require "KnoxAtlas/Bridge"
local Memory=require "KnoxAtlas/Memory"
local Continuity=require "KnoxAtlas/ContainerContinuity"
local Json=require "KnoxAtlas/Json"
local bridge=Bridge.new(0)
bridge.sessionId="rules-generation-session"
bridge.scopeId="rules-generation-world"
bridge.mapSignature="rules-generation-map"
bridge.containerContinuity=Continuity.new(bridge.sessionId)
getPlayerLoot=function() return {inventoryPane={inventory=nativeContainer},isVisible=function() return true end} end
local settings={["memory.dwellSeconds"]=0,["memory.settleMs"]=0}
local function observed(hours,newInspection)
    bridge.gameHours,bridge.sessionMs=hours,hours*3600000
    if newInspection then bridge.inspection=nil;bridge:beginInspection(nativeContainer) end
    return assert(bridge:visibleInventorySample(settings))
end
nativeSelectFixture(0)
nativeClearItems()
nativeAddItem("Base.Hammer")
local memory=Memory.new(nil,{contamination="balanced"})
local rules=bridge:rules()
local first=memory:accept(observed(1,true),rules)
for visit=1,5 do
    nativeAddItem("Base.Nails")
    assert(memory:accept(observed(1+visit*24,true),rules).interval.learning.accepted)
end
nativeSelectFixture(1)
nativeClearItems()
nativeAddItem("Base.Hammer")
local second=memory:accept(observed(122,true),rules)
assert(second.forecasts["24_72h"].status=="estimated")
local changedRules={signature="different-visible-rules-generation",inspectionPolicy="ordinary_gameplay"}
local refreshed=memory:accept(observed(123,false),changedRules)
assert(refreshed.forecasts["24_72h"].status=="unknown")
local saved=memory:serialize()
local old=saved.containers[first.containerId].forecasts["24_72h"]
local publicStatus
for _,record in ipairs(memory:records()) do
    if record.id=="memory:"..first.containerId then
        publicStatus=(record.properties.forecasts["24_72h"] or {}).status
    end
end
local summary="oldRules="..saved.containers[first.containerId].rulesSignature
    .." activeRules="..saved.learning.rulesSignature.." refreshedStatus="..refreshed.forecasts["24_72h"].status
    .." otherSavedStatus="..tostring(old and old.status).." otherPublicStatus="..tostring(publicStatus)
assert(old and old.status=="unknown" and old.historicalStatus=="estimated" and old.applicability=="historical")
assert(old.inactiveReason=="model_generation_retired")
assert(old.baselineId==saved.containers[first.containerId].baseline.id)
assert(publicStatus~="estimated","a direct rules-generation change must withdraw public forecasts from the incompatible generation\n"..summary)
for _,mode in ipairs({{}, {learning=false}, {inference=false}}) do
    mode.contamination,mode.reminders="balanced",true
    local direct=Memory.new(nil,mode)
    local oldRules={signature="old-direct-rules",properties={intervalHours={value=12,source="verified_session_property",verified=true}},
        schedule={verified=true,family="periodic",timeBasis="game_hours",phaseHours=0}}
    local nextRules={signature="new-direct-rules",properties={intervalHours={value=24,source="verified_session_property",verified=true}},
        schedule={verified=true,family="periodic",timeBasis="game_hours",phaseHours=0}}
    nativeSelectFixture(0)
    local firstDirect=direct:accept(observed(1,true),oldRules)
    direct:annotate(firstDirect.containerId,{reminderGameHours=3})
    nativeSelectFixture(1)
    direct:accept(observed(2,true),nextRules)
    direct=Memory.new(assert(Json.decode(Json.encode(direct:serialize()))))
    for _,record in ipairs(direct:records()) do
        if record.id=="memory:"..firstDirect.containerId then
            assert(record.properties.ruleStatus.firstPossibleGameHours==nil)
            assert(record.properties.ruleStatus.reason=="incompatible_scope_or_rules")
        end
    end
    assert(direct:serialize().containers[firstDirect.containerId].ruleStatus.firstPossibleGameHours==12)
    local due=direct:dueReminders({gameHours=3},2)
    assert(#due.notifications==1 and due.notifications[1].dueGameHours==3)
end
bridge:shutdown()
return "PASS "..summary.."; incompatible direct windows stay historical and cannot postpone reminders with learning enabled or disabled"
