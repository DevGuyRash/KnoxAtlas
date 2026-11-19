if package and debug then
    local source=debug.getinfo(1,"S").source:sub(2)
    local root=source:match("^(.*)/tests/domain/query_posting_cursor%.lua$") or "."
    package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path
end
local Catalog=require "KnoxAtlas/Catalog"
local Data=require "KnoxAtlas/CatalogData"
local Ids=require "KnoxAtlas/RecordIds"
local Query=require "KnoxAtlas/Query"

local function finish(job)
    for _=1,100000 do
        local step=job.step(37)
        assert(not step.error,step.error)
        if step.done then return step.result end
    end
    error("query failed to settle")
end
local records,expected={},{}
for i=1,128 do
    local hit=i<=96 or i==128
    local id=string.format("item:%03d",i)
    records[i]={id=id,kind="item",name=hit and "needle needle needle" or "other"}
    if hit then expected[#expected+1]=id end
end
local cat=finish(Catalog.buildJob({{sourceId="example",signature="example",records=records,relations={}}}))
local index=cat.postings.text
-- A supported unaccelerated blocks-v1 directory. Byte offsets are sorted; the
-- record ordinals need not be. Reverse them, then visit the same records again.
local parts,starts,ordinals={}, {}, {}
local bytes=0
for pass=1,2 do
    for j=1,#records do
        local row=records[pass==1 and #records-j+1 or j]
        local field=row.name.."\0"
        starts[#starts+1]=Data.ordinal(bytes+1)
        ordinals[#ordinals+1]=Data.ordinal(assert(Catalog.indexOf(cat,row.id))-1)
        parts[#parts+1]=field;bytes=bytes+#field
    end
end
local block={text=table.concat(parts),starts=table.concat(starts),ordinals=table.concat(ordinals)}
index.blocks={block};index.gramBlocks=nil;index.fallbackBlocks={}
index.fallbackLayers={{expected[#expected],expected[1],expected[1]}}
local hits=6*#expected
local lookups,number=0,Data.number
Data.number=function(data,at)
    if data==block.starts then lookups=lookups+1 end
    return number(data,at)
end
local function run(extra)
    return finish(Query.searchJob(cat,assert(Query.parse('"needle"')),{},extra))
end
local result=run({basicRows=true,deferDetails=true,maxResults=1})
Data.number=number
local selected=Query.ids(result)
assert(result.prefilter.index=="text" and result.prefilter.candidates==#expected)
assert(result.countExact and result.selectionComplete and not result.partial and result.unknown==0)
assert(result.total==#expected and selected.count==#expected and result.rows[1].id==expected[1])
for i,id in ipairs(expected) do assert(Ids.at(selected,i)==id) end
assert(lookups>0 and lookups<hits*4,"dense text occurrences repeated too many slot lookups: "..lookups)

local cut=run({basicRows=true,deferDetails=true,maxCandidates=2})
assert(not cut.countExact and not cut.selectionComplete and cut.resume)
local tail=run({basicRows=true,deferDetails=true,startIndex=cut.resume.startIndex})
local first,rest=Query.ids(cut),Query.ids(tail)
assert(first.count==2 and first.count+rest.count==#expected and tail.countExact)
for i=1,first.count do assert(Ids.at(first,i)==expected[i]) end
for i=1,rest.count do assert(Ids.at(rest,i)==expected[i+first.count]) end
local job=Query.searchJob(cat,assert(Query.parse('"needle"')),{}, {deferDetails=true})
assert(not job.step(2).done);job.cancel()
local cancel=finish(job)
assert(cancel.canceled and cancel.partial and not cancel.selectionComplete and not cancel.countExact)
print("PASS ordered and bounded dense posting cursor: "..lookups.." byte-offset lookups for "..hits.." occurrences")
return "PASS ordered and bounded dense posting cursor"
