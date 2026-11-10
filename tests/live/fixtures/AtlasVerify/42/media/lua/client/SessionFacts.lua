local Json=require "KnoxAtlas/Json"
local last=0
local history={}
local previous

local function call(object,name)
    if not object then return nil end
    local method=object[name]
    if type(method)~="function" then return nil end
    local ok,value=pcall(method,object)
    if ok then return value end
end

local tick=Events.OnTickEvenPaused or Events.OnTick
tick.Add(function()
    local now=getTimestampMs()
    if now-last<1000 then return end
    last=now
    local player=getSpecificPlayer(0)
    if not player then return end
    local descriptor=call(player,"getDescriptor")
    local role=call(player,"getRole")
    local row={capturedAtMs=now,qaOnly=true,readOnly=true,gameVersion=getCore():getVersion(),
        playerObject=tostring(player),descriptorObject=tostring(descriptor),
        descriptorId=call(descriptor,"getID"),forename=call(descriptor,"getForename"),surname=call(descriptor,"getSurname"),
        username=call(player,"getUsername"),onlineId=call(player,"getOnlineID"),sqlId=call(player,"getSqlID"),
        accessLevel=call(player,"getAccessLevel"),roleName=call(role,"getName"),godMode=call(player,"isGodMod"),
        dead=call(player,"isDead"),x=call(player,"getX"),y=call(player,"getY"),z=call(player,"getZ")}
    local identity=tostring(row.playerObject).."|"..tostring(row.descriptorId).."|"..tostring(row.dead)
    if identity~=previous then
        history[#history+1]=row
        if #history>32 then table.remove(history,1) end
        previous=identity
    end
    local text=Json.encode({current=row,history=history},{maxBytes=65536,maxNodes=4096})
    if not text then return end
    local writer=getFileWriter("AtlasVerify/session-facts.json",true,false)
    if writer then writer:write(text);writer:close() end
end)
