if package and package.path then
    local root = (arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
    package.path = root .. "/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;" .. package.path
end
local Learning = require "KnoxAtlas/Learning"
local function holdout(id)
    local hash = 0
    for index = 1, #id do hash = (hash * 31 + string.byte(id, index)) % 104729 end
    return hash % 5 == 0
end
local training, buildings = nil, {}
for index = 1, 1000 do
    local id = "calibration-building-" .. index
    if holdout(id) and #buildings < 20 then buildings[#buildings + 1] = id
    elseif not holdout(id) then training = training or id end
end
local function context(id, building, hours)
    return {id=id, scopeId="calibration-world", rulesSignature="rules", containerClass="crate",
        buildingId=building, elapsedHours=12, gameHours=hours, baselineId=id .. "-baseline"}
end
local function outcome(id, building, window, hours, positive, forecastId)
    return {id=id, scopeId="calibration-world", rulesSignature="rules", containerClass="crate",
        buildingId=building, windowId=window, lowerHours=hours, upperHours=hours + 12, elapsedHours=12,
        outcome=positive, sync="verified", identityQuality="verified", origin="natural", contamination={},
        baselineId=forecastId and forecastId .. "-baseline", forecastId=forecastId}
end
local model, initial
initial, model = Learning.forecast(nil, context("abstention", buildings[1], 0))
assert(initial.probability == nil, "Sparse evidence must abstain")
model = Learning.updateRevisit(model, outcome("abstention-outcome", buildings[1], "abstention-window", 0, true, "abstention"))
for index = 1, 20 do
    model = Learning.updateRevisit(model, outcome("training-" .. index, training, "training-" .. index, 0, index % 2 == 0))
end
for index = 1, 100 do
    local building = buildings[(index - 1) % 20 + 1]
    local window = math.floor((index - 1) / 20) + 1
    local id = "forecast-" .. index
    local prediction
    prediction, model = Learning.forecast(model, context(id, building, window * 24))
    model = Learning.updateRevisit(model, outcome("outcome-" .. index, building, "window-" .. window,
        window * 24, index % 2 == 0, id))
end
local summary = Learning.revisitSummary(model).calibration
assert(summary.prospectiveOutcomes == 100 and summary.abstentions == 1, "Only held-out stored forecasts contribute")
assert(summary.brier == 0.25 and summary.constantBaselineBrier == 0.25, "Every half-probability prediction has squared error one quarter")
assert(#summary.reliabilityBins == 10, "Reliability summaries have ten bounded ordered bins")
local bin = summary.reliabilityBins[6]
assert(bin.count == 100 and bin.meanPredicted == 0.5 and bin.observedFrequency == 0.5,
    "The [0.5,0.6) bin contains one hundred predictions and fifty observed positives")
local interval = bin.observedFrequencyInterval
assert(math.abs(interval.lower - 0.4038315303659957) < 1e-10
    and math.abs(interval.upper - 0.5961684696340044) < 1e-10,
    "Wilson 95 percent limits match the independent 50/100 calculation")
assert(summary.brierInterval.lower < 0.25 and summary.brierInterval.upper > 0.25,
    "Brier uncertainty reports a bounded finite-sample interval")
assert(summary.abstentionCoverage.evaluatedOutcomes == 101
    and summary.abstentionCoverage.forecastCoverage == 100 / 101
    and summary.abstentionCoverage.abstentionRate == 1 / 101,
    "Coverage includes the held-out abstention in its denominator")
assert(summary.abstentionCoverage.noClaimBaseline.abstentions == 101
    and summary.abstentionCoverage.noClaimBaseline.forecastCoverage == 0,
    "The no-claim baseline keeps all outcomes and invents no loss")
local qualified = Learning.forecast(model, context("qualified", buildings[1], 200))
assert(qualified.probability == 0.5 and qualified.calibration.percentageEnabled,
    "Qualified public percentages remain controlled by the producer")
assert(qualified.calibration.abstentions == 1, "The same comparable group retains its abstention coverage")
local incompatible = Learning.forecast(model, {id="unqualified", scopeId="calibration-world", rulesSignature="rules",
    containerClass="wardrobe", buildingId=buildings[1], elapsedHours=12, gameHours=200, baselineId="other"})
assert(incompatible.probability == nil and not incompatible.calibration.percentageEnabled,
    "A calibrated crate group cannot enable percentages for an unmeasured wardrobe")
print("PASS public prospective calibration bins, independent uncertainty oracle, abstention coverage, and per-group percentage gate")
return "PASS public calibration diagnostics"
