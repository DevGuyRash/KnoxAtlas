local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local Memory=require "KnoxAtlas/Memory"
local Json=require "KnoxAtlas/Json"
local rules={signature="forecast-rules",inspectionPolicy="ordinary_gameplay"}

local function observed(hours,inspection,nails,fixture)
    fixture=fixture or 0
    return {visible=true,scopeId="forecast-world",identityQuality="composed",origin="unknown",containerKind="fixture",
        containerClass="crate",buildingId=fixture==0 and "B" or "C",ownStorage=false,
        gameHours=hours,sessionMs=hours*3600000,sessionId="forecast-session",inspectionId=inspection,
        sync="verified",runtimeMode="singleplayer",settled=true,pendingTransfers=0,countsComplete=true,
        counts={["Base.Hammer"]=1,["Base.Nails"]=nails>0 and nails or nil},
        countSemantics="direct_item_entries",countSource="native_direct_entries",contamination={},
        locator={x=100+fixture*10,y=200,z=0,mapId="forecast-map",objectIndex=0,containerIndex=0,
            objectType="crate",sprite="crate-sprite",continuitySession="forecast-session",replacementToken="forecast-epoch"}}
end

local function savedRecord(memory,id)
    return memory:serialize().containers[id]
end

local function publicForecasts(memory,id)
    for _,record in ipairs(memory:records()) do
        if record.id=="memory:"..id then return record.properties.forecasts end
    end
    error("missing public memory record")
end

local function noCurrentEstimate(memory,id,label)
    for _,forecast in pairs(publicForecasts(memory,id)) do
        assert(forecast.status~="estimated",label)
        assert(forecast.probability==nil,label)
    end
end

local function trained()
    local memory=Memory.new(nil,{contamination="balanced"})
    local first=memory:accept(observed(1,"first",0),rules)
    for visit=1,5 do
        assert(memory:accept(observed(1+24*visit,"visit-"..visit,visit),rules).interval.learning.accepted)
    end
    assert(publicForecasts(memory,first.containerId)["24_72h"].status=="estimated")
    return memory,first.containerId
end

local conflicts={
    {reason="transfer_delta_conflicts_with_baseline",deltas={["Base.Hammer"]=-2}},
    {reason="transfer_clock_session_mismatch",sessionId="other-session"},
    {reason="transfer_older_than_baseline",sessionMs=120*3600000},
    {reason="confirmed_transfer_snapshots_conflict",beforeCounts={["Base.Hammer"]=1,["Base.Nails"]=5},
        afterCounts={["Base.Hammer"]=1,["Base.Nails"]=7}},
    {reason="transfer_snapshot_does_not_match_baseline",beforeCounts={["Base.Hammer"]=1,["Base.Nails"]=6},
        afterCounts={["Base.Hammer"]=1,["Base.Nails"]=7}},
    {reason="transfer_deltas_do_not_match_confirmed_snapshot",afterCounts={["Base.Hammer"]=1,["Base.Nails"]=7}},
}

for index,case in ipairs(conflicts) do
    local memory,id=trained()
    local before=savedRecord(memory,id)
    local learned=Json.encode(memory:serialize().learning)
    local action={id="conflicting-action-"..index,confirmed=true,containerId=id,playerOrigin=true,
        sessionId="forecast-session",gameHours=122,sessionMs=122*3600000,deltas={["Base.Nails"]=1}}
    for name,value in pairs(case) do if name~="reason" then action[name]=value end end
    local result=memory:transfer(action)
    assert(result.stateChanged and not result.changed and result.reason==case.reason)
    noCurrentEstimate(memory,id,"a confirmed conflict immediately withdraws its estimate")
    local saved=savedRecord(memory,id)
    assert(Json.encode(saved.baseline.counts)==Json.encode(before.baseline.counts))
    assert(Json.encode(saved.journal)==Json.encode(before.journal))
    assert(Json.encode(saved.changes)==Json.encode(before.changes))
    assert(Json.encode(memory:serialize().learning)==learned,"a rejected own-action reconciliation cannot alter learning")
    local historical=saved.forecasts["24_72h"]
    assert(historical.status=="unknown" and historical.historicalStatus=="estimated")
    assert(historical.id==before.forecasts["24_72h"].id and historical.applicability=="historical")
    assert(historical.inactiveReason=="unresolved_own_action")
    local bytes=#Json.encode(memory:serialize())
    for retry=1,10 do assert(memory:transfer(action).stateChanged) end
    assert(#Json.encode(memory:serialize())==bytes,"repeated rejected reconciliation cannot append evidence or history")
    memory=Memory.new(assert(Json.decode(Json.encode(memory:serialize()))))
    noCurrentEstimate(memory,id,"historical forecasts remain inactive after restoration")
    assert(memory:accept(observed(123,"visit-5",5),rules).inspection~="coalesced")
    noCurrentEstimate(memory,id,"the first direct reconciliation cannot erase the conflicted crossing")
    assert(not memory:accept(observed(145,"crossing",6),rules).interval.learning.accepted)
    assert(memory:accept(observed(169,"fresh",7),rules).interval.learning.accepted)
    assert(memory:accept(observed(170,"fresh",7),rules).inspection=="coalesced")
end

local memory,id=trained()
memory:annotate(id,{note="Preserve this observation",bookmark=true,reminderGameHours=150})
local original=savedRecord(memory,id)
local second=memory:accept(observed(122,"second",0,1),rules)
assert(second.forecasts["24_72h"].status=="estimated")
local changedRules={signature="different-rules",inspectionPolicy="ordinary_gameplay"}
local pending=observed(123,"second",0,1)
pending.sync="incomplete"
local transition=memory:accept(pending,changedRules)
assert(transition.recordsChanged and transition.inspection=="incomplete")
noCurrentEstimate(memory,id,"a rules transition retires other records before another synchronized sample")
local retired=savedRecord(memory,id)
assert(retired.forecasts["24_72h"].historicalStatus=="estimated")
assert(retired.forecasts["24_72h"].inactiveReason=="model_generation_retired")
assert(retired.note==original.note and retired.bookmark==original.bookmark)
assert(Json.encode(retired.baseline)==Json.encode(original.baseline))
assert(Json.encode(retired.changes)==Json.encode(original.changes))
assert(retired.reminderGameHours==150)
memory=Memory.new(assert(Json.decode(Json.encode(memory:serialize()))))
noCurrentEstimate(memory,id,"restoration cannot reactivate an incompatible forecast")
for generation=1,30 do
    local nextRules={signature=generation%2==0 and rules.signature or changedRules.signature,inspectionPolicy="ordinary_gameplay"}
    pending.gameHours,pending.sessionMs=124+generation,(124+generation)*3600000
    memory:accept(pending,nextRules)
    noCurrentEstimate(memory,id,"returning to an earlier rule signature cannot revive its retired generation")
    local saved=memory:serialize()
    assert(saved.learning.previousGeneration.previousGeneration==nil,"retirement metadata cannot retain a recursive model archive")
    assert(#saved.learning.forecastOrder==0 and #saved.learning.groupOrder==0)
    local slots,forecastBytes=0,0
    for _,record in pairs(saved.containers) do
        local retained=0
        for _ in pairs(record.forecasts or {}) do retained=retained+1 end
        assert(retained<=5,"each container retains at most its existing five forecast slots")
        slots=slots+retained
        forecastBytes=forecastBytes+#Json.encode(record.forecasts or {})
    end
    assert(slots<=10,"history stays within the original five forecast slots on each of two containers")
    assert(memory:summary().storage.aggregateBytes>=#Json.encode(saved.learning)+forecastBytes,
        "aggregate accounting includes serialized inactive forecast history")
    assert(memory:summary().learning.calibration.prospectiveOutcomes==0)
end
memory:configure({reminders=true})
local reminded=memory:dueReminders({gameHours=150},2)
assert(#reminded.notifications==1 and reminded.notifications[1].dueGameHours==150,
    "a historical empirical forecast cannot alter a saved manual reminder")

local eligibility={
    {name="own storage",apply=function(value,key) value:annotate(key,{ownStorage=true}) end,
        undo=function(value,key) value:annotate(key,{ownStorage=false}) end},
    {name="excluded container",apply=function(value,key) value:exclude(key,true) end,
        undo=function(value,key) value:exclude(key,false) end},
    {name="inference disabled",apply=function(value) value:configure({inference=false}) end,
        undo=function(value) value:configure({inference=true}) end},
    {name="learning disabled",apply=function(value) value:configure({learning=false}) end,
        undo=function(value) value:configure({learning=true}) end},
    {name="fixture retention disabled",apply=function(value) value:configure({includeNatural=false}) end,
        undo=function(value) value:configure({includeNatural=true}) end},
    {name="strict contamination",apply=function(value) value:configure({contamination="strict"}) end,
        undo=function(value) value:configure({contamination="balanced"}) end},
    {name="direct property policy",apply=function(value) value:configure({directProperties=false}) end,
        undo=function(value) value:configure({directProperties=true}) end},
}
for _,case in ipairs(eligibility) do
    local value,key=trained()
    case.apply(value,key)
    noCurrentEstimate(value,key,case.name.." must withdraw current estimates")
    value=Memory.new(assert(Json.decode(Json.encode(value:serialize()))))
    noCurrentEstimate(value,key,case.name.." remains withdrawn after restoration")
    case.undo(value,key)
    noCurrentEstimate(value,key,case.name.." cannot restore an old estimate before a new sample")
end
local annotated,key=trained()
local forecastId=publicForecasts(annotated,key)["24_72h"].id
annotated:annotate(key,{note="A private note",bookmark=true,reminderGameHours=200})
annotated:setManual(key,true)
assert(publicForecasts(annotated,key)["24_72h"].id==forecastId,
    "notes, bookmarks, manual completion and reminders do not change forecast eligibility")
for _,mode in ipairs({{}, {learning=false}, {inference=false}}) do
    mode.contamination,mode.reminders="balanced",true
    local direct=Memory.new(nil,mode)
    local oldRules={signature="old-direct-rules",properties={intervalHours={value=12,source="verified_session_property",verified=true}},
        schedule={verified=true,family="periodic",timeBasis="game_hours",phaseHours=0}}
    local nextRules={signature="new-direct-rules",properties={intervalHours={value=24,source="verified_session_property",verified=true}},
        schedule={verified=true,family="periodic",timeBasis="game_hours",phaseHours=0}}
    local first=direct:accept(observed(1,"first",0),oldRules)
    direct:annotate(first.containerId,{reminderGameHours=3})
    direct:accept(observed(2,"second",0,1),nextRules)
    direct=Memory.new(assert(Json.decode(Json.encode(direct:serialize()))))
    for _,record in ipairs(direct:records()) do
        if record.id=="memory:"..first.containerId then
            assert(record.properties.ruleStatus.firstPossibleGameHours==nil,
                "a retired direct rule window cannot remain current even when private learning is disabled")
            assert(record.properties.ruleStatus.reason=="incompatible_scope_or_rules")
        end
    end
    assert(savedRecord(direct,first.containerId).ruleStatus.firstPossibleGameHours==12,
        "the historical rule window remains available as private evidence")
    local due=direct:dueReminders({gameHours=3},2)
    assert(#due.notifications==1 and due.notifications[1].dueGameHours==3,
        "an incompatible direct rule cannot postpone the user's manual reminder")
end
print("PASS six immediate transfer conflicts, retained inactive forecast history, restored crossing abstention, pending rules transitions, bounded repeated generations, seven eligibility mutators, independent annotations and direct-rule reminders with learning enabled or disabled")
