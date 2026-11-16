local Catalog=require "KnoxAtlas/Catalog"
local Data=require "KnoxAtlas/CatalogData"
local Native=require "KnoxAtlas/NativeLocations"
local Membership={}
local forward={in_container=true,in_room=true,in_building=true,in_area=true,in_route=true,located_at=true,at=true,
    part_of=true,member_of=true,possible_source=true,spawns_in=true,distribution=true,source=true,location=true,
    observed_in=true,stored_in=true,spawn=true,within=true}
local reverse={contains=true,has_room=true,has_container=true,has_member=true}

function Membership.new(catalog,resolve,pulse,limits,gap,visible,scope,virtualEntities)
    local incoming,outgoing,propertyLinks={},{},{}
    local nativeSources,groups={},{ }
    local initialized=false
    local partial=false
    local function issue(message) partial=true;gap(message) end
    local function append(map,key,value)
        local list=map[key]
        if not list then list={};map[key]=list end
        local last=#list
        if last==0 or #list[last]>=256 then list[last+1]=value else list[last]=list[last]..value end
    end
    local function property(child,parent,claim)
        if type(parent)~="string" or child==parent then return end
        propertyLinks[#propertyLinks+1]={from=child,to=parent,claim=claim}
        local value=Data.ordinal(0)..Data.ordinal(#propertyLinks)
        append(incoming,parent,value);append(outgoing,child,value)
    end
    local function initialize()
        if initialized then return end
        initialized=true
        local nativeReaders={}
        for _,source in ipairs(catalog.recordSources or {}) do
            local data=source.recordSource.nativeLocations
            if data then nativeSources[#nativeSources+1]=data;nativeReaders[#nativeReaders+1]=Native.source(data) end
        end
        local relationCount=0
        for segmentIndex,segment in ipairs(catalog.relationSources or {}) do
            if segment.kind=="room-groups" then
                local byType,byTarget={},{ }
                local remaining=segment.limit
                for _,group in ipairs(segment.groups.groups) do
                    local count=math.min(group.count,remaining);remaining=remaining-count
                    if group.targets then
                        for index=1,count do
                            local target=group.targets[index]
                            byTarget[target]=byTarget[target] or {};byTarget[target][#byTarget[target]+1]={group=group,index=index}
                            pulse()
                        end
                    elseif count>0 then
                        local list=byType[group.roomType] or {};byType[group.roomType]=list
                        list[#list+1]={group=group,count=count}
                    end
                    pulse()
                    if remaining<=0 then break end
                end
                groups[#groups+1]={segment=segment,byType=byType,byTarget=byTarget}
            elseif segment.kind~="native-within" then
                for index=1,segment.limit do
                    relationCount=relationCount+1
                    if relationCount>limits.maxRelations then issue("Location joins exceed the relation limit");break end
                    local relation=Catalog.relationAt(segment,index,pulse)
                    if relation and (not relation.claim or relation.claim.applicability~="incompatible") then
                        local parent,child
                        if forward[relation.kind] then child,parent=relation.from,relation.to
                        elseif reverse[relation.kind] then child,parent=relation.to,relation.from
                        else
                            local target=resolve(relation.to)
                            local kind=target and target.kind
                            if kind=="container" or kind=="memory_container" or kind=="room" or kind=="building" or kind=="area" or kind=="route" then issue("An unsupported location relation cannot establish group membership") end
                        end
                        if parent and child and parent~=child then
                            local value=Data.ordinal(segmentIndex)..Data.ordinal(index)
                            append(incoming,parent,value);append(outgoing,child,value)
                        end
                    end
                    pulse()
                end
            end
            pulse()
        end
        for index=1,Catalog.count(catalog) do
            local id=Catalog.idAt(catalog,index)
            local native=false
            for _,reader in ipairs(nativeReaders) do if reader.indexOf(id) then native=true;break end end
            if not native then
                local entity=resolve(id)
                if entity then
                    local properties=entity.properties or {}
                    for _,kind in ipairs({"container","room","building","area","route"}) do property(id,properties[kind.."Id"]) end
                    for _,claim in ipairs(entity.claims or {}) do
                        if claim.applicability~="incompatible" then property(id,claim.locationId,claim) end
                    end
                end
            end
            pulse()
        end
    end
    local function references(values)
        local chunk,offset=1,1
        return function()
            local value=values and values[chunk]
            while value and offset>#value do chunk=chunk+1;offset=1;value=values[chunk] end
            if not value then return end
            local segment,index=Data.number(value,offset),Data.number(value,offset+4);offset=offset+8
            if segment==0 then return propertyLinks[index] end
            return Catalog.relationAt(catalog.relationSources[segment],index,pulse)
        end
    end
    local function links(id,up)
        initialize()
        local read=references((up and outgoing or incoming)[id])
        local nativeIndex,room,roomEnd=0,0,0
        local current,used
        local groupIndex,entryIndex=1,0
        local target=not up and resolve(id)
        local entries
        local relationRead=up and Catalog.relations(catalog,id,pulse)
        return function()
            while true do
                local relation=read()
                if not relation then break end
                local from,to=relation.from,relation.to
                if reverse[relation.kind] then from,to=to,from end
                return up and to or from,relation.claim
            end
            if up then
                while true do
                    local relation=relationRead()
                    if not relation then break end
                    if relation.kind=="within" or relation.kind=="possible_source" then return relation.to,relation.claim end
                    pulse()
                end
                return
            end
            while true do
                if current and room<=roomEnd then
                    local child=Native.roomId(current,room);room=room+1
                    return child,{id=child..":building:claim",sourceId="local_game",lineageId=current.mapId,evidence="placement",
                        applicability="matched",certainty="static_metadata",conditions={}}
                end
                nativeIndex=nativeIndex+1;current=nativeSources[nativeIndex]
                if not current then break end
                local ordinal=Native.source(current).indexOf(id,pulse)
                if ordinal and ordinal<=current.buildingCount then
                    local first,count=Native.buildingRooms(current,ordinal);room,roomEnd=first,first+count-1
                else current=nil end
            end
            while groupIndex<=#groups do
                local source=groups[groupIndex]
                if not entries then
                    entries={}
                    for _,entry in ipairs(source.byTarget[id] or {}) do entries[#entries+1]=entry end
                    if target and target.kind=="room" then
                        for _,entry in ipairs(source.byType[target.name] or {}) do
                            local data
                            for _,candidate in ipairs(nativeSources) do
                                if candidate.signature==source.segment.groups.nativeSignature then data=candidate;break end
                            end
                            local ordinal=data and Native.source(data).indexOf(id)
                            if ordinal then
                                local count=Native.roomTypeCount(data,entry.group.roomType)
                                local low,high=1,count
                                local found
                                while low<=high do
                                    local middle=math.floor((low+high)/2)
                                    local candidate=Native.roomTypeId(data,entry.group.roomType,middle)
                                    local reference=Native.source(data).indexOf(candidate)
                                    if reference==ordinal then found=middle;break elseif reference<ordinal then low=middle+1 else high=middle-1 end
                                    pulse()
                                end
                                if found and found<=entry.count then entries[#entries+1]={group=entry.group,index=found} end
                            end
                            pulse()
                        end
                    end
                end
                entryIndex=entryIndex+1
                local entry=entries[entryIndex]
                if entry then
                    local group=entry.group
                    local relationId=group.overrides and group.overrides[entry.index] or group.prefix..entry.index
                    return group.from,{id=relationId..":claim",sourceId=source.segment.sourceId,lineageId=source.segment.lineageId,
                        evidence="possible_source",certainty=group.certainty or "class_match_not_container_presence",
                        applicability=group.applicability,conditions=group.conditions}
                end
                groupIndex=groupIndex+1;entryIndex=0;entries=nil
            end
            if target and virtualEntities[id] and not used then
                used=true
                local index=0
                read=function()
                    while index<Catalog.count(catalog) do
                        index=index+1
                        local child=resolve(Catalog.idAt(catalog,index))
                        local point=child and (child.point or child.properties and child.properties.point)
                        pulse()
                        if point and visible(child) then
                            if target.kind=="area" then
                                local center=scope.area.center
                                if point.mapId==center.mapId and point.z==center.z and (point.x-center.x)^2+(point.y-center.y)^2<=scope.area.radius^2 then return {from=child.id,to=id} end
                            elseif target.kind=="route" then
                                local points=scope.route.points or scope.route.geometry
                                for at=2,#points do
                                    local a,b=points[at-1],points[at]
                                    local dx,dy=b.x-a.x,b.y-a.y
                                    local t=dx*dx+dy*dy==0 and 0 or math.max(0,math.min(1,((point.x-a.x)*dx+(point.y-a.y)*dy)/(dx*dx+dy*dy)))
                                    if point.mapId==a.mapId and point.z==a.z and (point.x-a.x-t*dx)^2+(point.y-a.y-t*dy)^2<=(scope.route.width or 30)^2 then return {from=child.id,to=id} end
                                    pulse()
                                end
                            end
                        end
                    end
                end
                local relation=read();if relation then return relation.from end
            end
        end
    end
    local function members(group)
        initialize()
        local queue={{id=group.id,depth=0,claims=group.claims or {},pathClaims={}}}
        local head,seen,byId,values=1,{},{},{}
        local incomplete=partial
        while head<=#queue do
            pulse()
            if head>limits.maxJoinVisits then incomplete=true;issue("A location join exceeds the visit limit");break end
            local visit=queue[head];head=head+1
            local key=visit.id.."|"..(visit.claims[1] and (visit.claims[1].id or tostring(visit.claims[1])) or "")
            if not seen[key] then
                seen[key]=true
                local entity=resolve(visit.id)
                if entity and visible(entity) then
                    local member=byId[visit.id]
                    if not member then
                        if #values>=limits.maxMembers then incomplete=true;issue("Location groups exceed the membership limit");break end
                        member={id=visit.id,claims={},pathClaims={}};byId[visit.id]=member;values[#values+1]=member
                    end
                    for _,field in ipairs({"claims","pathClaims"}) do
                        local existing={}
                        for _,claim in ipairs(member[field]) do existing[claim.id or claim]=true end
                        for _,claim in ipairs(visit[field]) do
                            if not existing[claim.id or claim] then
                                if #member[field]>=256 then incomplete=true;issue("Location evidence exceeds the per-member limit");break end
                                member[field][#member[field]+1]=claim
                            end
                        end
                    end
                end
                local nextLink=links(visit.id,false)
                while true do
                    local id,claim=nextLink()
                    if not id then break end
                    if visit.depth>=limits.maxJoinDepth then incomplete=true;issue("A location join exceeds the depth limit");break end
                    if #queue>=limits.maxJoinVisits then incomplete=true;issue("A location join exceeds the visit limit");break end
                    local child=resolve(id)
                    if child then
                        local path={};if claim then path[1]=claim end
                        for _,value in ipairs(visit.pathClaims) do path[#path+1]=value end
                        local claims=claim and {claim} or child.claims or {}
                        queue[#queue+1]={id=id,depth=visit.depth+1,claims=claims,pathClaims=path}
                    end
                    pulse()
                end
            end
        end
        local coverage=catalog.coverage or {}
        values.partial=incomplete or coverage.partial or coverage.complete==false or coverage.locationComplete==false or coverage.relationsComplete==false
        return values
    end
    local function ancestors(entity,kind)
        local result,queue,seen={},{{id=entity.id,depth=0}},{}
        local head=1
        while head<=#queue and head<=limits.maxJoinVisits do
            local visit=queue[head];head=head+1
            if not seen[visit.id] then
                seen[visit.id]=true
                local target=resolve(visit.id)
                if target and (target.kind==kind or kind=="container" and target.kind=="memory_container") then result[visit.id]=true end
                local read=links(visit.id,true)
                while visit.depth<limits.maxJoinDepth and #queue<limits.maxJoinVisits do
                    local id=read();if not id then break end
                    queue[#queue+1]={id=id,depth=visit.depth+1};pulse()
                end
            end
            pulse()
        end
        local incomplete=head<=#queue
        if incomplete then issue("A location join exceeds the visit limit") end
        return result,incomplete or partial
    end
    return {members=members,ancestors=ancestors}
end

return Membership
