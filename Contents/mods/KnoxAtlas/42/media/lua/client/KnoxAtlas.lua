if KnoxAtlas and KnoxAtlas.installed then return KnoxAtlas end

local Bridge=require "KnoxAtlas/Bridge"
local Storage=require "KnoxAtlas/Storage"
local Settings=require "KnoxAtlas/Settings"
local App=require "KnoxAtlas/App"
local UI=require "KnoxAtlas/UI"
local TransferObserver=require "KnoxAtlas/TransferObserver"

KnoxAtlas={version="0.1.1",installed=true,apps={},detachers={},pending={},errors={},sessionSynchronized=false}
local Atlas=KnoxAtlas
local observers={}

local function observeMethod(owner,name,after,before)
    if not owner or type(owner[name])~="function" then return end
    local original=owner[name]
    local wrapper=function(self,...)
        local args={...}
        local captured
        if before then
            local ok,value=pcall(before,self,unpack(args))
            if ok then captured=value else print("KnoxAtlas observation preparation: "..tostring(value)) end
        end
        local results={original(self,unpack(args))}
        local ok,failure=pcall(after,self,captured,unpack(args))
        if not ok then print("KnoxAtlas observation: "..tostring(failure)) end
        return unpack(results)
    end
    owner[name]=wrapper
    observers[#observers+1]={owner=owner,name=name,original=original,wrapper=wrapper}
end

local function installObservers()
    if Atlas.transferDetach then return end
    local function selected(page)
        local app=Atlas.apps[page.player or 0]
        if app and type(getPlayerLoot)=="function" and page==getPlayerLoot(app.playerNum) and page.inventoryPane then
            app.bridge:beginInspection(page.inventoryPane.inventory)
        end
    end
    observeMethod(ISInventoryPage,"onBackpackClick",selected)
    observeMethod(ISInventoryPage,"onJoypadDown",selected)
    Atlas.transferDetach,Atlas.transferForget=TransferObserver.install(function(playerNum) return Atlas.apps[playerNum] end)
end

local function closeSlot(playerNum)
    local app=Atlas.apps[playerNum]
    if not app then return end
    if Atlas.transferForget then Atlas.transferForget(playerNum) end
    local detach=Atlas.detachers[playerNum]
    if detach then pcall(detach) end
    app:shutdown()
    app.actor=nil
    Atlas.apps[playerNum]=nil; Atlas.detachers[playerNum]=nil
end

local function start(playerNum,globalOverride)
    playerNum=playerNum or 0
    local previous=Atlas.apps[playerNum]
    if previous then
        local character,quality=previous.bridge:characterIdentity()
        if previous.running and previous.actor==previous.bridge:player() and previous.scope.character==character
            and previous.scope.characterIdentityQuality==quality then return previous end
        closeSlot(playerNum)
    end
    local bridge=Bridge.new(playerNum)
    if not bridge:player() then bridge:shutdown(); return nil end
    bridge:advance()
    local io=bridge:storageIO()
    local globals,globalFailure=Storage.new(io,{id="global"})
    if not globals then error(globalFailure) end
    local prefs,prefsStatus=globals:load("settings")
    local globalRecovery=prefsStatus and prefsStatus.readOnly and {value=prefs,status=prefsStatus} or nil
    local globalValues=not globalRecovery and (globalOverride or prefs and prefs.values) or {}
    local effectiveGlobal=Settings.resolve(globalValues)
    local scope=bridge:scope(effectiveGlobal["privacy.profile"])
    local storage,failure=Storage.new(io,scope.storageIdentity or scope)
    if not storage then error(failure) end
    local publicStore,publicFailure=Storage.new(io,{id="dataset:"..bridge.build..":"..scope.maps..":"..scope.mods})
    if not publicStore then error(publicFailure) end
    local app=App.new(bridge,storage,{globalStore=globals,publicStore=publicStore,global=globalValues,globalRecovery=globalRecovery})
    app.playerNum=playerNum
    app.actor=bridge:player()
    Atlas.apps[playerNum]=app
    Atlas.detachers[playerNum]=UI.install(app)
    installObservers()
    print("KnoxAtlas client initialized player="..playerNum.." build="..bridge.build.." scope="..scope.id)
    return app
end

function Atlas.getApp(playerNum) return Atlas.apps[playerNum or 0] end

function Atlas.open(playerNum)
    local app=start(playerNum)
    if app then return UI.open(app) end
    return false
end

function Atlas.diagnostics(playerNum)
    local app=Atlas.apps[playerNum or 0]
    if not app then return {version=Atlas.version,initialized=false} end
    return {version=Atlas.version,initialized=true,viewRevision=app.revision,
        capabilities=app.bridge:capabilities(),jobs=app.scheduler:status(),errors=app.diagnosticMessages}
end

local function shutdown()
    if Bridge.releaseAllRoadCaches then Bridge.releaseAllRoadCaches() end
    for playerNum in pairs(Atlas.apps) do
        local ok,failure=pcall(closeSlot,playerNum)
        if not ok then print("KnoxAtlas shutdown: "..tostring(failure)) end
    end
    Atlas.apps={}; Atlas.detachers={}; Atlas.pending={}
    Atlas.sessionSynchronized=false
    for _,record in ipairs(observers) do
        if record.owner[record.name]==record.wrapper then record.owner[record.name]=record.original end
    end
    observers={}
    if Atlas.transferDetach then Atlas.transferDetach(); Atlas.transferDetach=nil end
    Atlas.transferForget=nil
end

if type(ISServerDisconnectUI_OnServerDisconnectUI)~="function" then require "ISUI/ISServerDisconnectUI" end
local disconnectUI=ISServerDisconnectUI_OnServerDisconnectUI
ISServerDisconnectUI_OnServerDisconnectUI=function(...)
    shutdown()
    return disconnectUI(...)
end

local function tick()
    for playerNum in pairs(Atlas.pending) do
        local ok,failure=pcall(start,playerNum)
        if ok and failure then Atlas.pending[playerNum]=nil
        elseif not ok and Atlas.errors[playerNum]~=tostring(failure) then
            Atlas.errors[playerNum]=tostring(failure); print("KnoxAtlas initialization: "..tostring(failure))
        end
    end
    for playerNum,app in pairs(Atlas.apps) do
        if app.profileChangeRequested then
            local values=App.copy(app.prefs.global)
            values["privacy.profile"]=app.settings["privacy.profile"]
            closeSlot(playerNum)
            local ok,replacement=pcall(start,playerNum,values)
            if not ok then Atlas.errors[playerNum]=tostring(replacement); Atlas.pending[playerNum]=true end
        else
            local ok,failure=pcall(function() app:tick() end)
            if not ok then app:_error("Runtime",failure) end
            local drawn,drawFailure=pcall(UI.update,app)
            if not drawn then app:_error("Map workspace",drawFailure) end
        end
    end
end

Events.OnCreatePlayer.Add(function(playerNum)
    if type(isIngameState)=="function" and isIngameState()==false then Bridge.new(playerNum or 0):bootstrapRoadCache() end
    Atlas.pending[playerNum or 0]=true
end)
Events.OnConnected.Add(function() Atlas.sessionSynchronized=true end)
Events.OnGameStart.Add(function() Atlas.pending[0]=true end)
local function containerLocationChanged(object,reason)
    for _,app in pairs(Atlas.apps) do app.bridge:containerLocationChanged(object,reason) end
end
if Events.OnObjectAboutToBeRemoved then Events.OnObjectAboutToBeRemoved.Add(function(object) containerLocationChanged(object,"observed_object_removal") end) end
if Events.OnObjectAdded then Events.OnObjectAdded.Add(function(object) containerLocationChanged(object,"observed_object_addition") end) end
if Events.LoadGridsquare then Events.LoadGridsquare.Add(function(square) containerLocationChanged(square,"loaded_tile_continuity_changed") end) end
local tickEvent=Events.OnTickEvenPaused or Events.OnTick
tickEvent.Add(tick)
Events.OnMainMenuEnter.Add(shutdown)
if Events.OnSave then Events.OnSave.Add(function() for _,app in pairs(Atlas.apps) do app:flush() end end) end
if Events.OnPostSave then Events.OnPostSave.Add(shutdown) end
if Events.OnDisconnect then Events.OnDisconnect.Add(shutdown) end
if type(getPlayer)=="function" and getPlayer() then Atlas.pending[0]=true end

return Atlas
