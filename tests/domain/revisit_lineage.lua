local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local Learning=require "KnoxAtlas/Learning"
local Json=require "KnoxAtlas/Json"

local function context(id,lineage,cluster,hours)
    return {id=id,scopeId="lineage-world",rulesSignature="rules",containerClass="crate",
        lineageId=lineage,dependenceClusterId=cluster,buildingId=cluster,elapsedHours=24,
        gameHours=hours or 0,baselineId=id.."-baseline"}
end
local function outcome(id,lineage,cluster,window,forecast)
    local value=context(id,lineage,cluster)
    value.windowId,value.lowerHours,value.upperHours=window,0,24
    value.outcome,value.sync,value.identityQuality,value.origin=true,"verified","verified","natural"
    value.contamination={}
    if forecast then value.forecastId,value.baselineId=forecast.id,forecast.baselineId end
    return value
end
local model
for index=1,5 do
    model=Learning.updateRevisit(model,outcome("train-"..index,"fixture-one","B","window-"..index))
end
local before=Json.encode(model.groups)
local forecast
forecast,model=Learning.forecast(model,context("changed-label","fixture-one","A"))
assert(not forecast.buildingHoldout,"a physical fixture retains its training fold when its reported label changes")
local scored
model,scored=Learning.updateRevisit(model,outcome("reclassified","fixture-one","A","shared-window",forecast))
assert(scored.accepted and not scored.heldOut and not scored.forecastScored)
local revision=model.revision
for index=1,20 do
    local alias="alias-"..index
    local current
    current,model=Learning.forecast(model,context("alias-forecast-"..index,"fixture-one",alias))
    assert(not current.buildingHoldout)
    local duplicate
    model,duplicate=Learning.updateRevisit(model,outcome("alias-outcome-"..index,"other-fixture-"..index,alias,"shared-window"))
    assert(not duplicate.accepted and duplicate.reason=="correlated_cluster",
        "new fixtures using a known alias cannot multiply one building opportunity")
end
assert(model.revision==revision and Learning.revisitSummary(model).calibration.buildings==0)
model=assert(Json.decode(Json.encode(model)))
local restored
restored,model=Learning.forecast(model,context("restored","other-fixture-1","alias-1"))
assert(not restored.buildingHoldout,"serialized aliases preserve the same building fold")

local independent
local independentContext=context("independent-forecast","heldout-fixture","F")
independent,model=Learning.forecast(model,independentContext)
assert(independent.buildingHoldout)
model,scored=Learning.updateRevisit(model,outcome("independent-outcome","heldout-fixture","F","heldout-window",independentContext))
assert(scored.forecastScored and Learning.revisitSummary(model).calibration.prospectiveOutcomes==1)
local retainedGroups=Json.encode(model.groups)
local retainedCalibration=Json.encode(model.calibration)
local conflicted
model,conflicted=Learning.updateRevisit(model,outcome("merge-conflict","fixture-one","F","merge-window"))
assert(not conflicted.accepted and conflicted.reason=="dependence_lineage_merge_requires_model_retirement")
assert(Json.encode(model.groups)==retainedGroups and Json.encode(model.calibration)==retainedCalibration,
    "a newly discovered dependence preserves the forecasts and bad outcomes already recorded")
local summary=Learning.revisitSummary(model)
assert(summary.calibration.prospectiveOutcomes==1 and not summary.calibration.percentageEnabled
    and summary.calibration.suspendedBy=="dependence_lineage_merge_requires_model_retirement")
local suspended=Learning.forecast(model,context("suspended","fixture-one","B"))
assert(suspended.status=="unknown" and suspended.probability==nil)
local cached=Learning.forecast(model,independentContext)
assert(cached.status=="unknown" and cached.probability==nil,
    "requesting a retained forecast cannot recover its old confidence after a lineage conflict")
local legacy=assert(Json.decode(Json.encode(model)))
legacy.lineages=nil
local legacyForecast,legacyModel=Learning.forecast(legacy,context("legacy-forecast","heldout-fixture","F"))
assert(legacyForecast.calibration.suspendedBy=="legacy_training_lineage_unverified")
legacyModel,scored=Learning.updateRevisit(legacyModel,outcome("legacy-outcome","heldout-fixture","F","legacy-window",
    {id="legacy-forecast",baselineId="legacy-forecast-baseline"}))
assert(not scored.forecastScored and scored.calibration.suspendedBy=="legacy_training_lineage_unverified"
    and not scored.calibration.percentageEnabled and Learning.revisitSummary(legacyModel).calibration.prospectiveOutcomes==1)
assert(Json.encode(legacyModel.groups)==retainedGroups)

local bounded
for index=1,2048 do
    local ignored
    ignored,bounded=Learning.forecast(bounded,context("capacity-"..index,"capacity-fixture-"..index,"B"))
end
local rejected
bounded,rejected=Learning.updateRevisit(bounded,outcome("overflow","overflow-fixture","B","overflow-window"))
assert(not rejected.accepted and rejected.reason=="revisit_lineage_capacity_reached")
assert(Learning.revisitSummary(bounded).lineage.retained==2048)
local earlier,afterEarlier=Learning.forecast(bounded,context("retained-first","capacity-fixture-1","B"))
assert(not earlier.buildingHoldout and Learning.revisitSummary(afterEarlier).lineage.retained==2048,
    "capacity cannot evict the first physical identity to admit a new one")
local nextRules=context("new-generation","new-fixture","A")
nextRules.rulesSignature="new-rules"
local fresh,newGeneration=Learning.forecast(bounded,nextRules)
assert(fresh.observations==0 and Learning.revisitSummary(newGeneration).lineage.retained==1
    and Learning.revisitSummary(bounded).lineage.retained==2048,
    "the existing rules generation retirement releases its bounded identity ledger")
assert(before~=retainedGroups,"the independent test exercised model updates before checking preservation")
print("PASS retained physical and building aliases, independent holdout scoring, correlated opportunity suppression, conflict preservation, legacy abstention, bounded admission, and generation retirement")
return "PASS revisit lineage"
