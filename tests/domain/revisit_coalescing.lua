local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local Memory=require "KnoxAtlas/Memory"
local Json=require "KnoxAtlas/Json"
local rules={signature="coalescing-rules",inspectionPolicy="ordinary_gameplay"}

local function observed(hours,inspection,nails,verified)
    return {visible=true,scopeId="coalescing-world",identityQuality=verified and "verified" or "composed",
        origin=verified and "natural" or "unknown",containerKind="fixture",containerClass="crate",buildingId="B",
        ownStorage=false,gameHours=hours,sessionMs=hours*3600000,sessionId="coalescing-session",
        inspectionId=inspection,sync="verified",runtimeMode="singleplayer",settled=true,pendingTransfers=0,
        counts={["Base.Hammer"]=1,["Base.Nails"]=nails>0 and nails or nil},countSemantics="direct_item_entries",
        countsComplete=true,countSource="native_direct_entries",contamination={},locator={id=verified and "stable-crate" or nil,
            x=100,y=200,z=0,mapId="coalescing-map",objectIndex=0,containerIndex=0,objectType="crate",sprite="crate-sprite",
            continuitySession="coalescing-session",replacementToken="coalescing-tile-epoch"}}
end

local exclusions={
    {name="claim",field="claimed",value=true,strong=true},
    {name="construction",field="constructed",value=true,strong=true},
    {name="own storage",field="ownStorage",value=true,strong=true},
    {name="known deposit",field="contamination",value={"known_other_player_deposit"},strong=true},
    {name="recognized conversion",field="transformations",value={"recognized_conversion"},strong=true},
    {name="keyed contamination",field="contamination",value={known_other_player_deposit=true},strong=true},
    {name="game clock rollback",field="gameHours",value=120,strong=true},
    {name="session clock rollback",field="sessionMs",value=120*3600000,strong=true},
    {name="stabilized synchronization",field="sync",value="stabilized",strong=true},
    {name="incomplete synchronization",field="sync",value="incomplete",strong=true},
    {name="partial direct counts",field="countsComplete",value=false,strong=true},
    {name="unsupported count semantics",field="countSemantics",value="recursive_contents",strong=true},
    {name="missing count completeness",field="countsComplete"},
    {name="derived count provenance",field="countSource",value="confirmed_own_transfer_adjustment"},
    {name="missing count provenance",field="countSource"},
    {name="unknown runtime mode",field="runtimeMode",value="unknown"},
    {name="multiplayer runtime mode",field="runtimeMode",value="multiplayer"},
    {name="missing runtime mode",field="runtimeMode"},
    {name="missing session identity",field="sessionId"},
    {name="different session identity",field="sessionId",value="other-session"},
    {name="floor lifecycle",field="containerKind",value="floor"},
}

local function record(memory,id)
    return memory:serialize().containers[id]
end

local function noEstimate(memory,id,reason)
    for _,forecast in pairs(record(memory,id).forecasts) do
        assert(forecast.status~="estimated",reason.." cannot retain an estimated forecast")
    end
end

local function trained(verified,contamination)
    local memory=Memory.new(nil,{contamination=contamination})
    local first=memory:accept(observed(1,"visit-1",0,verified),rules)
    for visit=1,5 do
        local result=memory:accept(observed(1+24*visit,"visit-"..(1+24*visit),visit,verified),rules)
        assert(result.interval.learning.accepted,"the clean reference intervals must train")
    end
    assert(record(memory,first.containerId).forecasts["24_72h"].status=="estimated")
    return memory,first.containerId
end

local checks=0
for _,mode in ipairs({{name="balanced empirical",contamination="balanced"},
    {name="strict verified identity",contamination="strict",verified=true},
    {name="balanced verified identity",contamination="balanced",verified=true}}) do
    for _,case in ipairs(exclusions) do
        if not mode.verified or case.strong then
            local label=mode.name.." / "..case.name
            local memory,id=trained(mode.verified,mode.contamination)
            local mechanics=Json.encode(memory:summary().learning.mechanics)
            local sample=observed(122,"visit-121",5,mode.verified)
            sample[case.field]=case.value
            local flagged=memory:accept(sample,rules)
            assert(flagged.inspection~="coalesced",label.." is a new eligibility fact")
            noEstimate(memory,id,label)
            memory:accept(observed(123,"visit-121",5,mode.verified),rules)
            noEstimate(memory,id,label.." cleared during the same inspection")
            local duplicate=memory:accept(observed(124,"visit-121",5,mode.verified),rules)
            assert(duplicate.inspection=="coalesced",label.." still coalesces true duplicates")
            memory=Memory.new(assert(Json.decode(Json.encode(memory:serialize()))))
            local crossing=memory:accept(observed(145,"visit-145",6,mode.verified),rules)
            assert(crossing.interval and not crossing.interval.learning.accepted,label.." remains excluded after restoration")
            assert(Json.encode(memory:summary().learning.mechanics)==mechanics,label.." cannot alter mechanics")
            local clean=memory:accept(observed(169,"visit-169",7,mode.verified),rules)
            assert(clean.interval.learning.accepted,label.." recovers after a fresh direct baseline")
            if not mode.verified then assert(clean.interval.evidenceBasis=="loaded_fixture_empirical") end
            assert(memory:summary().learning.calibration.prospectiveOutcomes==0,label.." cannot add held-out calibration")
            checks=checks+1
        end
    end
end

local memory,id=trained(false,"balanced")
local revision=memory:summary().learning.revision
local duplicate=observed(122,"visit-121",5)
assert(memory:accept(duplicate,rules).inspection=="coalesced","advancing clocks alone are a duplicate")
assert(memory:summary().learning.revision==revision)
local changed=observed(123,"visit-121",5)
changed.countSemanticsVerified=true
assert(memory:accept(changed,rules).inspection~="coalesced","verified count semantics are retained")
local causal=observed(124,"visit-121",5)
causal.countSemanticsVerified=true;causal.naturalConfirmed=true;causal.preCountKnownUntouched=true
assert(memory:accept(causal,rules).inspection~="coalesced","causal annotations cannot vanish during coalescing")
assert(memory:summary().learning.revision==revision,"same-inspection metadata cannot create an independent trial")
local reclassified=observed(125,"visit-121",5)
reclassified.buildingId="A"
local regrouped=memory:accept(reclassified,rules)
assert(regrouped.inspection~="coalesced" and regrouped.forecasts["24_72h"].status=="estimated",
    "changing the observed building refreshes forecast ownership without adding a trial")
local newEvidence={signature=rules.signature,inspectionPolicy=rules.inspectionPolicy,eligibilityEvidence="verified-threshold"}
local regroupedEvidence=memory:accept(reclassified,newEvidence)
assert(regroupedEvidence.inspection~="coalesced" and regroupedEvidence.forecasts["24_72h"].status=="unknown",
    "changed eligibility evidence cannot borrow a differently grouped cohort")

local legacy,legacyId=trained(true,"strict")
local legacySaved=legacy:serialize()
legacySaved.containers[legacyId].baseline.countsComplete=false
legacySaved.containers[legacyId].baseline.countsCompleteSupplied=nil
legacy=Memory.new(legacySaved)
assert(legacy:accept(observed(145,"visit-145",6,true),rules).interval.learning.accepted,
    "an older snapshot without a completeness marker retains the verified-identity contract")

local unresolved,unresolvedId=trained(false,"balanced")
local conflicting=unresolved:transfer({id="conflicting-own-action",confirmed=true,containerId=unresolvedId,
    sessionId="coalescing-session",gameHours=122,sessionMs=122*3600000,deltas={["Base.Hammer"]=-2}})
assert(conflicting.stateChanged and not conflicting.changed)
local resolvedSample=unresolved:accept(observed(122,"visit-121",5),rules)
assert(resolvedSample.inspection~="coalesced","a pending own-action conflict is an eligibility change")
noEstimate(unresolved,unresolvedId,"unresolved own action")
unresolved:accept(observed(123,"visit-121",5),rules)
assert(not unresolved:accept(observed(145,"visit-145",6),rules).interval.learning.accepted,
    "a fresh-looking sample cannot erase an unresolved own-action crossing")
assert(unresolved:accept(observed(169,"visit-169",7),rules).interval.learning.accepted)

local private=Memory.new(nil,{itemDetail=false,contamination="balanced"})
local hidden=observed(1,"private-visit",0)
hidden.counts={["SecretModule.Tool"]=1};hidden.instanceIdsVerified=true;hidden.instanceIds={"SecretModule.Instance"}
hidden.transformations={{from="SecretModule.Old",to="SecretModule.New"}}
local first=private:accept(hidden,rules)
assert(private:accept(hidden,rules).inspection=="coalesced","counts-only duplicates retain their privacy contract")
local saved=Json.encode(private:serialize())
assert(not saved:find("SecretModule",1,true),"counts-only storage retains no item, instance, or transformation identity")
local remembered=record(private,first.containerId)
assert(remembered.inspected and remembered.observedEmpty==false and not remembered.contentsRemembered)
assert(remembered.baseline.counts==nil and remembered.baseline.count==nil and remembered.baseline.instanceIds==nil)
local strict=Memory.new()
strict:accept(observed(1,"strict-1",0),rules)
assert(not strict:accept(observed(25,"strict-25",1),rules).interval.learning.accepted,
    "strict mode never promotes composed unknown-origin observations")
print("PASS "..checks.." exclusion lifecycles, eligibility metadata changes, duplicate coalescing, direct-baseline recovery, private counts-only memory, and strict abstention")
