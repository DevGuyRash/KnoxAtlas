local Scheduler=require "KnoxAtlas/Scheduler"
local Rules=require "KnoxAtlas/Rules"
local Text=require "KnoxAtlas/Text"
local CatalogRelations=require "KnoxAtlas/CatalogRelations"
local RoadZones=require "KnoxAtlas/RoadZones"
local FuelObserver=require "KnoxAtlas/FuelObserver"
local Bridge={}
Bridge.__index=Bridge

local function call(object,method,...)
    if not object then return nil end
    if type(object)=="userdata" and getmetatable(object)==nil then return nil end
    local member=object[method]
    if type(member)~="function" then return nil end
    local ok,value=pcall(member,object,...)
    if ok then return value end
    return nil
end

local function global(name,...)
    if type(_G[name])~="function" then return nil end
    local ok,value=pcall(_G[name],...)
    if ok then return value end
end

local function size(list)
    if not list then return 0 end
    if type(list)=="table" and not list.size then return #list end
    return call(list,"size") or 0
end

local function at(list,index)
    if type(list)=="table" and not list.get then return list[index+1] end
    return call(list,"get",index)
end

local function hash(text)
    local h=5381
    for i=1,#text do h=(h*33+text:byte(i))%4294967296 end
    return string.format("%08x",h)
end

local function fingerprint(value,pulse)
    local h,work=5381,0
    local function feed(text)
        for i=1,#text do
            h=(h*33+text:byte(i))%4294967296
            work=work+1
            if work>=512 then work=0; pulse() end
        end
    end
    local function less(a,b)
        if type(a)==type(b) then return a<b end
        return type(a)<type(b)
    end
    local visit
    visit=function(item)
        local kind=type(item)
        feed(kind)
        if kind~="table" then
            local text=tostring(item)
            feed(tostring(#text)..":"..text)
            return
        end
        local keys={}
        for key in pairs(item) do
            keys[#keys+1]=key; work=work+1
            if work>=512 then work=0; pulse() end
        end
        local width,scratch=1,{}
        while width<#keys do
            for first=1,#keys,width*2 do
                local a,b=first,first+width
                local aEnd,bEnd=math.min(first+width-1,#keys),math.min(first+width*2-1,#keys)
                for target=first,bEnd do
                    if a<=aEnd and (b>bEnd or less(keys[a],keys[b])) then scratch[target]=keys[a]; a=a+1
                    else scratch[target]=keys[b]; b=b+1 end
                    work=work+1
                    if work>=512 then work=0; pulse() end
                end
            end
            keys,scratch,width=scratch,keys,width*2
        end
        feed(tostring(#keys).."{")
        for _,key in ipairs(keys) do visit(key); visit(item[key]) end
        feed("}")
    end
    visit(value)
    return string.format("%08x",h)
end

local function strings(list)
    local result={}
    for i=0,size(list)-1 do result[#result+1]=tostring(at(list,i)) end
    return result
end

local function point(object)
    local x,y,z=call(object,"getX"),call(object,"getY"),call(object,"getZ")
    if x and y then return {x=x,y=y,z=z} end
end

local function read(reader,maxBytes)
    if not reader then return nil,"not_found" end
    local parts,n={},0
    local ok,failure=pcall(function()
        while true do
            local line=reader:readLine()
            if line==nil then break end
            line=tostring(line); n=n+#line+(#parts>0 and 1 or 0)
            if n>(maxBytes or 2097152) then error("File exceeds size limit") end
            parts[#parts+1]=line
        end
    end)
    local closed,closeFailure=pcall(function() reader:close() end)
    if not ok then return nil,tostring(failure) end
    if not closed then return nil,tostring(closeFailure) end
    return table.concat(parts,"\n")
end

local function openReader(name,...)
    if type(_G[name])~="function" then return nil,"Native file reader unavailable" end
    local ok,reader=pcall(_G[name],...)
    if not ok then return nil,tostring(reader) end
    if not reader then return nil,"not_found" end
    return reader
end

function Bridge.new(playerNum)
    local self=setmetatable({playerNum=playerNum or 0,sessionMs=0,activeSeconds=0,
        lastWall=global("getTimestampMs") or 0,inspectionCounter=0,samples={},diagnostics={},
        sessionId=tostring(global("getTimestampMs") or 0),mapRevision=0},Bridge)
    self.mods=strings(global("getActivatedMods"))
    self.maps=strings(global("getLotDirectories"))
    self.modSignature=hash(table.concat(self.mods,"|"))
    self.mapSignature=hash(table.concat(self.maps,"|"))
    self.nativeBuild=tostring(global("getGameVersion") or "unknown")
    self.build=tostring(call(global("getCore"),"getGameAndBuildVersion") or self.nativeBuild)
    self.fuelObserver=FuelObserver.new({nativeBuild=self.build,mods=self.mods,client=global("isClient")})
    return self
end

function Bridge:player()
    return global("getSpecificPlayer",self.playerNum) or (self.playerNum==0 and global("getPlayer"))
end

function Bridge:scope(profile)
    local world=global("getWorld")
    local save=tostring(call(world,"getWorld") or "unknown-world")
    local username=tostring(call(self:player(),"getUsername") or global("getCurrentUserProfileName") or "local")
    local multiplayer=global("isClient")==true
    local identity=save.."|"..username.."|"..tostring(profile or "default")
    local rules=self:rules()
    return {id=hash(identity),world=save,generation="native-save-identity",mods=self.modSignature,
        maps=self.mapSignature,rules=rules.signature or "unknown",character=hash(username),
        profile=profile or "default",identityQuality=multiplayer and "ambiguous" or "native_save",
        warning=multiplayer and "Server generations may reuse this client save identity. Use a separate Atlas profile after a server reset." or nil}
end

function Bridge:advance()
    local now=global("getTimestampMs") or self.lastWall
    local elapsed=math.max(0,math.min(1,(now-self.lastWall)/1000))
    self.clockDiscontinuity=false
    if now<self.lastWall or now-self.lastWall>1000 then self.clockDiscontinuity=true end
    self.lastWall=now
    local gameTime=global("getGameTime")
    local dt=call(gameTime,"getRealworldSecondsSinceLastUpdate")
    if type(dt)=="number" and dt>=0 and dt<=1 then
        self.clockQuality="native_frame_delta"; elapsed=dt
    else self.clockQuality="clamped_wall_delta" end
    self.sessionMs=self.sessionMs+elapsed*1000
    local paused=global("isGamePaused")==true
    if not paused and self:player() then self.activeSeconds=self.activeSeconds+elapsed end
    self.gameHours=call(gameTime,"getWorldAgeHours")
    self.multiplier=call(gameTime,"getTrueMultiplier")
    self.paused=paused
end

function Bridge:clock()
    return {wallMs=self.lastWall,sessionMs=self.sessionMs,gameHours=self.gameHours,
        activeSeconds=self.activeSeconds,paused=self.paused,multiplier=self.multiplier,timeMultiplier=self.multiplier,
        quality=self.clockQuality,discontinuity=self.clockDiscontinuity,sessionId=self.sessionId}
end

function Bridge:wallNow() return global("getTimestampMs") or self.lastWall end

function Bridge:capabilities()
    local allowed=not (ISWorldMap and ISWorldMap.IsAllowed) or ISWorldMap.IsAllowed()
    return {clientLua=true,build=self.build,multiplayer=global("isClient")==true,
        nativeMap=allowed,fullAtlas=allowed,privateFiles=type(getFileReader)=="function" and type(getFileWriter)=="function",
        snapshotPacks=type(getModFileReader)=="function",https=false,guidanceSound=type(getSoundManager)=="function",
        observationSynchronization=global("isClient")==true and "stabilization_heuristic" or "local",
        clock=self.clockQuality or "unprobed",coverage=self.coverage or {},diagnostics=self.diagnostics,
        vehicleFuel=self.fuelObserver and {definitionVerified=self.fuelObserver.definitionKnown,
            qualification=self.fuelObserver.reason or "native_sp_controlled_intervals"}}
end

function Bridge:storageIO()
    return {read=function(path,limit)
        if path:find("..",1,true) or path:sub(1,1)=="/" then return nil,"Unsafe storage path" end
        local reader,error=openReader("getFileReader",path,false)
        if not reader then return nil,error end
        return read(reader,limit)
    end,write=function(path,text)
        if path:find("..",1,true) or path:sub(1,1)=="/" then return nil,"Unsafe storage path" end
        local writer=global("getFileWriter",path,true,false)
        if not writer then return nil,"Native file writer unavailable" end
        local ok,failure=pcall(function() writer:write(text) end)
        local closed,closeFailure=pcall(function() writer:close() end)
        if not ok then return nil,tostring(failure) end
        if not closed then return nil,tostring(closeFailure) end
        return true
    end}
end

function Bridge:readModFile(modId,path,limit)
    if type(path)~="string" or path:find("..",1,true) or path:sub(1,1)=="/" or path:find("\\",1,true) then
        return nil,"Unsafe snapshot path"
    end
    local reader,error=openReader("getModFileReader",modId,path,false)
    if not reader then return nil,error end
    return read(reader,limit)
end

function Bridge:readModFileJob(modId,path,limit)
    local reader
    local function close()
        if reader then pcall(reader.close,reader); reader=nil end
    end
    local job=Scheduler.job("read-snapshot:"..tostring(modId)..":"..tostring(path),6,tostring(path),function(pulse)
        if type(path)~="string" or path:find("..",1,true) or path:sub(1,1)=="/" or path:find("\\",1,true) then
            return {error="Unsafe snapshot path"}
        end
        local error
        reader,error=openReader("getModFileReader",modId,path,false)
        if not reader then return {error=error} end
        local parts,bytes={},0
        while true do
            local ok,line=pcall(reader.readLine,reader)
            if not ok then close(); return {error=tostring(line)} end
            if line==nil then break end
            line=tostring(line)
            local separator=#parts>0 and 1 or 0
            local encoded,failure=Text.toBytes(line,(limit or 8388608)-bytes-separator,pulse)
            if not encoded then close(); return {error=failure} end
            bytes=bytes+#encoded+separator
            if bytes>(limit or 8388608) then close(); return {error="Snapshot byte limit exceeded"} end
            parts[#parts+1]=line
            pulse(bytes/math.max(1,limit or 8388608))
        end
        close()
        return {text=table.concat(parts,"\n"),bytes=bytes}
    end)
    local step,cancel=job.step,job.cancel
    job.step=function(maxOps,budget) local result=step(maxOps,budget); if result.done then close() end; return result end
    job.cancel=function() close(); cancel() end
    return job
end

function Bridge:catalogJob(onDefinitions)
    local bridge=self
    return Scheduler.job("native-definitions",5,self.modSignature..self.mapSignature,function(pulse)
        local records,relations,coverage={},{},{}
        local report={phase="definitions",progress=0,processed=0,records=0,relations=0}
        local function checkpoint()
            if report.phase=="linking" then report.processed=report.processed+1 end
            report.records,report.relations=#records,#relations
            pulse(report)
        end
        local function phase(name,domain,total)
            report.phase,report.domain,report.total=name,domain,total
            report.processed,report.progress=0,0
            checkpoint()
        end
        local resolvedMods={}
        for _,id in ipairs(strings(global("getActivatedMods"))) do
            local info=global("getModInfoByID",id)
            resolvedMods[#resolvedMods+1]={id=id,version=call(info,"getModVersion"),versionDir=call(info,"getVersionDir")}
            checkpoint()
        end
        local environment=fingerprint({build=bridge.build,mods=resolvedMods,maps=strings(global("getLotDirectories")),
            rules=bridge:rules().signature},checkpoint)
        local manager=global("getScriptManager")
        local domains={{kind="item",method="getAllItems"},{kind="vehicle",method="getAllVehicleScripts"},
            {kind="recipe",method="getAllRecipes"},{kind="recipe",method="getAllCraftRecipes"}}
        local seen,itemDefinitions={},{}
        local joins=CatalogRelations.new({call=call,size=size,at=at,hash=hash,pulse=checkpoint,
            items=itemDefinitions,resolveItem=function(value) return call(manager,"FindItem",value) end,
            build=bridge.build,modSignature=bridge.modSignature,mapSignature=bridge.mapSignature},records,relations,coverage,seen)
        local function publishDefinitions(stage)
            if not onDefinitions then return end
            local definitions,definitionRelations,contents={},{},{environment}
            phase("definitions_publication",stage,#records+#relations)
            for _,record in ipairs(records) do
                definitions[#definitions+1]=record
                contents[#contents+1]=record.definitionSignature or fingerprint(record,checkpoint)
                report.processed=report.processed+1; report.progress=report.processed/math.max(1,report.total); checkpoint()
            end
            for _,relation in ipairs(relations) do
                definitionRelations[#definitionRelations+1]=relation
                contents[#contents+1]=fingerprint(relation,checkpoint)
                report.processed=report.processed+1; report.progress=report.processed/math.max(1,report.total); checkpoint()
            end
            local ready=onDefinitions({sourceId="local_game",signature=bridge.build..":"..environment..":definitions:"..stage..":"..fingerprint(contents,checkpoint),
                manifest={providerId="local_game",lineageId=bridge.build..":"..bridge.modSignature,sourceClass="local",enabled=true},
                records=definitions,relations=definitionRelations,coverage={state="partial",partial=true,definitions=stage,
                    recipes=stage=="complete" and "indexed" or "indexing",locations="indexing"}})
            if type(ready)=="function" then
                phase("definitions_publication",stage,#definitions)
                local accepted=ready()
                while not accepted do checkpoint();accepted=ready() end
                if type(accepted)=="table" and type(accepted.records)=="table" and #accepted.records==#definitions then
                    phase("definitions_adoption",stage,#definitions)
                    for index,record in ipairs(accepted.records) do
                        local acquired=records[index]
                        if record.id==acquired.id and type(record.definitionSignature)=="string"
                            and record.definitionSignature==acquired.definitionSignature then records[index]=record end
                        if index%32==0 then report.processed=index;checkpoint() end
                    end
                end
            end
        end
        for _,domain in ipairs(domains) do
            local list=call(manager,domain.method)
            coverage[domain.method]={state=list and "available" or "unavailable",count=size(list)}
            phase("definitions",domain.method,math.min(size(list),50000))
            for i=0,math.min(size(list),50000)-1 do
                local value=at(list,i)
                local canonical=domain.kind=="recipe" and (domain.method=="getAllRecipes" and call(value,"getFullType")
                    or call(value,"getScriptObjectFullType")) or call(value,"getFullName")
                if canonical then
                    canonical=tostring(canonical)
                    local id=domain.kind..":"..(domain.kind=="recipe" and (domain.method=="getAllRecipes" and "legacy:" or "craft:") or "")..canonical
                    if not seen[id] then
                        seen[id]=true
                        local properties={canonicalId=canonical,category=domain.kind}
                        if domain.kind=="item" then
                            itemDefinitions[canonical]=value
                            properties.category=tostring(call(value,"getDisplayCategory") or "item")
                            properties.weight=call(value,"getActualWeight")
                        elseif domain.kind=="vehicle" then
                            properties.mass=call(value,"getMass")
                            properties.engineForce=call(value,"getEngineForce")
                        end
                        local record={id=id,kind=domain.kind,
                            name=tostring(domain.kind=="item" and call(value,"getDisplayName") or call(value,"getName") or canonical),
                            aliases={canonical},properties=properties,claims={{id="definition:"..id,
                                sourceId="local_game",lineageId=bridge.build..":"..bridge.modSignature,
                                evidence="definition",applicability="matched",certainty="active_definition"}}}
                        records[#records+1]=record
                        if domain.kind=="recipe" then joins:recipe(value,record,domain.method=="getAllRecipes") end
                        record.definitionSignature=environment..":"..fingerprint({id=id,name=record.name,properties=properties},checkpoint)
                    end
                end
                report.processed=i+1; report.progress=report.processed/math.max(1,report.total)
                checkpoint()
            end
            if domain.method=="getAllVehicleScripts" then publishDefinitions("items_and_vehicles") end
        end
        publishDefinitions("complete")
        local world=global("getWorld")
        local grid=call(world,"getMetaGrid")
        local buildings=call(grid,"getBuildings")
        coverage.buildings={state=buildings and "static_metadata" or "unavailable",count=size(buildings)}
        report.buildings=math.min(size(buildings),60000)
        phase("buildings",nil,report.buildings)
        for i=0,math.min(size(buildings),60000)-1 do
            if #records>=60000 then coverage.recordLimit={state="partial",limit=60000,reason="Native extraction cap reached"}; break end
            local building=at(buildings,i)
            report.building=i+1
            local x,y=call(building,"getX"),call(building,"getY")
            if x and y then
                local w,h=call(building,"getW") or 1,call(building,"getH") or 1
                local id="building:"..bridge.mapSignature..":"..tostring(call(building,"getIDString") or (x..","..y))
                local p={x=x+w/2,y=y+h/2,z=0,mapId=bridge.mapSignature}
                local rooms=call(building,"getRooms")
                local categories={}
                phase("rooms",nil,math.min(size(rooms),256))
                for j=0,math.min(size(rooms),256)-1 do
                    if #records>=60000 then break end
                    local room=at(rooms,j)
                    local label=tostring(call(room,"getName") or "room")
                    categories[label]=true
                    local rx,ry=call(room,"getX") or x,call(room,"getY") or y
                    local rp={x=rx+(call(room,"getW") or 1)/2,y=ry+(call(room,"getH") or 1)/2,z=call(room,"getZ") or 0,mapId=bridge.mapSignature}
                    local rid="room:"..bridge.mapSignature..":"..tostring(call(room,"getIDString") or (id..":"..j))
                    records[#records+1]={id=rid,kind="room",name=label,point=rp,
                        properties={category=label,buildingId=id,floor=rp.z,approachRequired=true,
                            approachStatus="requires_review",requiresReview=true,
                            approachReason="Static building metadata does not establish a reachable ground approach."},claims={{id="placement:"..rid,
                            sourceId="local_game",lineageId=bridge.mapSignature,evidence="placement",point=rp,
                            applicability="matched",certainty="static_metadata"}}}
                    relations[#relations+1]={id=rid..":building",from=rid,to=id,kind="within"}
                    joins:room(label,rid)
                    report.processed=j+1; report.progress=report.processed/math.max(1,report.total)
                    checkpoint()
                end
                local labels={}; for label in pairs(categories) do labels[#labels+1]=label end; table.sort(labels)
                records[#records+1]={id=id,kind="building",name=#labels>0 and table.concat(labels,", ") or "Mapped building",
                    point=p,properties={category="building",roomCategories=labels,width=w,height=h,approachRequired=true,
                        approachStatus="requires_review",requiresReview=true,
                        approachReason="Static building metadata does not establish a reachable ground approach."},claims={{id="placement:"..id,
                        sourceId="local_game",lineageId=bridge.mapSignature,evidence="placement",point=p,
                        applicability="matched",certainty="static_metadata"}}}
            end
            report.phase,report.domain,report.total="buildings",nil,report.buildings
            report.processed=i+1; report.progress=report.processed/math.max(1,report.total)
            checkpoint()
        end
        phase("linking",nil,nil)
        joins:finish(_G.SuburbsDistributions,_G.ProceduralDistributions)
        coverage.fixtures={state="partial",reason="Only static mapped rooms and legitimately inspected containers are indexed."}
        bridge.coverage=coverage
        phase("fingerprinting",nil,#records+#relations)
        local contents={environment}
        for _,list in ipairs({records,relations}) do
            for _,value in ipairs(list) do
                contents[#contents+1]=value.definitionSignature or fingerprint(value,checkpoint)
                report.processed=report.processed+1; report.progress=report.processed/math.max(1,report.total); checkpoint()
            end
        end
        return {sourceId="local_game",signature=bridge.build..":"..environment..":"..fingerprint(contents,checkpoint),
            manifest={providerId="local_game",lineageId=bridge.build..":"..bridge.modSignature,sourceClass="local",localGame=true,enabled=true,license="local game access",domains={"definitions","recipes","distributions","buildings","rooms"}},
            records=records,relations=relations,coverage=coverage}
    end)
end

function Bridge:mapSourceIdentity()
    local grid=call(global("getWorld"),"getMetaGrid")
    local zones=call(grid,"getZones")
    return table.concat({hash(table.concat(strings(global("getLotDirectories")),"|")),
        hash(table.concat(strings(global("getActivatedMods")),"|")),tostring(grid),tostring(size(zones))},"|")
end

function Bridge:mapJob(mapUI)
    local bridge=self
    return Scheduler.job("native-roads",4,self.mapSignature,function(pulse)
        local sourceIdentity=bridge:mapSourceIdentity()
        local grid=call(global("getWorld"),"getMetaGrid")
        local nativeZones=call(grid,"getZones")
        local maps=strings(global("getLotDirectories"))
        local mapSignature=#maps>0 and hash(table.concat(maps,"|")) or bridge.mapSignature
        local function capture(phase)
            local records,identity={},{}
            local count=size(nativeZones)
            pulse({phase=phase,processed=0,total=count,progress=0})
            for i=0,count-1 do
                local zone=at(nativeZones,i)
                if call(zone,"getType")=="Nav" then
                    local kind=call(zone,"isRectangle") and "rectangle" or call(zone,"isPolygon") and "polygon" or call(zone,"isPolyline") and "polyline" or "unsupported"
                    local record={kind=kind,z=call(zone,"getZ"),x=call(zone,"getX"),y=call(zone,"getY"),
                        width=call(zone,"getWidth"),height=call(zone,"getHeight"),name=call(zone,"getName"),originalName=call(zone,"getOriginalName")}
                    local parts={tostring(zone),kind,tostring(record.z),tostring(record.x),tostring(record.y),tostring(record.width),tostring(record.height),tostring(record.name),tostring(record.originalName)}
                    if kind=="polygon" or kind=="polyline" then
                        record.points={}
                        local points=call(zone,"getPointsToLua")
                        local n=size(points)
                        for j=0,n-1,2 do
                            local x,y=at(points,j),at(points,j+1)
                            record.points[#record.points+1]={x=x,y=y}
                            parts[#parts+1]=tostring(x)..","..tostring(y); pulse()
                        end
                        if kind=="polyline" then record.hasFootprint=call(zone,"getPolylineOutlineTriangles")~=nil; parts[#parts+1]=tostring(record.hasFootprint) end
                    end
                    records[#records+1]=record; identity[#identity+1]=table.concat(parts,"|")
                end
                if (i+1)%32==0 or i==count-1 then pulse({phase=phase,processed=i+1,total=count,progress=(i+1)/count}) else pulse() end
            end
            if size(nativeZones)~=count then error("Native zone registry changed during extraction. Refresh road metadata.") end
            return records,identity
        end
        local zones,zoneIdentity=capture("native_zone_capture")
        local canvas=mapUI and (mapUI.mapUI or mapUI)
        local object=canvas and canvas.javaObject
        local api=mapUI and mapUI.mapAPI or call(object,"getAPIv3")
        local nativeStreets=call(api,"getStreetsAPI")
        local streets,seen={},{}
        local count=call(nativeStreets,"getStreetDataCount") or 0
        for d=0,count-1 do
            local data=call(nativeStreets,"getStreetDataByIndex",d)
            local entries=global("getStreets",data)
            local entryCount=size(entries)
            pulse({phase="native_street_capture",domain=d+1,processed=0,total=entryCount,progress=0})
            for i=0,entryCount-1 do
                local street=at(entries,i); local points={}
                for j=0,(call(street,"getNumPoints") or 0)-1 do
                    local x,y=call(street,"getPointX",j),call(street,"getPointY",j)
                    if type(x)=="number" and type(y)=="number" then points[#points+1]={x=x,y=y} end
                    pulse()
                end
                if #points>1 then
                    local name=tostring(call(street,"getTranslatedText") or call(street,"getUntranslatedText") or "Mapped street")
                    local parts={name}
                    for _,p in ipairs(points) do parts[#parts+1]=tostring(p.x)..","..tostring(p.y); pulse() end
                    local identity=table.concat(parts,"|")
                    if not seen[identity] then seen[identity]=true; streets[#streets+1]={id="street:"..hash(identity),points=points,name=name,nativeNavWidth=call(street,"getWidth")} end
                end
                if (i+1)%16==0 or i==entryCount-1 then pulse({phase="native_street_capture",domain=d+1,processed=i+1,total=entryCount,progress=(i+1)/entryCount}) else pulse() end
            end
        end
        local result=RoadZones.build(zones,streets,mapSignature,pulse)
        local _,verifiedIdentity=capture("native_zone_verify")
        local unchanged=#zoneIdentity==#verifiedIdentity
        for i,identity in ipairs(zoneIdentity) do
            if identity~=verifiedIdentity[i] then unchanged=false; break end
            pulse({phase="native_zone_compare",processed=i,total=#zoneIdentity,progress=i/#zoneIdentity})
        end
        if not unchanged or sourceIdentity~=bridge:mapSourceIdentity() then error("Native map metadata changed during extraction. Refresh road metadata.") end
        result.coverage.registryAvailable=nativeZones~=nil
        result.coverage.registeredZones=size(nativeZones)
        result.coverage.namedStreets=#streets
        result.coverage.lineage="Registered Nav zones from the active native metagrid. In 42.22.2 native street registration creates floor-zero Nav footprints; physical crossing grade remains unverified."
        result.nativeIdentity=sourceIdentity
        result.mapSignature=mapSignature
        if result.signature~=bridge.nativeRoadSignature then bridge.mapRevision=bridge.mapRevision+1; bridge.nativeRoadSignature=result.signature end
        result.revision=bridge.mapRevision
        return result
    end)
end

function Bridge:isExplored(p)
    if not p or not WorldMapVisited then return false end
    local ok,value=pcall(function() return WorldMapVisited.getInstance():isKnown(math.floor(p.x),math.floor(p.y)) end)
    return ok and value==true
end

local function vehicleDefinition(bridge, name, script)
    local generation=bridge.build.."|"..bridge.modSignature.."|"..name.."|"..tostring(call(script,"getScriptVersion") or "unknown")
    bridge.vehicleDefinitions=bridge.vehicleDefinitions or {}
    local cached=bridge.vehicleDefinitions[generation]
    if cached and cached.script==script then return cached.value end
    local extents=call(script,"getExtents")
    local value={definition=name,definitionGeneration=generation,scriptMass=call(script,"getMass"),
        engineForce=call(script,"getEngineForce"),engineIdleSpeed=call(script,"getEngineIdleSpeed"),
        dimensions={width=call(extents,"x"),height=call(extents,"y"),length=call(extents,"z"),units="native_script_extents"}}
    bridge.vehicleDefinitionOrder=bridge.vehicleDefinitionOrder or {}
    if not cached then
        if #bridge.vehicleDefinitionOrder>=64 then bridge.vehicleDefinitions[table.remove(bridge.vehicleDefinitionOrder,1)]=nil end
        bridge.vehicleDefinitionOrder[#bridge.vehicleDefinitionOrder+1]=generation
    end
    bridge.vehicleDefinitions[generation]={script=script,value=value}
    return value
end

function Bridge:roadAssociation(p)
    if not p or type(p.z)~="number" or p.z~=math.floor(p.z) then return nil end
    local x,y=math.floor(p.x),math.floor(p.y)
    local zones=call(call(global("getWorld"),"getMetaGrid"),"getZonesAt",x,y,p.z)
    if not zones or size(zones)>16 then return nil end
    local ids,seen={},{}
    for i=0,size(zones)-1 do
        local zone=at(zones,i)
        if call(zone,"getType")=="Nav" then
            if call(zone,"contains",x,y,p.z)~=true then return nil end
            local kind=call(zone,"isRectangle") and "rectangle" or call(zone,"isPolygon") and "polygon"
            if not kind then return nil end
            local value={kind=kind,z=call(zone,"getZ"),x=call(zone,"getX"),y=call(zone,"getY"),
                width=call(zone,"getWidth"),height=call(zone,"getHeight")}
            if kind=="polygon" then
                local points=call(zone,"getPointsToLua")
                local count=size(points)
                if count<6 or count>256 or count%2~=0 then return nil end
                value.points={}
                for j=0,count-1,2 do value.points[#value.points+1]={x=at(points,j),y=at(points,j+1)} end
            end
            local id=RoadZones.zoneId(value)
            if not id then return nil end
            if not seen[id] then seen[id]=true; ids[#ids+1]=id end
        end
    end
    return {source="native_nav_contains",position={x=p.x,y=p.y,z=p.z},mapSignature=self.mapSignature,zoneIds=ids}
end

function Bridge:telemetry()
    local player=self:player()
    if not player then
        if self.fuelObserver then self.fuelObserver:clear() end
        return nil
    end
    local p=point(player)
    local vehicle=call(player,"getVehicle")
    if not vehicle and self.fuelObserver then self.fuelObserver:clear() end
    local record={position=p,heading=call(player,"getDirectionAngle"),walking=vehicle==nil,
        sessionMs=self.sessionMs,activeSeconds=self.activeSeconds,gameHours=self.gameHours,
        sessionId=self.sessionId,paused=self.paused,clockQuality=self.clockQuality,discontinuity=self.clockDiscontinuity}
    record.roadAssociation=self:roadAssociation(p)
    if vehicle then
        local script=call(vehicle,"getScript")
        local definition=vehicleDefinition(self,tostring(call(vehicle,"getScriptName") or "unknown"),script)
        local parts=call(vehicle,"getPartCount") or 0
        local fuel,capacity,tankId,tank
        local conditions={}
        for i=0,math.min(parts,128)-1 do
            local part=call(vehicle,"getPartByIndex",i)
            local id=tostring(call(part,"getId") or i)
            conditions[id]=call(part,"getCondition")
            if id=="GasTank" then
                fuel=call(part,"getContainerContentAmount"); capacity=call(part,"getContainerCapacity"); tankId=id; tank=part
            end
        end
        record.vehicle={id=tostring(call(vehicle,"getId") or "unknown"),definition=definition.definition,
            definitionGeneration=definition.definitionGeneration,scriptMass=definition.scriptMass,dimensions=definition.dimensions,
            engineForce=definition.engineForce,engineIdleSpeed=definition.engineIdleSpeed,
            mass=call(vehicle,"getMass"),speedKmHour=call(vehicle,"getCurrentSpeedKmHour"),
            engineRunning=call(vehicle,"isEngineRunning"),engineCondition=call(vehicle,"getEngineCondition"),
            fuel=fuel,fuelCapacity=capacity,tankId=tankId,parts=conditions,
            towing=call(vehicle,"getVehicleTowing")~=nil,towed=call(vehicle,"getVehicleTowedBy")~=nil,
            maxSpeed=call(vehicle,"getMaxSpeed"),enginePower=call(vehicle,"getEnginePower")}
        if self.fuelObserver then
            record.fuelObservation=self.fuelObserver:read(vehicle,tank)
            for _,name in ipairs({"fuelUnits","fuelUnitsVerified","fuelSynchronization","tankId","leaking"}) do
                record.vehicle[name]=record.fuelObservation[name]
            end
        end
        record.speedKmHour=record.vehicle.speedKmHour
    end
    return record
end

function Bridge:vehicleProfile(id)
    if type(id)~="string" or #id>256 then return nil end
    id=id:gsub("^vehicle:","")
    local script=call(global("getScriptManager"),"getVehicle",id)
    if not script then return nil end
    local definition=vehicleDefinition(self,tostring(call(script,"getFullName") or id),script)
    return {id="manual:"..id,definition=definition.definition,definitionGeneration=definition.definitionGeneration,
        mass=definition.scriptMass,dimensions=definition.dimensions,engineForce=definition.engineForce,
        engineIdleSpeed=definition.engineIdleSpeed,
        provenance="manually_selected_script_definition",fuelSynchronization="unavailable"}
end

function Bridge:riskCellTiles()
    local value=global("getChunkSizeInSquares")
    if type(value)=="number" and value>0 and value<=64 and value%1==0 then return value end
end

function Bridge:visibleRiskSample()
    local player=self:player()
    local actors=call(player,"getSpottedList")
    if not actors then return nil,"Native spotted-actor list is unavailable" end
    local sightings={}
    for i=0,math.min(size(actors),256)-1 do
        local actor=at(actors,i)
        local square=call(actor,"getCurrentSquare")
        if global("instanceof",actor,"IsoZombie")==true and call(actor,"isDead")==false and call(square,"isCanSee",player)==true then
            local p=point(actor)
            if p then sightings[#sightings+1]=p end
        end
    end
    return {scopeId=self.scopeId,mapSignature=self.mapSignature,rulesSignature=self:rules().signature,
        gameHours=self.gameHours,cellTiles=self:riskCellTiles(),source="native_player_spotted_list",sightings=sightings}
end

function Bridge:staticPopulationAt(x,y,z)
    if z~=0 or type(x)~="number" or type(y)~="number" then return nil end
    local grid=call(global("getWorld"),"getMetaGrid")
    local chunk=call(grid,"getChunkDataFromTile",math.floor(x),math.floor(y))
    local value=call(chunk,"getUnadjustedZombieIntensity")
    if type(value)=="number" and value>=0 and value<=255 then return value end
end

function Bridge:containerLocator(container)
    local square=call(container,"getSourceGrid")
    local parent=call(container,"getParent")
    if not square then square=call(parent,"getSquare") end
    local p=point(square)
    if not p or p.z==nil then return nil end
    local sprite=call(call(parent,"getSprite"),"getName")
    local index=call(parent,"getContainerIndex",container) or 0
    local objectIndex=call(parent,"getObjectIndex")
    local kind=tostring(call(container,"getType") or "unknown")
    return {id=table.concat({self.mapSignature,p.x,p.y,p.z,kind,index,objectIndex or "?"},":"),
        mapId=self.mapSignature,x=p.x,y=p.y,z=p.z,objectType=kind,sprite=tostring(sprite or "unknown"),
        containerIndex=index,objectIndex=objectIndex,replacementToken=tostring(sprite or "unknown")..":"..tostring(objectIndex or "?")}
end

function Bridge:beginInspection(container)
    local locator=self:containerLocator(container)
    if locator then self.inspectionIntent={id=locator.id,sessionMs=self.sessionMs}; self.inspection=nil end
end

function Bridge:containerCounts(container,limit)
    local list=call(container,"getItems")
    if not list or size(list)>(limit or 512) then return nil end
    local counts={}
    for i=0,size(list)-1 do
        local id=call(at(list,i),"getFullType")
        if id then counts[tostring(id)]=(counts[tostring(id)] or 0)+1 end
    end
    return counts
end

function Bridge:visibleInventorySample(settings)
    local loot=global("getPlayerLoot",self.playerNum)
    if not loot or not loot.inventoryPane or loot.collapsed or call(loot,"isVisible")==false then
        self.inspection=nil; return nil
    end
    local container=loot.inventoryPane.inventory
    if not container or call(container,"isInCharacterInventory",self:player()) then self.inspection=nil; return nil end
    local locator=self:containerLocator(container)
    if not locator then return nil end
    if not self.inspectionIntent or self.inspectionIntent.id~=locator.id then return nil end
    local items=call(container,"getItems")
    if size(items)>4096 then return nil,"Container exceeds inspection item limit" end
    local counts={}
    for i=0,size(items)-1 do
        local item=at(items,i)
        local id=call(item,"getFullType")
        if id then counts[tostring(id)]=(counts[tostring(id)] or 0)+1 end
    end
    local tokens={}; for id,n in pairs(counts) do tokens[#tokens+1]=id.."="..n end; table.sort(tokens)
    local signature=hash(table.concat(tokens,"|"))
    local current=self.inspection
    if not current or current.id~=locator.id then
        self.inspectionCounter=self.inspectionCounter+1
        current={id=locator.id,signature=signature,startMs=self.sessionMs,changedMs=self.sessionMs,
            visitId=self.sessionId..":"..self.inspectionCounter}; self.inspection=current
    elseif current.signature~=signature then current.signature=signature; current.changedMs=self.sessionMs end
    local dwell=(settings["memory.dwellSeconds"] or 1)*1000
    local settle=settings["memory.settleMs"] or 750
    if self.sessionMs-current.startMs<dwell or self.sessionMs-current.changedMs<settle then return nil end
    local pending=0
    if ISTimedActionQueue then
        local queue=ISTimedActionQueue.getTimedActionQueue(self:player())
        for _,action in ipairs(queue and queue.queue or {}) do
            if action.srcContainer==container or action.destContainer==container then pending=pending+1 end
        end
    end
    local building=call(call(container,"getSourceGrid"),"getBuilding")
    local buildingDef=call(building,"getDef")
    local kind="fixture"
    local parent=call(container,"getParent")
    if call(container,"isVehiclePart") or call(container,"isVehicleSeat") then kind="vehicle"
    elseif type(instanceof)=="function" and parent and instanceof(parent,"IsoDeadBody") then kind="corpse"
    elseif call(container,"getContainingItem") then kind="bag"
    elseif locator.objectType=="floor" then kind="floor" end
    return {scopeId=self.scopeId,locator=locator,identityQuality="composed",origin=(kind=="vehicle" or kind=="corpse" or kind=="bag") and "mobile" or "unknown",containerKind=kind,
        containerClass=locator.objectType,counts=counts,gameHours=self.gameHours,sessionMs=self.sessionMs,
        sessionId=self.sessionId,sync=global("isClient")==true and "stabilized" or "verified",
        visible=true,inspectionId=current.visitId,visitId=current.visitId,inspectionStartedSessionMs=current.startMs,settled=pending==0,
        pendingTransfers=pending,countSemantics="direct_item_entries",contamination={},
        buildingId=buildingDef and tostring(call(buildingDef,"getIDString")) or nil}
end

function Bridge:rules()
    local client=global("isClient")
    local mode
    if type(client)=="boolean" then mode=client end
    local synchronized=KnoxAtlas and KnoxAtlas.sessionSynchronized==true
    return Rules.snapshot({build=self.build,multiplayer=mode,sessionReady=self:player()~=nil,
        sandboxSynchronized=synchronized,publicOptionsSynchronized=synchronized,definitionSignature=self.modSignature,
        readSandbox=function(name) return call(call(global("getSandboxOptions"),"getOptionByName",name),"getValue") end,
        readPublicOption=function(name)
            if name~="SafehousePreventsLootRespawn" then return nil end
            return call(global("getServerOptions"),"getOption",name)
        end})
end

function Bridge:shutdown()
    if self.fuelObserver then self.fuelObserver:shutdown() end
    self.inspection=nil
end

Bridge.hash=hash
Bridge.call=call
Bridge.listSize=size
Bridge.listAt=at
return Bridge
