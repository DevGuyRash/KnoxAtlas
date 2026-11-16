local JobBoundary=require "KnoxAtlas/JobBoundary"
local Json = require "KnoxAtlas/Json"
local Text = require "KnoxAtlas/Text"
local Data = require "KnoxAtlas/CatalogData"
local Catalog = {}

local LIMITS = {entities = 80000, records = 160000, relations = 400000, sources = 128,
    claims = 128, aliases = 64, tokens = 128, postings = 2000000, points = 240000,
    textPostings = 2000000, textGrams = 8192, textValues = 256, textBytes = 16384}
local evidenceTypes = {definition = true, placement = true, possible_source = true,
    conditional_spawn = true, observation = true, annotation = true, inference = true}
local applicabilityTypes = {matched = true, unknown = true, incompatible = true}

local function finite(n) return type(n) == "number" and n == n and math.abs(n) < math.huge end
local function identifier(value)
    return type(value) == "string" and #value > 0 and #value <= 256 and not value:find("[%z\1-\31]")
end

local function arraySize(value, label, work)
    if not Json.isDataTable(value) then JobBoundary.fail(label .. " must be an array", 0) end
    local count, largest = 0, 0
    for key in pairs(value) do
        if type(key) ~= "number" or key < 1 or key ~= math.floor(key) then JobBoundary.fail(label .. " must be an array", 0) end
        count, largest = count + 1, math.max(largest, key)
        if work then work() end
    end
    if count ~= largest then JobBoundary.fail(label .. " cannot be sparse", 0) end
    return count
end

local function point(value)
    if type(value) ~= "table" or not finite(value.x) or not finite(value.y)
        or math.abs(value.x) > 10000000 or math.abs(value.y) > 10000000
        or not finite(value.z) or value.z ~= math.floor(value.z) or value.z < -32 or value.z > 64
        or not identifier(value.mapId) then return nil end
    return {x = value.x, y = value.y, z = value.z, mapId = value.mapId}
end

local EMPTY_OBJECT,EMPTY_ARRAY={},Json.array()

local function intern(value,strings)
    if type(value)~="string" or not strings then return value end
    local shared=strings[value]
    if not shared then strings[value]=value;shared=value end
    return shared
end

local function copyData(value, work, depth, seen, budget)
    if value == Json.null then return Json.null end
    local kind = type(value)
    budget.count = budget.count + 1
    if budget.count > (budget.limit or 100000) or depth > 24 then JobBoundary.fail("catalog record data limit exceeded", 0) end
    work()
    if kind == "nil" or kind == "boolean" then return value end
    if kind == "number" then
        if not finite(value) then JobBoundary.fail("non-finite catalog value", 0) end
        return value
    end
    if kind == "string" then
        if #value > 262144 then JobBoundary.fail("catalog string limit exceeded", 0) end
        return intern(value,budget.strings)
    end
    if not Json.isDataTable(value) then JobBoundary.fail("catalog records must contain data only", 0) end
    if seen[value] then JobBoundary.fail("cyclic catalog record", 0) end
    seen[value] = true
    local out = Json.isArray(value) and Json.array() or {}
    for key, item in pairs(value) do
        if type(key) ~= "string" and (type(key) ~= "number" or key < 1 or key ~= math.floor(key)) then
            JobBoundary.fail("invalid catalog data key", 0)
        end
        out[intern(key,budget.strings)] = copyData(item, work, depth + 1, seen, budget)
    end
    seen[value] = nil
    local empty=true
    for _ in pairs(out) do empty=false;break end
    if empty then return Json.isArray(out) and EMPTY_ARRAY or EMPTY_OBJECT end
    return out
end

local function copy(value, work, strings)
    local out=copyData(value,work,1,{}, {count=0,strings=strings})
    if out==EMPTY_OBJECT then return {} end
    if out==EMPTY_ARRAY then return Json.array() end
    return out
end

local function normalizeClaim(raw, sourceId, lineageId, fallbackId, work, budget)
    if type(raw) ~= "table" then JobBoundary.fail("claim must be a record", 0) end
    local evidence = raw.evidence or raw.evidenceClass
    if not evidenceTypes[evidence] then JobBoundary.fail("unsupported evidence class", 0) end
    local applicability = raw.applicability or "unknown"
    if not applicabilityTypes[applicability] then JobBoundary.fail("invalid claim applicability", 0) end
    local id = raw.id or raw.claimId or fallbackId
    if not identifier(id) then JobBoundary.fail("invalid claim ID", 0) end
    lineageId = raw.lineageId or lineageId
    if not identifier(lineageId) then JobBoundary.fail("invalid claim lineage ID", 0) end
    local strings=budget and budget.strings
    local out = {id = intern(id,strings), sourceId = intern(sourceId,strings), lineageId = intern(lineageId,strings),
        evidence = intern(evidence,strings), applicability = intern(applicability,strings), certainty = intern(raw.certainty or "unknown",strings),
        conditions = copyData(raw.conditions or {}, work, 1, {}, budget or {count = 0})}
    if type(out.certainty) ~= "string" or #out.certainty > 128 then JobBoundary.fail("invalid claim certainty", 0) end
    local locationId = raw.locationId or raw.locationRef
    if locationId ~= nil and locationId ~= Json.null then
        if not identifier(locationId) then JobBoundary.fail("invalid location ID", 0) end
        out.locationId = intern(locationId,strings)
    end
    if raw.point ~= nil and raw.point ~= Json.null then
        out.point = point(raw.point)
        if not out.point then JobBoundary.fail("unsupported claim coordinates", 0) end
    end
    for _, key in ipairs({"observedGameHours", "effectiveDate", "fetchedAtUtc", "ageSeconds", "scopeId"}) do
        local value = raw[key]
        if value ~= nil and value ~= Json.null then
            if type(value) ~= "string" and not finite(value) then JobBoundary.fail("invalid claim " .. key, 0) end
            out[key] = intern(value,strings)
        end
    end
    if out.observedGameHours == nil and finite(raw.observedAtGameHours) then out.observedGameHours = raw.observedAtGameHours end
    return out
end

local function sourceRank(manifest, domain)
    local class = manifest.sourceClass or manifest.kind or manifest.type
    local native = class == "local" or class == "game" or class == "runtime" or class == "local_game"
        or manifest.localGame == true
    local explicit = type(manifest.fieldPrecedence) == "table" and manifest.fieldPrecedence[domain]
    if finite(explicit) and math.abs(explicit) <= 100000 then return explicit end
    if domain == "definition" then return native and 3000 or 1000 end
    if domain == "placement" then return native and 3000 or 1000 end
    if domain == "labels" then return native and 2000 or 1000 end
    return native and 2000 or 1000
end

local function normalizeRecord(raw, source, index, work, limits, strings)
    if type(raw) ~= "table" then JobBoundary.fail("entity must be a record", 0) end
    local id = raw.id or raw.entityId
    if not identifier(id) or not id:find(":", 1, true) then JobBoundary.fail("entity requires a namespaced strong ID", 0) end
    if not identifier(raw.kind) then JobBoundary.fail("entity requires a kind", 0) end
    local budget = {count = 0,strings=strings}
    local properties = copyData(raw.properties or {}, work, 1, {}, budget)
    if type(properties) ~= "table" or properties == Json.null then JobBoundary.fail("entity properties must be an object", 0) end
    for key, value in pairs(properties) do if value == Json.null then properties[key] = nil end end
    local name = raw.name
    if name == nil and type(raw.displayNames) == "table" then name = raw.displayNames.en end
    name = name or id
    if type(name) ~= "string" or #name > 4096 then JobBoundary.fail("invalid entity name", 0) end
    local out = {id = intern(id,strings), kind = intern(raw.kind,strings), name = intern(name,strings), aliases = {}, properties = properties,
        claims = {}, relationIds = {}, definitionSignature = intern(raw.definitionSignature or raw.definitionFingerprint,strings),
        sourceIds=source.entitySourceIds,lineageIds=source.entityLineageIds,independentLineageCount=1}
    local aliasSeen = {}
    arraySize(raw.aliases or {}, "entity aliases", work)
    for _, alias in ipairs(raw.aliases or {}) do
        if type(alias) ~= "string" or #alias > 4096 then JobBoundary.fail("invalid alias", 0) end
        if #out.aliases >= limits.aliases then JobBoundary.fail("entity alias limit exceeded", 0) end
        if not aliasSeen[alias] then out.aliases[#out.aliases + 1], aliasSeen[alias] = intern(alias,strings), true end
        work()
    end
    if raw.point ~= nil and raw.point ~= Json.null then
        out.point = point(raw.point)
        if not out.point then JobBoundary.fail("unsupported entity coordinates", 0) end
    end
    if raw.approach ~= nil and raw.approach ~= Json.null then
        out.approach = point(raw.approach)
        if not out.approach then JobBoundary.fail("unsupported approach coordinates", 0) end
    end
    arraySize(raw.claims or {}, "entity claims", work)
    for i, claim in ipairs(raw.claims or {}) do
        if i > limits.claims then JobBoundary.fail("entity claim limit exceeded", 0) end
        out.claims[#out.claims + 1] = normalizeClaim(claim, source.id, source.lineageId, id .. ":claim:" .. i, work, budget)
    end
    if #out.claims == 0 then
        out.claims[1] = {id = id .. ":claim:" .. source.id, sourceId = source.id, lineageId = source.lineageId,
            evidence = source.manifest.evidence or "definition", applicability = source.manifest.applicability or "unknown",
            certainty = "unknown", point = out.point, conditions = {}}
        if not evidenceTypes[out.claims[1].evidence] or not applicabilityTypes[out.claims[1].applicability] then
            JobBoundary.fail("invalid default evidence or applicability", 0)
        end
    end
    if raw.relationIds ~= nil then
        arraySize(raw.relationIds, "entity relation IDs", work)
        for i, relationId in ipairs(raw.relationIds) do
            if i > 1024 or not identifier(relationId) then JobBoundary.fail("invalid relation ID", 0) end
            out.relationIds[#out.relationIds + 1] = intern(relationId,strings); work()
        end
    end
    if #out.aliases==0 then out.aliases=EMPTY_OBJECT end
    if #out.relationIds==0 then out.relationIds=EMPTY_OBJECT end
    return out
end

local function normalizeRelation(raw, source, index, work, strings)
    if type(raw) ~= "table" or not identifier(raw.id) or not identifier(raw.from)
        or not identifier(raw.to) or not identifier(raw.kind) then JobBoundary.fail("invalid relation", 0) end
    return {id = intern(raw.id,strings), from = intern(raw.from,strings), to = intern(raw.to,strings), kind = intern(raw.kind,strings),
        conditions = copy(raw.conditions or {}, work,strings),
        claim = raw.claim and normalizeClaim(raw.claim, source.id, source.lineageId, raw.id .. ":claim", work,{count=0,strings=strings})
            or {id = raw.id .. ":claim", sourceId = source.id, lineageId = source.lineageId,
                evidence = "possible_source", applicability = source.manifest.applicability or "unknown",
                certainty = "conditional", conditions = {}}}
end

local function partitionSignature(partition)
    local manifest = partition.manifest or {}
    local encoded, err = Json.encode({manifest = manifest, coverage = partition.coverage or {}},
        {maxBytes = 131072, maxNodes = 8192, maxContainer = 2048})
    if not encoded then return nil, err end
    local version = partition.signature or manifest.contentHash or manifest.signature
    if version == nil then version = tostring(partition.records) .. ":" .. tostring(partition.relations) end
    return tostring(version) .. ":" .. #encoded .. ":" .. Json.checksum(encoded)
end

Catalog.partitionSignature=partitionSignature

local function relationAllowed(relation,filter)
    if not filter then return true end
    return (not filter.owned[relation.from] or filter.selected[relation.from])
        and (not filter.owned[relation.to] or filter.selected[relation.to])
        and (not relation.domain or filter.domains[relation.domain])
end

local function endpoints(data,index,filter)
    local from,to=Data.endpoint(data,index,"from"),Data.endpoint(data,index,"to")
    local domain=data.domains and Data.endpoint(data,index,"domains")
    local allowed=not filter or (not filter.owned[from] or filter.selected[from])
        and (not filter.owned[to] or filter.selected[to]) and (not domain or filter.domains[domain])
    return from,to,allowed
end

function Catalog.sourceRelationCount(partition,pulse)
    local count=#(partition.relations or {})
    local segments=partition.relationSegments or (partition.relationData and {{data=partition.relationData,
        filter=partition.relationFilter,limit=partition.relationData.count}}) or {}
    for _,segment in ipairs(segments) do
        if not segment.filter then count=count+segment.limit
        else
            for index=1,segment.limit do
                local _,_,allowed=endpoints(segment.data,index,segment.filter)
                if allowed then count=count+1 end
                if pulse then pulse() end
            end
        end
    end
    return count
end

function Catalog.sourceRelations(partition,pulse)
    local data=partition.relationData
    local read=data and Data.reader(data,256,pulse)
    local packed,plain=0,0
    return function()
        while data and packed<data.count do
            packed=packed+1
            local relation=read(packed)
            if relationAllowed(relation,partition.relationFilter) then return relation end
            if pulse then pulse() end
        end
        plain=plain+1
        return (partition.relations or {})[plain]
    end
end

function Catalog.relations(catalog,id,pulse)
    local sourceIndex,chunk,at=0,1,1
    local source,list,read
    return function()
        while true do
            if list and list[chunk] then
                if at<=#list[chunk] then
                    local index=Data.number(list[chunk],at)
                    at=at+4
                    if index<=(source.limit or source.data.count) then
                        local relation=read(index)
                        if relationAllowed(relation,source.filter) then return relation end
                    end
                else chunk,at=chunk+1,1 end
            else
                sourceIndex=sourceIndex+1
                source=(catalog.relationSources or {})[sourceIndex]
                if not source then return nil end
                list=source.data.byFrom[id]
                chunk,at=1,1
                read=Data.reader(source.data,256,pulse)
            end
            if pulse then pulse() end
        end
    end
end


function Catalog.relationCoverage(catalog,pulse)
    local count,unresolved,missing=0,0,{}
    for _,segment in ipairs(catalog.relationSources or {}) do
        for index=1,segment.limit do
            local from,to,allowed=endpoints(segment.data,index,segment.filter)
            if allowed then
                count=count+1
                if not catalog.entitiesById[from] or not catalog.entitiesById[to] then
                    unresolved=unresolved+1
                    if not catalog.entitiesById[from] then missing[from]=true end
                    if not catalog.entitiesById[to] then missing[to]=true end
                end
            end
            if pulse then pulse() end
        end
    end
    return count,unresolved,missing
end

local function sortedKeys(value, work)
    local keys = {}
    for key in pairs(value) do keys[#keys + 1] = key; work() end
    local width, scratch = 1, {}
    while width < #keys do
        for first = 1, #keys, width * 2 do
            local a, b = first, first + width
            local aEnd, bEnd = math.min(first + width - 1, #keys), math.min(first + width * 2 - 1, #keys)
            for target = first, bEnd do
                if a <= aEnd and (b > bEnd or keys[a] < keys[b]) then scratch[target] = keys[a]; a = a + 1
                else scratch[target] = keys[b]; b = b + 1 end
                work()
            end
        end
        keys, scratch, width = scratch, keys, width * 2
    end
    return keys
end

function Catalog.textFits(value, maxBytes, work)
    if #value > maxBytes then return false end
    if not Text.nativeUtf16 or #value * 3 <= maxBytes then return true end
    return Text.toBytes(value, maxBytes, work) ~= nil
end

function Catalog.textValues(entity, maxValues, work, includeAliases)
    local values = {}
    maxValues = maxValues or 256
    local function append(value)
        if #values >= 256 then values.truncated, values.unknown = true, true; return end
        local kind = type(value)
        if kind == "string" or kind == "number" or kind == "boolean" then
            values[#values + 1] = {value = value}
        elseif kind == "table" and value.known ~= false then
            if value.value ~= nil then append(value.value)
            else
                for i = 1, math.min(#value, 256) do append(value[i]) end
                if #value > 256 then values.truncated, values.unknown = true, true end
            end
        end
    end
    append(entity.id); append(entity.name)
    if includeAliases ~= false then append(entity.aliases) end
    local properties = entity.properties or {}
    append(properties.canonicalId); append(properties.itemId)
    if type(properties.displayNames) == "table" then
        for _, value in pairs(properties.displayNames) do
            if work then work() end
            if #values >= maxValues then values.truncated, values.unknown = true, true; break end
            append(value)
        end
    end
    for _, key in ipairs({"contents", "counts", "rememberedContents"}) do
        if type(properties[key]) == "table" then
            for id, value in pairs(properties[key]) do
                if work then work() end
                if #values >= maxValues then
                    values.truncated, values.unknown, values.rememberedTruncated = true, true, true; break
                end
                if type(id) == "string" then append(id) end
                if type(value) == "table" then append(value.name); append(value.id)
                elseif type(value) == "string" then append(value) end
            end
        end
    end
    while #values > maxValues do
        if work then work() end
        table.remove(values); values.truncated, values.unknown = true, true
    end
    return values
end

function Catalog.postingCount(bucket) return bucket.count or #bucket end

function Catalog.postingId(catalog, bucket, position)
    if bucket.count == nil then return bucket[position] end
    if position > bucket.count then return nil end
    local size = catalog.postings.text.chunkSize
    local chunk = bucket[math.floor((position - 1) / size) + 1]
    local offset = (position - 1) % size * 3 + 1
    local a, b, c = chunk:byte(offset, offset + 2)
    return catalog.ids[a * 65536 + b * 256 + c + 1]
end

function Catalog.newEntity(record)
    return {id = record.id, kind = record.kind, name = record.name, aliases = {}, properties = {},
        claims = {}, relationIds = {}, sourceIds = {}, lineageIds = {},
        _aliasSet = {}, _claimSet = {}, _relationSet = {}, _ranks = {}, _sourceSet = {}, _lineageSet = {}}
end

function Catalog.mergeRecord(entity, record, source, limits, coverage, gap, work)
    local sourceId=source.id
    local ranks=source.ranks
    if entity.kind ~= record.kind then gap("strong ID has conflicting entity kinds", sourceId); return end
    if not entity._sourceSet[sourceId] then
        entity.sourceIds[#entity.sourceIds + 1], entity._sourceSet[sourceId] = sourceId, true
    end
    if not entity._lineageSet[source.lineageId] then
        entity.lineageIds[#entity.lineageIds + 1], entity._lineageSet[source.lineageId] = source.lineageId, true
    end
    if not entity._ranks.name or ranks.labels > entity._ranks.name then
        entity.name, entity._ranks.name = record.name, ranks.labels
    end
    if not entity._ranks.definition or ranks.definition > entity._ranks.definition then
        entity.definitionSignature, entity._ranks.definition = record.definitionSignature, ranks.definition
    end
    for key, value in pairs(record.properties) do
        local rankKey = "property:" .. tostring(key)
        if not entity._ranks[rankKey] or ranks.definition > entity._ranks[rankKey] then
            entity.properties[key], entity._ranks[rankKey] = value, ranks.definition
        end
        work()
    end
    if record.point and (not entity._ranks.point or ranks.placement > entity._ranks.point) then
        entity.point, entity.approach, entity._ranks.point = record.point, record.approach, ranks.placement
    end
    for _, alias in ipairs(record.aliases) do
        if not entity._aliasSet[alias] and #entity.aliases < limits.aliases then
            entity.aliases[#entity.aliases + 1], entity._aliasSet[alias] = alias, true
        elseif not entity._aliasSet[alias] then
            coverage.truncatedAliases = coverage.truncatedAliases + 1
        end
        work()
    end
    for _, claim in ipairs(record.claims) do
        local claimKey = claim.sourceId .. "\0" .. claim.id
        if not entity._claimSet[claimKey] and #entity.claims < limits.claims then
            entity.claims[#entity.claims + 1], entity._claimSet[claimKey] = claim, true
        elseif not entity._claimSet[claimKey] then gap("entity claim limit exceeded", sourceId) end
        work()
    end
    for _, id in ipairs(record.relationIds) do
        if not entity._relationSet[id] then entity.relationIds[#entity.relationIds + 1], entity._relationSet[id] = id, true end
        work()
    end
end

function Catalog.finishEntity(entity)
    entity.independentLineageCount = #entity.lineageIds
    entity._aliasSet, entity._claimSet, entity._relationSet, entity._ranks = nil, nil, nil, nil
    entity._sourceSet, entity._lineageSet = nil, nil
end

function Catalog.buildJob(partitions, previous, options)
    local metadataMiB = 96
    if type(options) == "table" and options.metadataMiB ~= nil then metadataMiB = options.metadataMiB end
    local limits = {}
    local scaled = {entities=true, records=true, relations=true, postings=true, points=true, textPostings=true}
    for name, value in pairs(LIMITS) do
        limits[name] = scaled[name] and finite(metadataMiB) and math.max(1, math.floor(value * math.min(1, metadataMiB / 96))) or value
    end
    if type(options) == "table" and options.textBytes ~= nil then limits.textBytes = options.textBytes end
    local cancelled, done, result, failure, progress = false, false, nil, nil, 0
    local frameLimit
    local job = {key = "catalog", priority = 3, signature = "catalog-pending"}
    local thread = JobBoundary.create(function()
        if options ~= nil and type(options) ~= "table" then JobBoundary.fail("catalog options must be a table", 0) end
        if not finite(metadataMiB) or metadataMiB < 32 or metadataMiB > 128 then
            JobBoundary.fail("metadata budget must be between 32 and 128 MiB", 0)
        end
        if not finite(limits.textBytes) or limits.textBytes ~= math.floor(limits.textBytes)
            or limits.textBytes < 128 or limits.textBytes > 16384 then
            JobBoundary.fail("text byte limit must be an integer between 128 and 16384", 0)
        end
        arraySize(partitions, "catalog partitions")
        local ticks = 0
        local function work()
            ticks=ticks+1
            if ticks%32==0 and (ticks>=256 or frameLimit and frameLimit.clock()>=frameLimit.deadline) then
                ticks=0;coroutine.yield()
            end
        end
        local byteAllowance=options and options.byteAllowance or math.floor(metadataMiB*1048576)
        if not finite(byteAllowance) or byteAllowance<4096 or byteAllowance>math.floor(metadataMiB*1048576) then
            JobBoundary.fail("internal catalog byte allowance is outside the metadata budget",0)
        end
        local strings={}
        local resources={model="retained-metadata-v1",representation="immutable-entities-packed-relations-v2",
            accounting="96 per table, 48 per entry or string header, 2 per string unit, 16 per scalar; immutable source records are published directly, packed relation data is retained once, and collisions and indexes are charged separately",
            metadataMiB=metadataMiB,budgetBytes=math.floor(byteAllowance),accountedBytes=4096,
            components={structure=4096,sources=0,records=0,relations=0,indexes=0},exhausted=false,
            excludes="caller-owned input partitions, previous snapshots, transient work, allocator overhead, and JVM heap"}
        resources.indexReserveBytes=math.floor(resources.budgetBytes/6)
        resources.admissionBudgetBytes=resources.budgetBytes-resources.indexReserveBytes
        local seenTables,seenStrings={},{}
        local function cost(value,localTables,localStrings)
            local kind=type(value)
            if kind=="string" then
                if seenStrings[value] or localStrings[value] then return 0 end
                localStrings[value]=true
                return 48+#value*2
            end
            if kind~="table" or value==Json.null then return 16 end
            if seenTables[value] or localTables[value] then return 0 end
            localTables[value]=true
            local bytes=96
            for key,item in pairs(value) do bytes=bytes+48+cost(key,localTables,localStrings)+cost(item,localTables,localStrings);work() end
            return bytes
        end
        local function reserve(component,bytes)
            local capacity=component=="indexes" and resources.budgetBytes or resources.admissionBudgetBytes
            if resources.accountedBytes+bytes>capacity then resources.exhausted=true;return false end
            resources.accountedBytes=resources.accountedBytes+bytes
            resources.components[component]=resources.components[component]+bytes
            return true
        end
        local function retain(component,value,entry)
            local tables,texts={},{}
            local bytes=(entry or 0)+cost(value,tables,texts)
            if not reserve(component,bytes) then return false end
            for key in pairs(tables) do seenTables[key]=true;work() end
            for key in pairs(texts) do seenStrings[key]=true;work() end
            return true
        end
        local configuration=assert(Json.encode({metadataMiB=metadataMiB,limits=limits,byteAllowance=resources.budgetBytes,
            indexReserveBytes=resources.indexReserveBytes,textEncoding="ordinal24-chunks64",representation=resources.representation}))
        resources.configuration=configuration
        local coverage={partial=false,gaps={},rejectedSources={},changedPartitions=0,reusedPartitions=0,
            unresolvedRelations=0,droppedEntities=0,droppedRelations=0,truncatedTokens=0,truncatedAliases=0,
            limits=limits,performance="unmeasured"}
        local function gap(reason,sourceId)
            coverage.partial=true
            if #coverage.gaps<256 then coverage.gaps[#coverage.gaps+1]={reason=intern(reason,strings),sourceId=sourceId} end
        end
        local staged,sourceIds,signatures,stagedRecords,stagedRelations={},{},{},0,0
        local ordered={}
        local function private(partition)
            return type(partition)=="table" and type(partition.manifest)=="table" and partition.manifest.sourceClass=="private"
        end
        for pass=1,2 do
            for _,partition in ipairs(partitions) do
                if private(partition)==(pass==1) then ordered[#ordered+1]=partition end
                work()
            end
        end
        for i,partition in ipairs(ordered) do
            if i>limits.sources then gap("source limit exceeded");break end
            local sourceId=intern(partition.sourceId,strings)
            if not identifier(sourceId) then JobBoundary.fail("invalid partition source ID",0) end
            if staged[sourceId] then JobBoundary.fail("duplicate partition source ID",0) end
            local signature,err=partitionSignature(partition)
            if not signature then JobBoundary.fail(err,0) end
            signature=intern(signature,strings)
            local manifest=copy(partition.manifest or {},work,strings)
            local lineage=intern(manifest.lineageId or sourceId,strings)
            if not identifier(lineage) then JobBoundary.fail("invalid source lineage ID",0) end
            sourceIds[#sourceIds+1]=sourceId;signatures[sourceId]=signature
            local old=previous and previous.resources and previous.resources.representation==resources.representation
                and previous._partitions and previous._partitions[sourceId]
            if old and old.complete and old.signature==signature and stagedRecords+#old.records<=limits.records
                and stagedRelations+old.relationCount<=limits.relations and finite(old.accountedBytes)
                and reserve("records",old.accountedBytes) then
                staged[sourceId]=old
                stagedRecords=stagedRecords+#old.records;stagedRelations=stagedRelations+old.relationCount
                coverage.reusedPartitions=coverage.reusedPartitions+1
            else
                coverage.changedPartitions=coverage.changedPartitions+1
                seenTables,seenStrings={},{}
                local sourceStart=resources.accountedBytes
                local recordSignature=partition.recordSignature and sourceId..":"..lineage..":"..partition.recordSignature
                local dataSignature=partition.relationDataSignature and sourceId..":"..lineage..":"..partition.relationDataSignature
                local source={id=sourceId,lineageId=lineage,manifest=manifest,signature=signature,records={},relationSegments={},
                    coverage=copy(partition.coverage or {},work,strings),complete=true,recordsComplete=true,relationCount=0,
                    recordSignature=recordSignature,dataSignature=dataSignature,recordBytes=0,dataBytes=0,extraRelationBytes=0,
                    accountedBytes=0,ownedRelationData=false,disabled=false,
                    ranks={definition=sourceRank(manifest,"definition"),labels=sourceRank(manifest,"labels"),placement=sourceRank(manifest,"placement")},
                    entitySourceIds={sourceId},entityLineageIds={lineage}}
                if source.coverage.partial==nil then source.coverage.partial=false end
                if not retain("sources",source,64) then gap("metadata accounting budget reached",sourceId);break end
                local sourceHeaderBytes=resources.accountedBytes-sourceStart
                if manifest.enabled==false or manifest.applicability=="incompatible" then
                    source.disabled=true
                    if manifest.applicability=="incompatible" then gap("source is incompatible",sourceId) end
                else
                    arraySize(partition.records or {},"partition records",work)
                    arraySize(partition.relations or {},"partition relations",work)
                    local reusable=old and recordSignature and old.recordSignature==recordSignature and old.recordsComplete
                        and #old.records==#(partition.records or {}) and #old.records<=limits.entities
                        and stagedRecords+#old.records<=limits.records and finite(old.recordBytes)
                    if reusable and reserve("records",old.recordBytes) then
                        source.records=old.records;source.recordBytes=old.recordBytes
                        stagedRecords=stagedRecords+#old.records
                    else
                        seenTables,seenStrings={},{}
                        local recordStart=resources.accountedBytes
                        if not reserve("records",96) then source.complete=false;source.recordsComplete=false end
                        for n,raw in ipairs(partition.records or {}) do
                            if not source.recordsComplete or n>limits.entities or stagedRecords>=limits.records then
                                source.complete=false;source.recordsComplete=false;source.coverage.partial=true
                                gap("source or global contribution limit exceeded",sourceId);break
                            end
                            local record
                            if old and old.lineageId==lineage and old.records[n]==raw then record=raw
                            else record=normalizeRecord(raw,source,n,work,limits,strings) end
                            if not retain("records",record,64) then
                                source.complete=false;source.recordsComplete=false;source.coverage.partial=true
                                gap("metadata accounting budget reached",sourceId);break
                            end
                            source.records[#source.records+1]=record;stagedRecords=stagedRecords+1
                            work()
                        end
                        source.recordBytes=resources.accountedBytes-recordStart
                    end
                    if partition.relationData then
                        local data=partition.relationData
                        if type(data)~="table" or data.version~=1 or not finite(data.count) or data.count<0 or data.count%1~=0
                            or data.count>400000 then JobBoundary.fail("invalid compact source relations",0) end
                        seenTables,seenStrings={},{}
                        local owned
                        if old and dataSignature and old.dataSignature==dataSignature and old.ownedRelationData
                            and finite(old.dataBytes) and reserve("relations",old.dataBytes) then
                            owned=old.ownedRelationData;source.dataBytes=old.dataBytes;seenTables[owned]=true
                        else
                            owned=copyData(data,work,1,{}, {count=0,strings=strings,limit=4000000})
                            local dataStart=resources.accountedBytes
                            if retain("relations",owned) then source.dataBytes=resources.accountedBytes-dataStart
                            else owned=nil end
                        end
                        if owned then
                            source.ownedRelationData=owned
                            local filter=partition.relationFilter and copyData(partition.relationFilter,work,1,{}, {count=0,strings=strings,limit=4000000})
                            local segment={data=owned,filter=filter,limit=math.min(data.count,limits.relations-stagedRelations)}
                            if segment.limit<data.count then source.complete=false;source.coverage.partial=true;gap("global relation contribution limit exceeded",sourceId) end
                            local segmentStart=resources.accountedBytes
                            if retain("relations",segment,64) then
                                source.relationSegments[#source.relationSegments+1]=segment
                                source.relationCount=source.relationCount+segment.limit;stagedRelations=stagedRelations+segment.limit
                            else source.complete=false;source.coverage.partial=true;gap("metadata accounting budget reached",sourceId) end
                            source.extraRelationBytes=source.extraRelationBytes+resources.accountedBytes-segmentStart
                        else source.complete=false;source.coverage.partial=true;gap("metadata accounting budget reached",sourceId) end
                    end
                    local builder
                    for n,raw in ipairs(partition.relations or {}) do
                        if stagedRelations>=limits.relations then
                            source.complete=false;source.coverage.partial=true;gap("global relation contribution limit exceeded",sourceId);break
                        end
                        builder=builder or Data.builder(work)
                        builder.add(normalizeRelation(raw,source,n,work,strings))
                        stagedRelations=stagedRelations+1
                    end
                    if builder then
                        seenTables,seenStrings={},{}
                        local extraStart=resources.accountedBytes
                        local segment={data=builder.store,limit=builder.store.count}
                        if retain("relations",segment,64) then
                            source.relationSegments[#source.relationSegments+1]=segment
                            source.relationCount=source.relationCount+segment.limit
                        else
                            stagedRelations=stagedRelations-segment.limit
                            source.complete=false;source.coverage.partial=true;gap("metadata accounting budget reached",sourceId)
                        end
                        source.extraRelationBytes=source.extraRelationBytes+resources.accountedBytes-extraStart
                    end
                end
                source.accountedBytes=sourceHeaderBytes+source.recordBytes+source.dataBytes+source.extraRelationBytes
                staged[sourceId]=source
            end
            progress=0.3*i/math.max(1,#partitions);work()
        end
        sourceIds=sortedKeys(staged,work);ordered={}
        for pass=1,2 do
            for _,id in ipairs(sourceIds) do if private(staged[id])==(pass==1) then ordered[#ordered+1]=id end;work() end
        end
        sourceIds=ordered
        local sigParts={}
        for _,id in ipairs(sourceIds) do sigParts[#sigParts+1]=id.."="..signatures[id];work() end
        local signatureText=table.concat(sigParts,"\n")
        local signature=intern("catalog:3:"..#signatureText..":"..Json.checksum(signatureText..configuration),strings)
        job.signature=signature
        if previous and previous.signature==signature and not previous.coverage.textIndexing then return previous end
        local out={revision=(previous and previous.revision or 0)+1,signature=signature,indexSignature=signature..":indexed",entitiesById={},ids={},
            postings={tokens={},facets={},text={grams={{},{},{}},fallbackIds={},complete=true,chunkSize=64,maxValues=limits.textValues,maxBytes=limits.textBytes}},
            spatial={cellSize=128,cells={},pointsById={},maps={},floors={}},relationSources={},missingEndpoints={},
            coverage=coverage,resources=resources,sources={},_partitions=staged}
        local entityCount,relationCount,postingCount,pointCount=0,0,0,0
        local merged={}
        for sourceIndex,sourceId in ipairs(sourceIds) do
            local source=staged[sourceId]
            out.sources[sourceId]={id=sourceId,lineageId=source.lineageId,manifest=source.manifest,signature=source.signature,
                disabled=source.disabled,coverage=source.coverage}
            if source.coverage.partial or source.coverage.state=="partial" or source.coverage.state=="unavailable"
                or source.coverage.state=="unsupported" then gap("source reports incomplete coverage",sourceId) end
            for domain,state in pairs(source.coverage) do
                if type(state)=="table" and (state.state=="unavailable" or state.state=="partial" or state.state=="unsupported") then
                    gap(tostring(domain)..": "..tostring(state.reason or state.state),sourceId)
                end
                work()
            end
            for _,record in ipairs(source.records) do
                local entity=out.entitiesById[record.id]
                if not entity and entityCount<limits.entities then
                    out.entitiesById[record.id]=record;entityCount=entityCount+1
                elseif not entity then coverage.droppedEntities=coverage.droppedEntities+1
                else
                    if not merged[record.id] then
                        local owner=staged[entity.sourceIds[1]]
                        local combined=Catalog.newEntity(entity)
                        Catalog.mergeRecord(combined,entity,owner,limits,coverage,gap,work)
                        entity=combined;out.entitiesById[record.id]=entity;merged[record.id]=true
                    end
                    Catalog.mergeRecord(entity,record,source,limits,coverage,gap,work)
                end
                work()
            end
            for _,segment in ipairs(source.relationSegments) do out.relationSources[#out.relationSources+1]=segment;work() end
            progress=0.3+0.3*sourceIndex/math.max(1,#sourceIds)
        end
        for id in pairs(merged) do
            if not retain("records",out.entitiesById[id],80) then JobBoundary.fail("merged catalog exceeds the retained metadata budget",0) end
            work()
        end
        if coverage.droppedEntities>0 then gap("global entity limit exceeded") end
        if coverage.truncatedAliases>0 then gap("merged entity alias limit exceeded") end
        out.ids=sortedKeys(out.entitiesById,work)
        local postingBudgetPartial, pointBudgetPartial = false, false
        local function post(index, value, id)
            if value == nil or value == Json.null then return end
            value = intern(tostring(value):lower(),strings)
            if postingCount >= limits.postings then return end
            local bucket = index[value]
            if bucket and bucket[#bucket] == id then return end
            if not reserve("indexes", 64 + (bucket and 0 or 128 + #value * 2)) then postingBudgetPartial = true; return end
            bucket = bucket or {}; index[value] = bucket
            bucket[#bucket + 1] = id; postingCount = postingCount + 1
        end
        local function facet(name, value, id)
            local index = out.postings.facets[name] or {}
            out.postings.facets[name] = index
            if type(value) == "table" and value ~= Json.null then
                for _, item in ipairs(value) do post(index, item, id); work() end
            else post(index, value, id) end
        end
        local blocks={encoding="blocks-v1",blocks={},fallbackIds={},complete=true,maxValues=limits.textValues,maxBytes=limits.textBytes}
        local blockParts,blockStarts,blockOrdinals,blockBytes={},{},{},0
        local function flushBlock()
            if #blockParts==0 then return end
            local text,starts,ordinals=table.concat(blockParts),table.concat(blockStarts),table.concat(blockOrdinals)
            local bytes=768+2*(#text+#starts+#ordinals)
            if reserve("indexes",bytes) then blocks.blocks[#blocks.blocks+1]={text=text,starts=starts,ordinals=ordinals}
            else blocks.complete=false end
            blockParts,blockStarts,blockOrdinals,blockBytes={},{},{},0
            work()
        end
        local function indexBlock(entity,ordinal)
            if not options or not options.progressive or not blocks.complete then return end
            local values=Catalog.textValues(entity,limits.textValues,work)
            local fallback=values.unknown or false
            for _,entry in ipairs(values) do
                if type(entry.value)=="string" then
                    local value=Text.toBytes(entry.value,limits.textBytes,work)
                    if not value then fallback=true
                    else
                        value=value:gsub("[A-Z]",function(char) return string.char(char:byte()+32) end)
                        if blockBytes+#value+1>16384 then flushBlock() end
                        if blocks.complete then
                            blockStarts[#blockStarts+1]=Data.ordinal(blockBytes+1)
                            blockOrdinals[#blockOrdinals+1]=Data.ordinal(ordinal)
                            blockParts[#blockParts+1]=value;blockParts[#blockParts+1]="\0"
                            blockBytes=blockBytes+#value+1
                        end
                    end
                end
                work()
            end
            if fallback then
                if reserve("indexes",64) then blocks.fallbackIds[#blocks.fallbackIds+1]=entity.id
                else blocks.complete=false end
            end
        end
        local textPostingCount = 0
        local function indexText(entity, ordinal)
            local text = out.postings.text
            local values = Catalog.textValues(entity, limits.textValues, work)
            local fallback, full = values.unknown or false, false
            local seen, count = {{}, {}, {}}, 0
            local encoded = string.char(math.floor(ordinal / 65536), math.floor(ordinal / 256) % 256, ordinal % 256)
            for _, entry in ipairs(values) do
                local value = entry.value
                if type(value) == "string" then
                    if not Catalog.textFits(value, limits.textBytes, work) then fallback = true
                    else
                        value = value:gsub("[A-Z]", function(char) return string.char(char:byte() + 32) end)
                        for at = 1, #value do
                            for width = 1, math.min(3, #value - at + 1) do
                                local gram = intern(value:sub(at, at + width - 1),strings)
                                if not seen[width][gram] then
                                    if count >= limits.textGrams or textPostingCount >= limits.textPostings then
                                        fallback = true; break
                                    end
                                    local bucket = text.grams[width][gram]
                                    local nextCount = bucket and bucket.count or 0
                                    local newChunk = nextCount % text.chunkSize == 0
                                    local bytes = 6 + (newChunk and 128 or 0) + (bucket and 0 or 320 + #gram * 2)
                                    if not reserve("indexes", bytes) then fallback, full = true, true; break end
                                    seen[width][gram], count = true, count + 1
                                    bucket = bucket or {count = 0}; text.grams[width][gram] = bucket
                                    local chunk = math.floor(nextCount / text.chunkSize) + 1
                                    bucket[chunk] = (bucket[chunk] or "") .. encoded
                                    bucket.count, textPostingCount = nextCount + 1, textPostingCount + 1
                                end
                            end
                            work()
                            if full or count >= limits.textGrams or textPostingCount >= limits.textPostings then break end
                        end
                    end
                end
                if full or count >= limits.textGrams or textPostingCount >= limits.textPostings then fallback = true; break end
            end
            if fallback then text.fallbackIds[#text.fallbackIds + 1] = entity.id end
        end
        for index, id in ipairs(out.ids) do
            local entity = out.entitiesById[id]
            if entity.kind == "remembered_item" and type(entity.properties.itemId) == "string" then
                local definition = out.entitiesById["item:" .. entity.properties.itemId]
                if definition then
                    if not merged[id] then
                        local owner=staged[entity.sourceIds[1]]
                        local combined=Catalog.newEntity(entity)
                        Catalog.mergeRecord(combined,entity,owner,limits,coverage,gap,work)
                        entity=combined;out.entitiesById[id]=entity;merged[id]=true
                    end
                    entity.name = definition.name
                    for _, alias in ipairs(definition.aliases) do
                        if not entity._aliasSet[alias] and #entity.aliases < limits.aliases then
                            entity.aliases[#entity.aliases + 1], entity._aliasSet[alias] = alias, true
                        end
                        work()
                    end
                end
            end
            local tokenSet, tokenCount = {}, 0
            local function tokens(text)
                for token in text:lower():gmatch("[%w_\128-\255]+") do
                    if not tokenSet[token] and #token <= 128 and tokenCount < limits.tokens then
                        tokenSet[token], tokenCount = true, tokenCount + 1
                        post(out.postings.tokens, token, id)
                    elseif not tokenSet[token] then
                        coverage.truncatedTokens = coverage.truncatedTokens + 1
                    end
                    work()
                end
            end
            tokens(id); tokens(entity.name)
            for _, alias in ipairs(entity.aliases) do tokens(alias) end
            indexBlock(entity,index-1)
            facet("kind", entity.kind, id)
            facet("category", entity.properties.category, id)
            facet("tags", entity.properties.tags, id)
            facet("mod", entity.properties.mod, id)
            facet("region", entity.properties.region, id)
            if type(entity.properties.memory) == "table" then facet("memory.state", entity.properties.memory.state, id) end
            facet("floor", entity.properties.floor, id)
            facet("map", entity.properties.map, id)
            for _, sourceId in ipairs(entity.sourceIds) do facet("source", sourceId, id); work() end
            local pointSeen, points = {}, {}
            local function addPoint(p)
                if not p or pointCount >= limits.points then return end
                local pkey = p.mapId .. "|" .. p.z .. "|" .. p.x .. "|" .. p.y
                if pointSeen[pkey] then return end
                if not reserve("indexes", 384 + #p.mapId * 4 + #pkey * 2) then pointBudgetPartial = true; return end
                pointSeen[pkey] = true; points[#points + 1] = p; pointCount = pointCount + 1
                local key = p.mapId .. "|" .. p.z .. "|" .. math.floor(p.x / 128) .. "|" .. math.floor(p.y / 128)
                local bucket = out.spatial.cells[key] or {}
                out.spatial.cells[key] = bucket
                if bucket[#bucket] ~= id then bucket[#bucket + 1] = id end
                out.spatial.maps[p.mapId], out.spatial.floors[p.z] = true, true
                facet("floor", p.z, id); facet("map", p.mapId, id)
            end
            addPoint(entity.point)
            for _, claim in ipairs(entity.claims) do
                facet("evidence", claim.evidence, id)
                facet("applicability", claim.applicability, id)
                if claim.applicability ~= "incompatible" then addPoint(claim.point) end
                work()
            end
            if #points > 0 then out.spatial.pointsById[id] = points end
            Catalog.finishEntity(entity)
            if merged[id] and not retain("indexes",entity) then JobBoundary.fail("materialized entity exceeds the retained metadata budget",0) end
            progress = 0.6 + 0.15 * index / math.max(1, #out.ids)
            work()
        end
        relationCount,coverage.unresolvedRelations,out.missingEndpoints=Catalog.relationCoverage(out,work)
        if coverage.unresolvedRelations > 0 then gap("unresolved relation endpoints") end
        if postingCount >= limits.postings then gap("posting limit reached") end
        if pointCount >= limits.points then gap("spatial point limit reached") end
        if coverage.truncatedTokens > 0 then gap("entity token limit exceeded") end
        coverage.entityCount, coverage.relationCount, coverage.postingCount, coverage.pointCount = entityCount, relationCount, postingCount, pointCount
        coverage.textPostingCount, coverage.textFallbackCount = textPostingCount, #out.postings.text.fallbackIds
        if resources.exhausted then gap("metadata accounting budget reached") end
        out.postings.partial = postingBudgetPartial or postingCount >= limits.postings
        out.spatial.partial = pointBudgetPartial or pointCount >= limits.points
        flushBlock()
        if options and options.progressive then
            if not reserve("indexes",112*#out.ids+1024*#sourceIds+8192) then
                JobBoundary.fail("readable catalog structure exceeds the retained metadata budget",0)
            end
            local readable={}
            for key,value in pairs(out) do readable[key]=value;work() end
            readable.indexSignature=out.signature..":readable"
            readable.postings={tokens=out.postings.tokens,facets=out.postings.facets,partial=out.postings.partial,text=blocks}
            readable.coverage=copy(out.coverage,work)
            readable.coverage.textIndexing=true
            readable.coverage.textFallbackCount=#blocks.fallbackIds
            readable.resources=copy(resources,work)
            coroutine.yield({catalog=readable})
        end
        for index,id in ipairs(out.ids) do
            indexText(out.entitiesById[id],index-1)
            progress=0.75+0.2*index/math.max(1,#out.ids)
            work()
        end
        coverage.textPostingCount,coverage.textFallbackCount=textPostingCount,#out.postings.text.fallbackIds
        if resources.exhausted then gap("metadata accounting budget reached") end
        local savedTables,savedStrings=seenTables,seenStrings
        seenTables,seenStrings={},{}
        local retained=4096+cost(out,{}, {})
        seenTables,seenStrings=savedTables,savedStrings
        if retained>resources.budgetBytes then JobBoundary.fail("catalog retained graph exceeds the metadata budget",0) end
        if retained>resources.accountedBytes then
            resources.components.structure=resources.components.structure+retained-resources.accountedBytes
            resources.accountedBytes=retained
        end
        return out
    end)
    job.cancel = function() cancelled = true end
    job.step = function(maxOps, frameBudget)
        frameLimit=frameBudget
        if cancelled then return {done = true, progress = progress, error = "cancelled"} end
        local publication
        if not done then
            local ops = math.max(1, math.min(100000, math.floor(tonumber(maxOps) or 128)))
            for _ = 1, ops do
                local ok, value = JobBoundary.resume(thread)
                if not ok then done, failure = true, tostring(value); break end
                if coroutine.status(thread) == "dead" then done, result, progress = true, value, 1; break end
                if type(value)=="table" and value.catalog then publication=value.catalog;break end
                if frameBudget and frameBudget.clock() >= frameBudget.deadline then break end
            end
        end
        return {done = done, progress = progress, result = publication or result, error = failure}
    end
    return job
end

function Catalog.resolve(catalog, id)
    return catalog and catalog.entitiesById and catalog.entitiesById[id] or nil
end

function Catalog.pointCandidates(catalog, rect, floor, limit)
    if not catalog or not catalog.spatial or type(rect) ~= "table" then return {}, false end
    local minX, minY = rect.minX or rect.x1, rect.minY or rect.y1
    local maxX, maxY = rect.maxX or rect.x2, rect.maxY or rect.y2
    if not finite(minX) or not finite(minY) or not finite(maxX) or not finite(maxY)
        or minX > maxX or minY > maxY then return {}, false end
    limit = math.max(1, math.min(10000, math.floor(tonumber(limit) or 1000)))
    local spatial, seen, ids, partial, visits = catalog.spatial, {}, {}, false, 0
    local x1, y1, x2, y2 = math.floor(minX / spatial.cellSize), math.floor(minY / spatial.cellSize), math.floor(maxX / spatial.cellSize), math.floor(maxY / spatial.cellSize)
    local function candidate(id)
        if seen[id] then return false end
        seen[id] = true
        for _, p in ipairs(spatial.pointsById[id] or {}) do
            if (floor == nil or p.z == floor) and (rect.mapId == nil or p.mapId == rect.mapId)
                and p.x >= minX and p.x <= maxX and p.y >= minY and p.y <= maxY then
                if #ids >= limit then partial = true; return true end
                ids[#ids + 1] = id; return false
            end
        end
        return false
    end
    local maps = rect.mapId and {[rect.mapId] = true} or spatial.maps
    local floors = floor ~= nil and {[floor] = true} or spatial.floors
    local cellCount = (x2 - x1 + 1) * (y2 - y1 + 1)
    local stop = false
    if cellCount <= 4096 then
        for mapId in pairs(maps) do
            if stop then break end
            for z in pairs(floors) do
                if stop then break end
                for x = x1, x2 do
                    if stop then break end
                    for y = y1, y2 do
                        for _, id in ipairs(spatial.cells[mapId .. "|" .. z .. "|" .. x .. "|" .. y] or {}) do
                            visits = visits + 1
                            if visits > 50000 or candidate(id) then stop, partial = true, true; break end
                        end
                        if stop then break end
                    end
                end
            end
        end
    else
        for _, id in ipairs(catalog.ids) do
            visits = visits + 1
            if visits > 50000 or candidate(id) then partial = true; break end
        end
    end
    table.sort(ids)
    return ids, partial or spatial.partial
end

Catalog.limits = LIMITS
return Catalog
