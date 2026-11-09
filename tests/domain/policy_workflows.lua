local root=(arg and arg[0] and arg[0]:match("^(.*)/tests/domain/[^/]+$")) or "."
if package and package.path then package.path=root.."/Contents/mods/KnoxAtlas/42/media/lua/client/?.lua;"..package.path end
local App=require "KnoxAtlas/App"
local Json=require "KnoxAtlas/Json"
local Storage=require "KnoxAtlas/Storage"
local Routing=require "KnoxAtlas/Routing"
local function equal(actual,expected,message)
    assert(actual==expected,(message or "value").." expected "..tostring(expected)..", got "..tostring(actual))
end
local function point(x,z) return {x=x,y=0,z=z or 0,mapId="fixture-map"} end
local function done(key,result)
    return {key=key,priority=3,step=function() return {done=true,result=result} end,cancel=function() end}
end
local function fixture()
    local files={}
    local storage=assert(Storage.new({read=function(path) return files[path],files[path] and nil or "not_found" end,
        write=function(path,text) files[path]=text;return true end,remove=function(path) files[path]=nil;return true end},{id="fixture-profile"}))
    local bridge={mods={},build="fixture-build",maps={"fixture-map"},mapRevision=0,sessionMs=0,
        identity={id="fixture-profile",world="fixture-world",generation="fixture-generation",maps="fixture-map",mods="fixture-mods",rules="fixture-rules"},
        records={{id="place:near",kind="place",name="Near",point=point(10),claims={{evidence="placement",applicability="matched",point=point(10)}}},
            {id="place:far",kind="place",name="Far",point=point(80),claims={{evidence="placement",applicability="matched",point=point(80)}}}}}
    function bridge:scope() return self.identity end
    function bridge:clock() return {sessionMs=self.sessionMs,wallMs=100000+self.sessionMs,gameHours=10} end
    function bridge:wallNow() return 100000+self.sessionMs end
    function bridge:advance() self.sessionMs=self.sessionMs+50 end
    function bridge:capabilities() return {registry=true,streets=true} end
    function bridge:telemetry() return {position=point(0),sessionMs=self.sessionMs} end
    function bridge:visibleInventorySample() end
    function bridge:rules() return {} end
    function bridge:isExplored() return true end
    function bridge:catalogJob() return done("local-catalog",{sourceId="local_game",signature="native-fixture",
        manifest={sourceClass="local",lineageId="game"},records=self.records,relations={}}) end
    function bridge:readModFile() return nil,"not_found" end
    local app=App.new(bridge,storage,{})
    return app,bridge
end
local function settle(app)
    for _=1,5000 do app:tick();if #app:view().diagnostics.jobs.queued==0 then return app:view() end end
    error("Fixture did not settle")
end
local function action(app,value)
    local ok,error=app:dispatch(value);assert(ok,error);return app:view()
end
local function finish(job)
    for _=1,10000 do local value=job.step(64);assert(not value.error,value.error);if value.done then return value.result end end
    error("Routing fixture did not finish")
end

local app=fixture();settle(app)
local sourceRoad={id="road:source",points={point(0),point(100)},width=5,properties={direction="both"}}
app.sources={{id="fixture_source",accessStatus="approved",enabled=true}}
app.packPartitions.fixture_source={sourceId="fixture_source",signature="source-v1",manifest={},roads={sourceRoad},records={}}
app.packRoads={sourceRoad};app.roads={sourceRoad};app.roadsById={[sourceRoad.id]=sourceRoad}
app.graph=finish(Routing.graphJob({sourceRoad},{}))
app.calculation={feasible=true};app.preview={status="ready"};app.execution={status="active"}
action(app,{type="setSource",sourceId="fixture_source",enabled=false})
equal(app.graph,nil,"A disabled source cannot remain routable before refresh publishes")
equal(#app.roads,0);equal(app.roadsById[sourceRoad.id],nil);equal(app.calculation,nil);equal(app.preview,nil)
equal(app.execution.status,"paused");equal(app.packPartitions.fixture_source,nil)
print("PASS public source disable immediately revokes a road graph and pauses execution without deleting source cache")
return "PASS policy workflows"
