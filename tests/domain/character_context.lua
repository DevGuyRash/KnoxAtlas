local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local App=require "KnoxAtlas/App"
local Memory=require "KnoxAtlas/Memory"
local Storage=require "KnoxAtlas/Storage"
local Settings=require "KnoxAtlas/Settings"
local Json=require "KnoxAtlas/Json"
local preferences={["respawn.contamination"]="balanced",["memory.dwellSeconds"]=0}
local rules={signature="character-rules",inspectionPolicy="ordinary_gameplay"}
local options=App._memoryOptions({settings=Settings.resolve(preferences)})
local memory=Memory.new(nil,options)
local id
for visit=0,5 do
    local result=memory:accept({visible=true,scopeId="character-world",identityQuality="composed",origin="unknown",containerKind="fixture",
        containerClass="crate",buildingId="B",ownStorage=false,gameHours=1+24*visit,sessionMs=(visit+1)*3600000,
        sessionId="old-native-session",inspectionId="visit-"..visit,sync="verified",runtimeMode="singleplayer",settled=true,
        pendingTransfers=0,countsComplete=true,counts={["Base.Hammer"]=1,["Base.Nails"]=visit},
        countSemantics="direct_item_entries",countSource="native_direct_entries",contamination={},
        locator={x=100,y=200,z=0,mapId="character-map",objectIndex=0,containerIndex=0,
            objectType="crate",sprite="crate-sprite",continuitySession="old-native-session",replacementToken="fixture-one"}},rules)
    id=result.containerId
end
local saved=assert(Json.decode(Json.encode(memory:serialize())))
local function finish(job)
    for _=1,10000 do local result=job.step(1024);if result.done then assert(not result.error,result.error);return result.result end end
    error("character context fixture work budget exceeded")
end
local function scope(character,quality)
    return {id="character-world",world="one-world",maps="character-map",rules="character-rules",mods="none",profile="default",
        character=character,characterIdentityQuality=quality,actorSession="current-native-session",identityQuality="ambiguous"}
end
local function start(current,previous)
    local files={}
    local io={read=function(path) return files[path],files[path] and nil or "not_found" end,
        write=function(path,text) files[path]=text;return true end,remove=function(path) files[path]=nil;return true end}
    local store=assert(Storage.new(io,{id="legacy-character-private-store"}))
    finish(store:saveJob("memory",{schema=1,state=saved}))
    if previous then finish(store:saveJob("profile",{schema=1,lastGameHours=121,scope=previous})) end
    finish(store:saveJob("waypoints",{schema=1,records={{id="authored",name="My place",x=100,y=200,z=0}}}))
    local bridge={mods={},build="fixture-build",mapRevision=0}
    function bridge:scope() return current end
    function bridge:clock() return {wallMs=1000,sessionMs=0,gameHours=121} end
    function bridge:wallNow() return 1000 end
    function bridge:rules() return rules end
    function bridge:capabilities() return {} end
    function bridge:explorationGrid() return 1,"fixture-unit-grid" end
    function bridge:catalogJob() return {key="local",signature="empty",step=function() return {done=true,result={sourceId="local_game",signature="empty",records={},relations={}}} end} end
    function bridge:readModFile() return nil,"not_found" end
    function bridge:shutdown() end
    return App.new(bridge,store,{global=preferences})
end
local function estimate(app)
    for _,record in ipairs(app.memory:records()) do
        if record.id=="memory:"..id then return record.properties.forecasts["24_72h"] end
    end
end
local original=scope("36","native_saved_descriptor")
local same=start(scope("36","native_saved_descriptor"),original)
assert(estimate(same) and estimate(same).status=="estimated","same proven native character keeps compatible world estimates after reconnect")
same:shutdown()
for _,case in ipairs({{scope("37","native_saved_descriptor"),original},
    {scope(nil,"unknown"),original},{scope(nil,"unknown")},{scope("36","native_saved_descriptor")},
    {scope("36","native_saved_descriptor"),scope("legacy-account-hash",nil)}}) do
    local app=start(case[1],case[2])
    assert(not estimate(app),"changed or unverified character context withdraws retained current predictions")
    local historical=app.memory:serialize().containers[id]
    assert(historical.baseline.counts["Base.Nails"]==5 and historical.forecasts["24_72h"].applicability=="historical")
    assert(historical.forecasts["24_72h"].inactiveReason=="character_context_changed_or_unverified")
    assert(app.waypoints[1].id=="authored" and not app.profileNeedsReview,"character qualification preserves authored data and permits new observations")
    app:shutdown()
end
print("PASS App character-context qualification with durable memory, exact identity continuity, absent profile metadata, unknown identity, legacy account metadata and preserved authored waypoints")
return "PASS character context"
