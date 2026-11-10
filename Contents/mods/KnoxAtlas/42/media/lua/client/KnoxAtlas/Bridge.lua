local JobBoundary=require "KnoxAtlas/JobBoundary"
local Scheduler=require "KnoxAtlas/Scheduler"
local Rules=require "KnoxAtlas/Rules"
local Text=require "KnoxAtlas/Text"
local CatalogRelations=require "KnoxAtlas/CatalogRelations"
local Catalog=require "KnoxAtlas/Catalog"
local NativeLocations=require "KnoxAtlas/NativeLocations"
local RoadZones=require "KnoxAtlas/RoadZones"
local FuelObserver=require "KnoxAtlas/FuelObserver"
local ContainerContinuity=require "KnoxAtlas/ContainerContinuity"
local NativeRoadCache=require "KnoxAtlas/NativeRoadCache"
local NativeRoadSource=require "KnoxAtlas/NativeRoadSource"
local Bridge={}
Bridge.__index=Bridge
local sessionSequence=0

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

local function clearInspection(self)
    self.inspectionIntent=nil;self.inspection=nil;self.mobileInspection=nil
end

local function visibleLootContainer(playerNum)
    local loot=global("getPlayerLoot",playerNum)
    if loot and loot.inventoryPane and not loot.collapsed and call(loot,"isVisible")==true then
        return loot.inventoryPane.inventory
    end
end

local function containerContext(container)
    local parent=call(container,"getParent")
    local kind,collection,objectIndex,index="fixture"
    if call(container,"isVehiclePart") or call(container,"isVehicleSeat") then
        kind,collection="vehicle","getMovingObjects"
        local part=call(container,"getVehiclePart")
        index=call(part,"getIndex")
        if global("instanceof",parent,"BaseVehicle")~=true or call(parent,"isRemovedFromWorld")~=false
            or call(part,"getVehicle")~=parent or call(part,"getItemContainer")~=container
            or type(index)~="number" or index<0 or call(parent,"getPartByIndex",index)~=part then return nil end
        objectIndex=call(parent,"getMovingObjectIndex")
    elseif global("instanceof",parent,"IsoDeadBody")==true then
        kind,collection="corpse","getStaticMovingObjects"
        index=call(parent,"getContainerIndex",container)
        if type(index)~="number" or index<0 or call(parent,"getContainerByIndex",index)~=container then return nil end
        objectIndex=call(parent,"getStaticMovingObjectIndex")
    elseif call(container,"getContainingItem") then
        kind,collection,index="bag","getWorldObjects",0
        local item=call(container,"getContainingItem")
        parent=call(item,"getWorldItem")
        if global("instanceof",parent,"IsoWorldInventoryObject")~=true or call(parent,"getItem")~=item
            or call(item,"getInventory")~=container then return nil end
        objectIndex=call(parent,"getWorldObjectIndex")
    elseif call(container,"getType")=="floor" then kind="floor" end
    local square
    if collection then
        square=call(parent,"getCurrentSquare") or call(parent,"getSquare")
        if type(objectIndex)~="number" or objectIndex<0 or at(call(square,collection),objectIndex)~=parent then return nil end
        objectIndex=kind..":"..objectIndex
    else
        square=call(container,"getSourceGrid") or call(parent,"getSquare")
        objectIndex=call(parent,"getObjectIndex")
        if type(objectIndex)=="number" and objectIndex<0 then return nil end
        index=call(parent,"getContainerIndex",container) or 0
    end
    return {parent=parent,square=square,kind=kind,mobile=collection~=nil,objectIndex=objectIndex,containerIndex=index}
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
    sessionSequence=sessionSequence+1
    local self=setmetatable({playerNum=playerNum or 0,sessionMs=0,activeSeconds=0,
        lastWall=global("getTimestampMs") or 0,inspectionCounter=0,samples={},diagnostics={},
        sessionId=tostring(global("getTimestampMs") or 0)..":"..sessionSequence,mapRevision=0,worldClockGeneration=0,nativeRoadCacheOwner={}},Bridge)
    self.containerContinuity=ContainerContinuity.new(self.sessionId)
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

function Bridge:characterIdentity()
    local id=call(call(self:player(),"getDescriptor"),"getID")
    if type(id)=="number" and id>=0 and id<math.huge and id==math.floor(id) then
        return string.format("%.0f",id),"native_saved_descriptor"
    end
    return nil,"unknown"
end

function Bridge:scope(profile)
    local world=global("getWorld")
    local save=tostring(call(world,"getWorld") or "unknown-world")
    local username=tostring(call(self:player(),"getUsername") or global("getCurrentUserProfileName") or "local")
    local multiplayer=global("isClient")==true
    local identity=save.."|"..username.."|"..tostring(profile or "default")
    local rules=self:rules()
    local character,characterQuality=self:characterIdentity()
    local id,account=hash(identity),hash(username)
    return {id=id,world=save,generation="native-save-identity",mods=self.modSignature,
        maps=self.mapSignature,rules=rules.signature or "unknown",character=character,characterIdentityQuality=characterQuality,
        actorSession=self.sessionId,account=account,
        storageIdentity={id=id,world=save,generation="native-save-identity",character=account},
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
    local player=self:player()
    if not player then clearInspection(self)
    elseif self.mobileInspection and (visibleLootContainer(self.playerNum)~=self.mobileInspection.container
        or not self:containerLocator(self.mobileInspection.container)) then clearInspection(self) end
    if not paused and player then self.activeSeconds=self.activeSeconds+elapsed end
    local gameHours=call(gameTime,"getWorldAgeHours")
    self.worldDiscontinuity=type(gameHours)=="number" and gameHours==gameHours and gameHours>-math.huge
        and gameHours<math.huge and type(self.gameHours)=="number" and self.gameHours==self.gameHours
        and self.gameHours>-math.huge and self.gameHours<math.huge and gameHours<self.gameHours
    if self.worldDiscontinuity then self.worldClockGeneration=self.worldClockGeneration+1 end
    self.gameHours=gameHours
    self.multiplier=call(gameTime,"getTrueMultiplier")
    self.paused=paused
end

function Bridge:clock()
    return {wallMs=self.lastWall,sessionMs=self.sessionMs,gameHours=self.gameHours,
        activeSeconds=self.activeSeconds,paused=self.paused,multiplier=self.multiplier,timeMultiplier=self.multiplier,
        quality=self.clockQuality,discontinuity=self.clockDiscontinuity,sessionId=self.sessionId,
        worldDiscontinuity=self.worldDiscontinuity,worldClockGeneration=self.worldClockGeneration}
end

function Bridge:wallNow() return global("getTimestampMs") or self.lastWall end

function Bridge:capabilities()
    local allowed=not (ISWorldMap and ISWorldMap.IsAllowed) or ISWorldMap.IsAllowed()
    return {clientLua=true,build=self.build,multiplayer=global("isClient")==true,
        nativeMap=allowed,fullAtlas=allowed,privateFiles=type(getFileReader)=="function" and type(getFileWriter)=="function",
        snapshotPacks=type(getModFileReader)=="function",https=false,guidanceSound=type(getSoundManager)=="function",
        distanceConversion=self.build=="42.22.2",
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
        local coverage={}
        local report={phase="definitions",progress=0,processed=0,records=0,relations=0}
        local definitionCount,enrichmentCount,withinCount=0,0,0
        local recipeData,enrichmentData,geometry
        local recipeEdges,enrichmentEdges,activeEdges
        local groups={version=1,count=0,groups={},byFrom={},nativeSourceId="local_game"}
        local locationBuilder
        local function relationCount()
            return (recipeData and recipeData.count or recipeEdges and recipeEdges.count() or 0)
                +(enrichmentData and enrichmentData.count or enrichmentEdges and enrichmentEdges.count() or 0)+withinCount+groups.count
        end
        local function checkpoint()
            if report.phase=="linking" then report.processed=report.processed+1 end
            report.records=definitionCount+enrichmentCount+(locationBuilder and locationBuilder.count() or geometry and geometry.count or 0)
            report.relations=relationCount();pulse(report)
        end
        local function phase(name,domain,total)
            report.phase,report.domain,report.total=name,domain,total
            report.processed,report.progress=0,0;checkpoint()
        end
        local resolvedMods={}
        for _,id in ipairs(strings(global("getActivatedMods"))) do
            local info=global("getModInfoByID",id)
            resolvedMods[#resolvedMods+1]={id=id,version=call(info,"getModVersion"),versionDir=call(info,"getVersionDir")};checkpoint()
        end
        local environment=fingerprint({build=bridge.build,mods=resolvedMods,maps=strings(global("getLotDirectories")),rules=bridge:rules().signature},checkpoint)
        local lineage=bridge.build..":"..bridge.modSignature
        local records=Catalog.recordBuilder("local_game",lineage,checkpoint)
        local enrichment=Catalog.recordBuilder("local_game",lineage,checkpoint)
        recipeEdges=Catalog.relationBuilder("local_game",lineage,checkpoint)
        enrichmentEdges=Catalog.relationBuilder("local_game",lineage,checkpoint);activeEdges=recipeEdges
        local definitionParts,definitionHashes={},{}
        local manager=global("getScriptManager")
        local seen,itemDefinitions={},{}
        local joins=CatalogRelations.new({call=call,size=size,at=at,hash=hash,pulse=checkpoint,items=itemDefinitions,
            resolveItem=function(value) return call(manager,"FindItem",value) end,
            build=bridge.build,modSignature=bridge.modSignature,mapSignature=bridge.mapSignature,
            recordCount=function() return definitionCount+enrichmentCount end,relationCount=relationCount,
            recordSink=function(record) enrichment.add(record);enrichmentCount=enrichmentCount+1 end,
            relationSink=function(relation) activeEdges.add(relation) end,
            roomCount=function(label) return geometry and NativeLocations.roomTypeCount(geometry.storage,label) or 0 end,
            bindRoomClass=function(id,label,count)
                local take=math.min(count,350000-relationCount())
                if take>0 then
                    local group={from=id,roomType=label,count=take,prefix="native-room-binding:"..hash(id..":"..geometry.signature)..":",
                        conditions={roomCategory=label,eligibility="unverified"},applicability="unknown",certainty="candidate_requires_conditions"}
                    groups.groups[#groups.groups+1]=group
                    local indices=groups.byFrom[id] or {};groups.byFrom[id]=indices;indices[#indices+1]=#groups.groups
                    groups.count=groups.count+take
                end
                return take
            end}, {},{},coverage,seen)
        local function publishDefinitions(stage)
            local signature=bridge.build..":"..environment..":definitions:"..stage..":"..fingerprint(definitionHashes,checkpoint)
            local source=Catalog.combineRecordSources(definitionParts,signature)
            if not onDefinitions then return end
            phase("definitions_publication",stage,source.count)
            local accepted=onDefinitions({sourceId="local_game",signature=signature,
                manifest={providerId="local_game",lineageId=lineage,sourceClass="local",enabled=true},recordSource=source,
                relationData=recipeData,relationDataSignature=recipeData and fingerprint(recipeData,checkpoint) or nil,
                records={},relations={},coverage={state="partial",partial=true,definitions=stage,
                    recipes=stage=="complete" and "indexed" or "indexing",locations="indexing"}})
            if type(accepted)=="function" then
                while not accepted() do checkpoint() end
            end
        end
        local domains={{kind="item",method="getAllItems"},{kind="vehicle",method="getAllVehicleScripts"},
            {kind="recipe",method="getAllRecipes"},{kind="recipe",method="getAllCraftRecipes"}}
        for _,domain in ipairs(domains) do
            local list=call(manager,domain.method)
            coverage[domain.method]={state=list and "available" or "unavailable",count=size(list)}
            phase("definitions",domain.method,size(list))
            for index=0,size(list)-1 do
                local value=at(list,index)
                local canonical=domain.kind=="recipe" and (domain.method=="getAllRecipes" and call(value,"getFullType")
                    or call(value,"getScriptObjectFullType")) or call(value,"getFullName")
                if canonical then
                    canonical=tostring(canonical)
                    local id=domain.kind..":"..(domain.kind=="recipe" and (domain.method=="getAllRecipes" and "legacy:" or "craft:") or "")..canonical
                    if not seen[id] then
                        seen[id]=true
                        local properties={canonicalId=canonical,category=domain.kind}
                        if domain.kind=="item" then
                            itemDefinitions[canonical]=value;properties.category=tostring(call(value,"getDisplayCategory") or "item");properties.weight=call(value,"getActualWeight")
                        elseif domain.kind=="vehicle" then properties.mass=call(value,"getMass");properties.engineForce=call(value,"getEngineForce") end
                        local record={id=id,kind=domain.kind,name=tostring(domain.kind=="item" and call(value,"getDisplayName") or call(value,"getName") or canonical),
                            aliases={canonical},properties=properties,claims={{id="definition:"..id,sourceId="local_game",lineageId=lineage,
                                evidence="definition",applicability="matched",certainty="active_definition"}}}
                        if domain.kind=="recipe" then joins:recipe(value,record,domain.method=="getAllRecipes") end
                        record.definitionSignature=environment..":"..fingerprint({id=id,name=record.name,properties=properties},checkpoint)
                        definitionHashes[#definitionHashes+1]=record.definitionSignature
                        records.add(record);definitionCount=definitionCount+1
                    end
                end
                report.processed=index+1;report.progress=report.processed/math.max(1,report.total);checkpoint()
            end
            if domain.method=="getAllVehicleScripts" then
                definitionParts[#definitionParts+1]=records.finish(environment..":items-and-vehicles:"..fingerprint(definitionHashes,checkpoint))
                records=Catalog.recordBuilder("local_game",lineage,checkpoint);publishDefinitions("items_and_vehicles")
            end
        end
        definitionParts[#definitionParts+1]=records.finish(environment..":recipes:"..fingerprint(definitionHashes,checkpoint));records=nil
        recipeData=recipeEdges.finish();recipeEdges=nil;activeEdges=enrichmentEdges
        publishDefinitions("complete")
        local buildings=call(call(global("getWorld"),"getMetaGrid"),"getBuildings")
        coverage.buildings={state=buildings and "static_metadata" or "unavailable",count=size(buildings)}
        local expected=size(buildings)
        phase("location_counts",nil,size(buildings))
        for index=0,size(buildings)-1 do expected=expected+size(call(at(buildings,index),"getRooms"));report.processed=index+1;checkpoint() end
        locationBuilder=NativeLocations.builder(bridge.mapSignature,lineage,checkpoint,expected)
        report.buildings=size(buildings);phase("buildings",nil,size(buildings))
        for index=0,size(buildings)-1 do
            local building=at(buildings,index)
            local x,y=call(building,"getX"),call(building,"getY")
            if x and y then
                local width,height=call(building,"getW") or 1,call(building,"getH") or 1
                local id="building:"..bridge.mapSignature..":"..tostring(call(building,"getIDString"))
                local parent=locationBuilder.beginBuilding(id,x,y,width,height)
                local rooms=call(building,"getRooms")
                local labels,unique={},{}
                report.building=index+1
                phase("rooms",nil,size(rooms))
                for roomIndex=0,size(rooms)-1 do
                    local room=at(rooms,roomIndex)
                    local label=tostring(call(room,"getName") or "room")
                    if not unique[label] then unique[label]=true;labels[#labels+1]=label end
                    local rx,ry=call(room,"getX") or x,call(room,"getY") or y
                    local rid="room:"..bridge.mapSignature..":"..tostring(call(room,"getIDString"))
                    locationBuilder.addRoom(rid,label,rx*2+(call(room,"getW") or 1),ry*2+(call(room,"getH") or 1),call(room,"getZ") or 0,parent)
                    withinCount=withinCount+1
                    report.processed=roomIndex+1;report.progress=report.processed/math.max(1,report.total);checkpoint()
                end
                table.sort(labels);locationBuilder.endBuilding(labels)
            else coverage.buildings.partial=true end
            report.phase,report.domain,report.total="buildings",nil,size(buildings)
            report.building=index+1;report.processed=index+1;report.progress=report.processed/math.max(1,report.total);checkpoint()
        end
        geometry=locationBuilder.finish("pending");locationBuilder=nil
        phase("location_fingerprinting",nil,geometry.count)
        local columns=geometry.storage
        local geometrySignature=fingerprint({mapId=columns.mapId,names=columns.names,categories=columns.categories,buildings=columns.buildings,rooms=columns.rooms,
            buildingIds=columns.ids.buildings,roomIds=columns.ids.rooms},checkpoint)
        geometry.signature=geometrySignature;columns.signature=geometrySignature
        geometry=Catalog.recordSource(geometry)
        definitionParts[#definitionParts+1]=geometry
        groups.nativeSignature=geometrySignature
        phase("linking",nil,nil);joins:finish(_G.SuburbsDistributions,_G.ProceduralDistributions);joins=nil
        enrichmentData=enrichmentEdges.finish();enrichmentEdges=nil;activeEdges=nil
        local extraSignature=environment..":enrichment:"..fingerprint({count=enrichmentCount,edges=enrichmentData,groups=groups},checkpoint)
        local extra=enrichment.finish(extraSignature);enrichment=nil
        if extra.count>0 then definitionParts[#definitionParts+1]=extra end
        groups=Catalog.relationGroups(groups)
        coverage.fixtures={state="partial",reason="Only static mapped rooms and legitimately inspected containers are indexed."}
        bridge.coverage=coverage
        phase("fingerprinting",nil,definitionCount+geometry.count+enrichmentCount)
        local signature=bridge.build..":"..environment..":"..fingerprint({definitions=definitionHashes,geometry=geometrySignature,enrichment=extraSignature},checkpoint)
        return {sourceId="local_game",signature=signature,
            manifest={providerId="local_game",lineageId=lineage,sourceClass="local",localGame=true,enabled=true,license="local game access",
                domains={"definitions","recipes","distributions","buildings","rooms"}},
            recordSource=Catalog.combineRecordSources(definitionParts,signature),relationStores={recipeData,enrichmentData},
            relationGroups=groups,records={},relations={},coverage=coverage}
    end)
end

function Bridge:mapSourceIdentity()
    local grid=call(global("getWorld"),"getMetaGrid")
    local zones=call(grid,"getZones")
    return table.concat({hash(table.concat(strings(global("getLotDirectories")),"|")),
        hash(table.concat(strings(global("getActivatedMods")),"|")),tostring(grid),tostring(size(zones))},"|")
end

function Bridge:roadSourceContext(mapUI)
    local grid=call(global("getWorld"),"getMetaGrid")
    local canvas=mapUI and (mapUI.mapUI or mapUI)
    local object=canvas and canvas.javaObject
    local api=mapUI and mapUI.mapAPI or call(object,"getAPIv3")
    local maps=strings(global("getLotDirectories"))
    return {grid=grid,zones=call(grid,"getZones"),streets=call(api,"getStreetsAPI"),maps=maps,mods=strings(global("getActivatedMods")),mapSignature=hash(table.concat(maps,"|")),
        build=self.build,allowed=self:capabilities().nativeMap==true,
        entries=function(data)return global("getStreets",data)end}
end

function Bridge:mapJob(mapUI)
    local bridge=self
    bridge.nativeRoadCacheMapUI=mapUI
    return Scheduler.job("native-roads",4,self.mapSignature,function(pulse,budget)
        while NativeRoadCache.preparing(bridge) do coroutine.yield({phase="native_cache_preparing",progress=0}) end
        local primed=(not bridge.nativeRoadSignature or bridge.nativeRoadLabelsReady) and NativeRoadCache.peek(bridge)
        if primed then
            primed=NativeRoadCache.verifyPrimed(bridge,budget)
        end
        if primed then
            bridge.nativeRoadLabelsReady=false
            if primed.signature~=bridge.nativeRoadSignature then bridge.mapRevision=bridge.mapRevision+1;bridge.nativeRoadSignature=primed.signature end
            primed.revision=bridge.mapRevision
            if primed.labelsVerified==false and mapUI and bridge.nativeRoadCacheScheduler and not bridge.nativeRoadLabelJobPending then
                local labels=NativeRoadCache.sourceJob(bridge,mapUI,false);labels.key="native-road-labels";labels.priority=5
                bridge.nativeRoadLabelJobPending=true
                bridge.nativeRoadPendingLabels={job=labels,completed=function(value,failure)
                    bridge.nativeRoadLabelJobPending=false
                    if not failure and value and value.available and value.labelsVerified then bridge.nativeRoadLabelsReady=true end
                end}
            end
            return primed
        end
        local job=NativeRoadCache.sourceJob(bridge,mapUI)
        local sourceRecord,sourceIdentity
        while true do
            local state=job.step(64,budget())
            if state.done then
                if not state.error and state.result and state.result.available then
                    local result=state.result;result.available=nil
                    if result.signature~=bridge.nativeRoadSignature then bridge.mapRevision=bridge.mapRevision+1;bridge.nativeRoadSignature=result.signature end
                    result.revision=bridge.mapRevision
                    return result
                end
                sourceRecord=state.result and state.result.source;sourceIdentity=state.result and state.result.identity
                bridge.roadCacheStatus={state="unavailable",reason=state.error or state.result and state.result.reason}
                break
            end
            coroutine.yield(state)
        end
        coroutine.yield({phase="native_cache_fallback",progress=0})
        job=bridge:liveMapJob(mapUI)
        while true do
            local state=job.step(64,budget())
            if state.done then
                if state.error then JobBoundary.fail(state.error) end
                local result=state.result
                if sourceRecord and sourceRecord.complete then
                    coroutine.yield({phase="native_cache_live_source_check",progress=0})
                    local verify=NativeRoadSource.job(bridge,mapUI)
                    while true do
                        local checked=verify.step(64,budget())
                        if checked.done then
                            if not checked.error and checked.result and checked.result.available and checked.result.rawSignature==sourceRecord.rawSignature then
                                result.nativeInputSignature=checked.result.signature.."|"..bridge:mapSourceIdentity()
                                if bridge.nativeRoadCacheStore and bridge.nativeRoadCacheScheduler then
                                    local normalize=NativeRoadCache.compactSourceJob(bridge,result,checked.result,bridge:mapSourceIdentity())
                                    while true do
                                        local packed=normalize.step(64,budget())
                                        if packed.done then if packed.error then JobBoundary.fail(packed.error) end;result=packed.result;break end
                                        coroutine.yield(packed)
                                    end
                                else NativeRoadCache.rememberLive(bridge,result,checked.result,bridge:mapSourceIdentity()) end
                            end
                            break
                        end
                        coroutine.yield(checked)
                    end
                end
                return result
            end
            coroutine.yield(state)
        end
    end)
end

function Bridge:configureRoadCache(store,scheduler)
    self.nativeRoadCacheStore=store;self.nativeRoadCacheScheduler=scheduler
    NativeRoadCache.bind(self,store,scheduler)
end
function Bridge:releaseRoadCache()NativeRoadCache.release(self);self.nativeRoadCacheMapUI=nil end
function Bridge:bootstrapRoadCache()return NativeRoadCache.bootstrap(self)end
function Bridge:submitRoadCacheJobs(scheduler)
    if self.nativeRoadPendingLabels then local item=self.nativeRoadPendingLabels;self.nativeRoadPendingLabels=nil;scheduler:submit(item.job,item.completed) end
    NativeRoadCache.submitPending(self,scheduler)
end
function Bridge.releaseAllRoadCaches()NativeRoadCache.invalidate()end

function Bridge:liveMapJob(mapUI)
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
            if size(nativeZones)~=count then JobBoundary.fail("Native zone registry changed during extraction. Refresh road metadata.") end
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
        if not unchanged or sourceIdentity~=bridge:mapSourceIdentity() then JobBoundary.fail("Native map metadata changed during extraction. Refresh road metadata.") end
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

function Bridge:explorationGrid()
    if self.build~="42.22.2" then return nil,"unsupported-native-known-build:"..tostring(self.build) end
    if not WorldMapVisited then return nil,"native-known-unavailable" end
    if ISWorldMap and ISWorldMap.IsAllowed and not ISWorldMap.IsAllowed() then return nil,"native-map-disallowed" end
    return 32,"native-known-42.22.2-grid32-v1"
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
    local context=containerContext(container)
    if not context then
        if self.mobileInspection and self.mobileInspection.container==container then clearInspection(self) end
        return nil
    end
    local p=point(context.square)
    if not p or p.z==nil then return nil end
    local sprite=call(call(context.parent,"getSprite"),"getName")
    local index,objectIndex=context.containerIndex,context.objectIndex
    local kind=tostring(call(container,"getType") or "unknown")
    local continuity,reason
    if context.mobile then
        local active=self.mobileInspection
        if not active then return nil end
        if visibleLootContainer(self.playerNum)~=active.container then clearInspection(self);return nil end
        if active.container~=container then return nil end
        continuity,reason=active.token,"mobile_inspection_continuity_unverified"
    else continuity,reason=self.containerContinuity:identify(p,objectIndex) end
    if not continuity then return nil end
    return {id=table.concat({self.mapSignature,p.x,p.y,p.z,kind,index,objectIndex or "?"},":"),
        mapId=self.mapSignature,x=p.x,y=p.y,z=p.z,objectType=kind,sprite=tostring(sprite or "unknown"),
        containerKind=context.kind,containerIndex=index,objectIndex=objectIndex,continuitySession=self.sessionId,continuityReason=reason,
        replacementToken=tostring(sprite or "unknown")..":"..tostring(objectIndex or "?")..":"..tostring(continuity)}
end

function Bridge:containerLocationChanged(object,reason)
    local mobile=self.mobileInspection
    local intent=self.inspectionIntent
    local square=call(object,"getSquare") or object
    local p=point(square)
    local mobileChanged=mobile and (object==call(mobile.container,"getParent") or object==call(mobile.container,"getWorldItem")
        or reason=="loaded_tile_continuity_changed" and p and intent and intent.x==p.x and intent.y==p.y and intent.z==p.z)
    if mobileChanged then clearInspection(self) end
    if not p then return mobileChanged or false end
    local index=reason~="loaded_tile_continuity_changed" and call(object,"getObjectIndex") or nil
    local changed=self.containerContinuity:invalidate(p,reason,index)
    if changed and intent and intent.x==p.x and intent.y==p.y and intent.z==p.z then clearInspection(self) end
    return changed or mobileChanged or false
end

function Bridge:beginInspection(container)
    local context=containerContext(container)
    if not context then clearInspection(self);return end
    if context.mobile then
        if visibleLootContainer(self.playerNum)~=container then clearInspection(self);return end
        if self.mobileInspection and self.mobileInspection.container==container then
            local current=self:containerLocator(container)
            if current and self.inspectionIntent and self.inspectionIntent.id==current.id then return end
        end
        clearInspection(self)
        self.mobileInspectionSequence=(self.mobileInspectionSequence or 0)+1
        self.mobileInspection={container=container,token=self.sessionId..":mobile-inspection:"..self.mobileInspectionSequence}
    else clearInspection(self) end
    local locator=self:containerLocator(container)
    if locator then self.inspectionIntent={id=locator.id,x=locator.x,y=locator.y,z=locator.z,sessionMs=self.sessionMs} end
end

function Bridge:containerCounts(container,limit)
    local list=call(container,"getItems")
    local length=call(list,"size")
    if type(length)~="number" or length~=length or length<0 or length%1~=0 or length>(limit or 512) then
        return nil,"Direct inventory list unavailable or exceeds inspection limit"
    end
    local counts={}
    for i=0,length-1 do
        local id=call(call(list,"get",i),"getFullType")
        if type(id)~="string" or #id>512 or not id:match("^[^%.%s]+%.[^%.%s]+$") or id:find("%c") then
            return nil,"Direct inventory entry has no valid canonical item type"
        end
        counts[id]=(counts[id] or 0)+1
    end
    return counts
end

function Bridge:visibleInventorySample(settings)
    local container=visibleLootContainer(self.playerNum)
    if not container or call(container,"isInCharacterInventory",self:player()) then clearInspection(self);return nil end
    if self.mobileInspection and self.mobileInspection.container~=container then clearInspection(self) end
    local locator=self:containerLocator(container)
    if not locator or not self.inspectionIntent or self.inspectionIntent.id~=locator.id then clearInspection(self);return nil end
    local counts,countReason=self:containerCounts(container,4096)
    if not counts then return nil,countReason end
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
    local buildingClusterId
    if buildingDef then
        local x,y,x2,y2=call(buildingDef,"getX"),call(buildingDef,"getY"),call(buildingDef,"getX2"),call(buildingDef,"getY2")
        local valid=true
        for _,value in ipairs({x,y,x2,y2}) do
            if type(value)~="number" or value~=value or value<=-math.huge or value>=math.huge
                or value~=math.floor(value) then valid=false end
        end
        if x==nil or y==nil or x2==nil or y2==nil then valid=false end
        if valid
            and x2>x and y2>y and locator.x>=x and locator.x<x2 and locator.y>=y and locator.y<y2 then
            buildingClusterId=table.concat({"native-building",self.mapSignature or "world",x,y,x2,y2},"|")
        end
    end
    local kind=locator.containerKind
    local client=global("isClient")
    local runtimeMode=client==false and "singleplayer" or client==true and "multiplayer" or "unknown"
    return {scopeId=self.scopeId,locator=locator,identityQuality="composed",origin=(kind=="vehicle" or kind=="corpse" or kind=="bag") and "mobile" or "unknown",containerKind=kind,
        containerClass=locator.objectType,counts=counts,gameHours=self.gameHours,sessionMs=self.sessionMs,
        sessionId=self.sessionId,worldClockGeneration=self.worldClockGeneration,
        sync=client==false and "verified" or client==true and "stabilized" or "incomplete",runtimeMode=runtimeMode,
        visible=true,inspectionId=current.visitId,visitId=current.visitId,inspectionStartedSessionMs=current.startMs,settled=pending==0,
        pendingTransfers=pending,countSemantics="direct_item_entries",countsComplete=true,countSource="native_direct_entries",contamination={},
        buildingId=buildingDef and tostring(call(buildingDef,"getIDString")) or nil,buildingClusterId=buildingClusterId}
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
    if self.nativeRoadPendingLabels then self.nativeRoadPendingLabels.job.cancel();self.nativeRoadPendingLabels=nil end
    NativeRoadCache.release(self)
    if self.fuelObserver then self.fuelObserver:shutdown() end
    self.containerContinuity:clear()
    clearInspection(self)
end

Bridge.hash=hash
Bridge.call=call
Bridge.listSize=size
Bridge.listAt=at
return Bridge
