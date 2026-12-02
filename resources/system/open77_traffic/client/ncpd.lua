local channel = "open77_traffic:ncpd:"
local page, openPayload
local ready, opened, onDuty = false, false, false
local reopenAfter = 0
local portraitVersion = 0
local portraitBusy = false
local base64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

local function encodePhoto(bytes)
    local chunks = {}
    for i = 1, #bytes, 3 do
        local a, b, c = bytes:byte(i, i + 2)
        local n = (a << 16) | ((b or 0) << 8) | (c or 0)
        local x, y, z, w = (n >> 18) + 1, ((n >> 12) & 63) + 1, ((n >> 6) & 63) + 1, (n & 63) + 1
        chunks[#chunks + 1] = base64:sub(x, x) .. base64:sub(y, y)
            .. (b and base64:sub(z, z) or "=") .. (c and base64:sub(w, w) or "=")
        if #chunks % 160 == 0 then Wait(0) end
    end
    return table.concat(chunks)
end

local function showRecord(payload)
    if not opened or not ready or type(payload) ~= "table" or type(payload.dossier) ~= "table" then return end
    portraitVersion = portraitVersion + 1
    local version = portraitVersion
    local npcId = math.tointeger(tonumber(payload.npc) or 0)
    page:send("ncpd:record", { dossier = payload.dossier, photoPending = npcId ~= nil and npcId > 0 })
    if not npcId or npcId <= 0 then return end
    CreateThread(function()
        local deadline = Open77.time.monotonic() + 1.5
        while portraitBusy and opened and portraitVersion == version and Open77.time.monotonic() < deadline do
            Wait(50)
        end
        if not opened or portraitVersion ~= version then return end
        local photo, photoStatus
        if not portraitBusy then
            portraitBusy = true
            local ok, encoded, status = pcall(function()
                local entity = Open77.npcs.entity(npcId)
                if not entity or entity == 0 then return nil end
                local before = Open77.character.position(entity)
                if not before then return nil end
                Wait(200)
                if not opened or portraitVersion ~= version or Open77.npcs.entity(npcId) ~= entity then return nil end
                local after = Open77.character.position(entity)
                if not after then return nil end
                local x, y, z = after.x - before.x, after.y - before.y, after.z - before.z
                if x * x + y * y + z * z > 0.0225 then
                    if payload.plate then return nil, "Stop the vehicle and run the plate again for a photo." end
                    return nil, "Wait for the pedestrian to stop moving and try again for a photo."
                end
                local shot = Open77.screen.mugshot(entity, {
                    crop = 0.4, scale = 0.30, quality = 82, settleFrames = 12, maxBytes = 12288,
                })
                local image = shot and shot:await()
                if not image or image.format ~= "jpeg" or type(image.bytes) ~= "string" or #image.bytes > 12288 then return nil end
                return encodePhoto(image.bytes)
            end)
            portraitBusy = false
            if ok then photo, photoStatus = encoded, status end
        end
        if opened and portraitVersion == version then
            page:send("ncpd:portrait", { jpeg = photo, status = photoStatus })
        end
    end)
end

local handheldProfile = "phone_walk"
local handheldSession

local function cancelHandheld(session)
    local request
    if session.playbackId then
        request = Open77.exports.call("open77_animations", "cancel", session.playbackId)
    elseif not handheldSession then
        request = Open77.exports.call("open77_animations", "cancelProfile", handheldProfile)
    end
    if request then request:await() end
end

local function playHandheld()
    if handheldSession then return end
    local session = {}
    handheldSession = session
    CreateThread(function()
        Wait(160)
        if handheldSession ~= session then return end
        local request = Open77.exports.call("open77_animations", "request", handheldProfile, {
            loop = true,
        })
        if not request then return end
        session.requested = true
        local playback = request:await()
        session.playbackId = type(playback) == "table" and playback.playbackId or nil
        if session.playbackId and handheldSession ~= session then cancelHandheld(session) end
    end)
end


local dialogueNpc
local streetAccess = {}

local function close()
    if not opened then return end
    reopenAfter = Open77.time.monotonic() + 0.5
    opened, openPayload, dialogueNpc = false, nil, nil
    portraitVersion = portraitVersion + 1
    local session = handheldSession
    handheldSession = nil
    if session and session.requested then CreateThread(function() cancelHandheld(session) end) end
    if not page or not ready then return end
    page:setFocus(false, false)
    page:send("ncpd:close", {})
end

local function show()
    if not opened or not ready then return end
    local focused = page:setFocus(true, true)
    if focused == false then close(); return end
    if dialogueNpc then
        page:send("ncpd:dialogueOpen", { npc = dialogueNpc })
        local sent = TriggerServerEvent(channel .. "streetRequest", "begin", dialogueNpc)
        if not sent then page:send("ncpd:reply", {message = "The conversation could not start."}) end
        return
    end
    local payload = openPayload
    page:send("ncpd:open", payload and { plate = payload.plate, message = payload.message } or {})
    playHandheld()
    openPayload = nil
    showRecord(payload)
end

local function submit(payload)
    if not opened or type(payload) ~= "table" then return end
    local action, value = payload.action, payload.value
    if type(action) ~= "string" then return end
    if dialogueNpc then
        if action == "identify" or action == "question" or action == "destination" or action == "reason"
            or action == "reassure" or action == "press" or action == "confront" or action == "warrant" or action == "arrest" then
            local sent = TriggerServerEvent(channel .. "streetRequest", action, dialogueNpc)
            if not sent then page:send("ncpd:reply", {message = "The request could not be sent."}) end
        end
        return
    end
    if action == "plate" and type(value) == "string"
        and #value <= 16 and (value:match("^[1-9]%d*$") or value:upper():match("^NC%d%d%d%d%d$")) then
        local sent, reason = TriggerServerEvent(channel .. "vehicleRequest", action, value)
        if not sent then
            page:send("ncpd:reply", { message = "Request not sent: " .. tostring(reason or "connection unavailable") })
        end
    elseif action == "duty" and (value == "on" or value == "off") then
        TriggerServerEvent("open77:command:execute", "ncpd", "duty", value)
    elseif action == "warrants" and type(value) == "string" and #value <= 100 then
        local sent = TriggerServerEvent(channel .. "warrantListRequest", value)
        if not sent then page:send("ncpd:warrantList", {error = "Warrant request could not be sent."}) end
    elseif action == "records" and type(value) == "string"
        and #value > 0 and #value <= 100 and not value:find("%c") then
        local sent, reason = TriggerServerEvent(channel .. "subjectRequest", value)
        if not sent then
            page:send("ncpd:reply", { message = "Search not sent: " .. tostring(reason or "connection unavailable") })
        end
    elseif action == "esp" then
        TriggerServerEvent("open77:command:execute", "traffic.esp")
        close()
    else
        page:send("ncpd:reply", { message = "Enter a valid number plate, subject ID, or driver name." })
    end
end

local creatorOpen = false
AddEventHandler("open77_creator:visibility", function(visible)
    creatorOpen = visible == true
    if creatorOpen then close() end
end)

local function openMenu(payload)
    if creatorOpen then return end
    if not onDuty then return end
    local plateResult = type(payload) == "table" and type(payload.message) == "string"
    if not plateResult and (opened or Open77.time.monotonic() < reopenAfter) then return end
    dialogueNpc = type(payload) == "table" and payload.dialogueNpc or nil
    openPayload = plateResult and payload or nil
    if not page then
        page = WebUI.create({entry = "web/ncpd.html", layer = "menu", width = 1920,
            height = 1080, fps = 30, zIndex = 723, transparent = true, visible = true})
        if not page then return end
        page:on("ncpd:ready", function() ready = true; show() end)
        page:on("ncpd:close", close)
        page:on("ncpd:action", submit)
    end
    opened = true
    show()
end

local function nativeDispatchMarker(position, label)
    return Open77.blips.create({position = position, title = label, color = "#FF414B", routable = true})
end

local firearmMarker
local function clearFirearmMarker()
    local marker = firearmMarker
    firearmMarker = nil
    if marker then
        if marker.id then pcall(function() exports.op77_map3d:removeBlip(marker.id) end) end
        if marker.native then Open77.blips.remove(marker.native) end
    end
end

RegisterNetEvent(channel .. "firearmReport", function(position)
    if not onDuty or type(position) ~= "table" then return end
    if type(position.x) ~= "number" or type(position.y) ~= "number" or type(position.z) ~= "number" then return end
    clearFirearmMarker()
    local ok, id, reason = pcall(function()
        return exports.op77_map3d:addBlip({
            id = "ncpd-firearm-report", position = position, color = "#FF414B", icon = "warning",
            label = "Firearm last seen", map = true, minimap = true, edge = true, routable = true,
        })
    end)
    local native = nativeDispatchMarker(position, "Firearm last seen")
    if not native and (not ok or not id) then
        Open77.log.warn("NCPD firearm map marker unavailable: " .. tostring(ok and reason or id))
        return
    end
    local marker = {id = ok and id or nil, native = native}
    firearmMarker = marker
    CreateThread(function()
        Wait(180000)
        if firearmMarker == marker then clearFirearmMarker() end
    end)
end)

local wantedMarkers, nativeWantedMarkers = {}, {}
local function updateWantedMarkers(reports)
    local present = {}
    for _, report in ipairs(reports) do
        local player = tonumber(report.id)
        if player and type(report.x) == "number" and type(report.y) == "number" and type(report.z) == "number" then
            present[player] = true
            local position = {x = report.x, y = report.y, z = report.z}
            local label = ("%s · Wanted %d"):format(tostring(report.name or "Suspect"), tonumber(report.level) or 0)
            local native = nativeWantedMarkers[player]
            if native and Open77.blips.setPosition(native, position) then
                Open77.blips.setTitle(native, label)
            else
                if native then Open77.blips.remove(native) end
                nativeWantedMarkers[player] = nativeDispatchMarker(position, label)
            end
            local marker = wantedMarkers[player]
            if marker then
                local ok, updated = pcall(function()
                    return exports.op77_map3d:updateBlip(marker, {position = position, label = label})
                end)
                if not ok or not updated then marker = nil end
            end
            if not marker then
                local ok, id = pcall(function()
                    return exports.op77_map3d:addBlip({
                        id = "ncpd-wanted-" .. player, position = position, label = label,
                        color = "#FF414B", icon = "crosshair", map = true, minimap = true, edge = true, routable = true,
                    })
                end)
                marker = ok and id or nil
            end
            wantedMarkers[player] = marker
        end
    end
    for player, marker in pairs(nativeWantedMarkers) do
        if not present[player] then
            Open77.blips.remove(marker)
            nativeWantedMarkers[player] = nil
        end
    end
    for player, marker in pairs(wantedMarkers) do
        if not present[player] then
            pcall(function() exports.op77_map3d:removeBlip(marker) end)
            wantedMarkers[player] = nil
        end
    end
end

RegisterNetEvent(channel .. "wantedPings", function(reports)
    if onDuty and type(reports) == "table" then updateWantedMarkers(reports) end
end)

CreateThread(function()
    while true do
        Wait(1000)
        if onDuty and next(wantedMarkers) and not opened and not Open77.input.isCaptured() then
            local nearby = Open77.players.nearby(65, {includeSelf = false, limit = 12})
            for _, candidate in ipairs(nearby or {}) do
                local id = tonumber(candidate.id or candidate.playerId)
                local p = candidate.position
                if id and wantedMarkers[id] and p then
                    local screen = Open77.camera.project({x = p.x, y = p.y, z = p.z + 1})
                    if screen and screen.onScreen then
                        local hit = Open77.camera.screenRaycast(screen.x, screen.y, 65, {self = true})
                        if hit and hit.hit and hit.target and tonumber(hit.target.playerId) == id then
                            TriggerServerEvent(channel .. "wantedSight", id)
                        end
                    end
                end
            end
        end
    end
end)

local activeEscort
local function escortHeading()
    local player = Open77.character.state()
    return player and player.yaw or false
end

RegisterNetEvent(channel .. "escortState", function(value)
    activeEscort = value == true and {cancelAfter = Open77.time.monotonic() + 0.75} or nil
    if not activeEscort then return end
    local escort = activeEscort
    CreateThread(function()
        local previous
        while activeEscort == escort do
            local heading = escortHeading()
            if type(heading) == "number" and (not previous or math.abs(heading - previous) >= 2) then
                TriggerServerEvent("open77_pedestrians:escortInput", heading, false)
                previous = heading
            end
            Wait(100)
        end
    end)
end)

RegisterKeyMapping("ncpd.escort.cancel_e", "End NCPD suspect escort", "E", function()
    if activeEscort and Open77.time.monotonic() >= activeEscort.cancelAfter then
        TriggerServerEvent("open77_pedestrians:escortInput", escortHeading(), true)
    end
end)

RegisterNetEvent(channel .. "duty", function(value)
    if value ~= true and activeEscort then
        TriggerServerEvent("open77_pedestrians:escortInput", escortHeading(), true)
    end
    onDuty = value == true
    if not onDuty then
        streetAccess = {}
        clearFirearmMarker()
        updateWantedMarkers({})
        close()
    end
end)
RegisterNetEvent(channel .. "streetAccess", function(npc, identified, wanted)
    if onDuty and type(npc) == "string" then streetAccess[npc] = {identified = identified, wanted = wanted} end
end)
RegisterNetEvent(channel .. "open", openMenu)
RegisterNetEvent(channel .. "record", showRecord)
RegisterNetEvent(channel .. "warrantList", function(payload)
    if opened and ready and onDuty and not dialogueNpc then
        page:send("ncpd:warrantList", payload)
    end
end)
RegisterNetEvent(channel .. "restrained", function()
    if not onDuty then return end
    CreateThread(function()
        local request = Open77.exports.call("open77_animations", "request", "examine", {loop = false})
        if request then request:await() end
    end)
end)
RegisterNetEvent(channel .. "dialogueReply", function(payload)
    if type(payload) ~= "table" then return end
    local inDialogue = opened and ready and payload.npc == dialogueNpc
    if inDialogue then
        local access = streetAccess[payload.npc]
        if type(payload.choices) == "table" and not (access and access.identified) then
            for index, choice in ipairs(payload.choices) do
                if choice == "warrant" then payload.choices[index] = "identify" end
            end
        end
        page:send("ncpd:dialogueReply", payload)
    end
    if onDuty and (inDialogue or payload.direct) and payload.callBackup then
            CreateThread(function()
                local request = Open77.exports.call("open77_animations", "request", "raisehand", {loop = false})
                if request then request:await() end
            end)
    end
end)
RegisterNetEvent(channel .. "reply", function(message)
    if opened and ready and type(message) == "string" then
        page:send("ncpd:reply", { message = message })
    end
end)

AddEventHandler("open77:pauseKey", function() if opened then close() end end)

local contextmenu = "open77_contextmenu"
local resource = GetCurrentResourceName()
local actions = {
    {"plateview", "Run plate", 30}, {"stop", "Request stop", 30},
    {"status", "Check stop status", 30}, {"release", "Release vehicle", 30},
    {"id", "Check driver ID", 5}, {"question", "Question driver", 5},
    {"inspect", "Inspect registration", 5}, {"exit", "Ask driver to step out", 5},
    {"fine", "Issue registration fine", 5},
    {"arrest", "Arrest driver", 5},
}

CreateThread(function()
    local targetId, nextReport
    while true do
        local id, street
        if onDuty and not opened and not Open77.input.isCaptured()
            and Open77.character.isArmed() and Open77.character.isAiming() then
            local hit = Open77.camera.screenRaycast(0.5, 0.5, 20, { self = true })
            local target = hit and hit.hit and hit.target
            if target and target.npcId then
                local bag = Open77.state.entity("npc", target.npcId)
                street = bag and bag:get("ncpdStreetPedestrian") == true
                if street or (bag and bag:get("ncpdTrafficDriver") == true) then
                    id = target.npcId
                end
            end
        end
        local now = Open77.time.monotonic()
        if id ~= targetId then
            targetId, nextReport = id, now + (street and 0.125 or 0.5)
        elseif id and now >= nextReport then
            local npcId = math.tointeger(tonumber(id))
            if npcId and npcId > 0 then TriggerServerEvent(channel .. "aimHold", tostring(npcId)) end
            nextReport = now + 0.75
        end
        Wait(onDuty and 125 or 350)
    end
end)

local function interactionDuty()
    local bag = Open77.state.localPlayer()
    local replicated = bag and bag:get("ewgcNcpdOnDuty")
    if type(replicated) == "boolean" then return replicated end
    return onDuty
end

local function canUseVehicleAction(context)
    local target = interactionDuty() and context and context.target
    if not target then return false end
    if target.vehicleId then return true end
    if not target.npcId then return false end
    local bag = Open77.state.entity("npc", target.npcId)
    return bag ~= nil and bag:get("ncpdTrafficDriver") == true
end

exports("canUseNcpdVehicleAction", canUseVehicleAction)

exports("runNcpdVehicleAction", function(context)
    if not canUseVehicleAction(context) then return false end
    local data = context.action and context.action.data
    if not data or type(data.action) ~= "string" then return false end
    local target = context.target
    local sent, reason
    if target.vehicleId then
        sent, reason = TriggerServerEvent(channel .. "vehicleRequest", data.action, tostring(target.vehicleId))
    else
        sent, reason = TriggerServerEvent(channel .. "vehicleRequest", data.action, tostring(target.npcId), "driver")
    end
    if not sent and data.action == "plateview" then
        openMenu({ message = "Plate request not sent: " .. tostring(reason or "connection unavailable") })
    end
    return sent == true
end)

local function nearPdSearchPoint()
    local intake = Open77.state.global:get("ewgcNcpdSearchPoint")
    local state = Open77.character.state()
    local point = state and state.position
    return type(intake) == "table" and point ~= nil
        and (point.x-intake.x)^2 + (point.y-intake.y)^2 + (point.z-intake.z)^2 <= 3^2
end

local function playerSearchTarget(context)
    if not interactionDuty() or not nearPdSearchPoint() then return end
    local target = context and context.target and math.tointeger(tonumber(context.target.playerId))
    if target and target > 0 and target ~= tonumber(Open77.players.localId()) then return target end
end

exports("canSearchNcpdPlayer", function(context) return playerSearchTarget(context) ~= nil end)
exports("searchNcpdPlayer", function(context)
    local target = playerSearchTarget(context)
    if not target then return false end
    return TriggerServerEvent(channel .. "searchPlayer", tostring(target))
end)

local function canUseStreetAction(context)
    local target = interactionDuty() and context and context.target
    if not target or not target.npcId then return false end
    local bag = Open77.state.entity("npc", target.npcId)
    if not bag or bag:get("ncpdStreetPedestrian") ~= true then return false end
    local data = context.action and context.action.data
    local custodyOfficer = tonumber(bag:get("ncpdCustodyOfficer"))
    local mine = custodyOfficer and custodyOfficer == tonumber(Open77.players.localId())
    if data and data.action == "searchContraband" then
        return mine and nearPdSearchPoint() and bag:get("ncpdStreetArrested") == true and bag:get("ncpdStreetSearched") ~= true
            and bag:get("ncpdCustodyInVehicle") ~= true
    end
    if data and data.action == "bookPrison" then
        if bag:get("ncpdStreetSearched") ~= true or bag:get("ncpdStreetActiveWarrant") ~= true then return false end
        if not mine or bag:get("ncpdStreetArrested") ~= true or bag:get("ncpdCustodyInVehicle") == true then return false end
        local intake = Open77.state.global:get("ewgcNcpdPrisonIntake")
        local state = Open77.character.state()
        local point = state and state.position
        return type(intake) == "table" and point ~= nil
            and (point.x-intake.x)^2 + (point.y-intake.y)^2 + (point.z-intake.z)^2 <= 5^2
    end
    if data and data.action == "placeVehicle" then return mine and bag:get("ncpdCustodyInVehicle") ~= true end
    if data and data.action == "removeVehicle" then return mine and bag:get("ncpdCustodyInVehicle") == true end
    if data and bag:get("ncpdCustodyInVehicle") == true then return false end
    if data and bag:get("ncpdStreetHoldOnly") == true then
        local action = data.action
        local access = streetAccess[tostring(math.tointeger(tonumber(target.npcId)))]
        if action == "engage" then return custodyOfficer == nil end
        if not mine then return false end
        if action == "release" or action == "identify" then return true end
        if action == "lookup" then return access and access.identified == true end
        if action == "cuff" or action == "menuArrest" then
            if not access or not access.identified or not access.wanted then return false end
            if action == "cuff" then return bag:get("ncpdStreetCuffed") ~= true end
            return bag:get("ncpdStreetArrested") ~= true
        end
        if action ~= "startEscort" and action ~= "stopEscort" then return false end
    end
    if data and (data.action == "startEscort" or data.action == "stopEscort" or data.action == "releaseCustody") then
        if not mine then return false end
        local escorting = bag:get("ncpdEscorting") == true
        return data.action == "releaseCustody" or (data.action == "stopEscort" and escorting)
            or (data.action == "startEscort" and not escorting)
    end
    if data and (data.action == "lookup" or data.action == "menuArrest" or data.action == "cuff") then
        local id = math.tointeger(tonumber(target.npcId))
        local access = id and streetAccess[tostring(id)]
        if not access or not access.identified then return false end
        return data.action == "lookup" or (not custodyOfficer and access.wanted == true and bag:get("ncpdStreetWanted") == true)
    end
    if data and data.action == "tackle" then
        return bag:get("ncpdFleeing") == true and bag:get("ncpdStreetWanted") == true
    end
    return not data or data.action ~= "release" or bag:get("ncpdHandsUp") == true
end

exports("canUseNcpdStreetAction", canUseStreetAction)

exports("runNcpdStreetAction", function(context)
    if not canUseStreetAction(context) then return false end
    local data = context.action and context.action.data
    if not data or (data.action ~= "identify" and data.action ~= "question" and data.action ~= "destination"
        and data.action ~= "reason" and data.action ~= "warrant" and data.action ~= "arrest"
        and data.action ~= "engage" and data.action ~= "release" and data.action ~= "tackle"
        and data.action ~= "lookup" and data.action ~= "menuArrest" and data.action ~= "cuff"
        and data.action ~= "startEscort" and data.action ~= "stopEscort" and data.action ~= "releaseCustody"
        and data.action ~= "placeVehicle" and data.action ~= "removeVehicle" and data.action ~= "bookPrison" and data.action ~= "searchContraband") then return false end
    if data.action == "question" then
        local npc = tostring(context.target.npcId)
        CreateThread(function()
            Wait(0)
            openMenu({message = "Street questioning", dialogueNpc = npc})
        end)
        return true
    end
    local npcId = math.tointeger(tonumber(context.target.npcId))
    if not npcId or npcId < 1 then return false end
    local sent = TriggerServerEvent(channel .. "streetRequest", data.action, tostring(npcId))
    return sent == true
end)

local checkingScannerTarget = false
RegisterKeyMapping("ncpd.menu", "Open NCPD interaction menu", "F5", function()
    if creatorOpen then return end
    if opened then close(); return end
    if checkingScannerTarget or Open77.time.monotonic() < reopenAfter then return end
    checkingScannerTarget = true
    CreateThread(function()
        local request = Open77.exports.call("open77_quickhack", "getLockedTarget")
        local target = request and request:await()
        local id = type(target) == "table" and math.tointeger(tonumber(target.id))
        local context = id and id > 0 and {target = {
            npcId = target.kind == "npc" and id or nil,
            vehicleId = target.kind == "vehicle" and id or nil,
        }}
        local street = canUseStreetAction(context)
        local vehicle = not street and canUseVehicleAction(context)
        if street or vehicle then
            local closeScanner = Open77.exports.call("open77_quickhack", "close")
            if closeScanner then closeScanner:await() end
        end
        checkingScannerTarget = false
        if creatorOpen or opened then return end
        if street and onDuty then
            openMenu({message = "Street questioning", dialogueNpc = tostring(id)})
        elseif vehicle and onDuty then
            TriggerServerEvent(channel .. "vehicleRequest", "plateview", tostring(id),
                target.kind == "npc" and "driver" or nil)
        else
            TriggerServerEvent("open77:command:execute", "ncpd", "menu")
        end
    end)
end)

AddEventHandler("onClientResourceStart", function(name)
    if name ~= resource and name ~= contextmenu then return end
    local street = {
        {"engage", "Stop pedestrian"}, {"identify", "Request pedestrian ID"},
        {"lookup", "Run warrant check"}, {"menuArrest", "Place under arrest"},
        {"cuff", "Handcuff suspect"}, {"startEscort", "Escort suspect"},
        {"stopEscort", "Stop escort"}, {"releaseCustody", "Remove handcuffs"},
        {"placeVehicle", "Place in vehicle"}, {"removeVehicle", "Remove from vehicle"},
        {"searchContraband", "Search for contraband"}, {"bookPrison", "Book into prison"},
        {"question", "Question pedestrian"}, {"release", "Sorry, sir, you're free to go."},
        {"tackle", "Restrain fleeing suspect"},
    }
    for first = 1, #street, 4 do
        local entries = {}
        for index = first, math.min(first + 3, #street) do
            local action = street[index]
            entries[#entries + 1] = {
                id = "ncpd_street_" .. action[1], label = "NCPD: " .. action[2], group = "NCPD",
                icon = "person", distance = (action[1] == "tackle" or action[1] == "cuff") and 3 or 5, networked = true, order = index, danger = action[1] == "tackle" or action[1] == "menuArrest",
                data = {action = action[1]}, canInteract = "canUseNcpdStreetAction", onSelect = "runNcpdStreetAction",
            }
        end
        local pending, reason = Open77.exports.call(contextmenu, "registerNpcs", entries)
        if pending then
            local registered
            registered, reason = pending:await()
            if registered then reason = nil end
        end
        if reason then Open77.log.warn("NCPD street actions registration failed: " .. tostring(reason)) end
    end
    local playerAction, playerReason = Open77.exports.call(contextmenu, "registerPlayers", {
        id="ncpd_search_player", label="NCPD: Search for contraband", group="NCPD", icon="person",
        distance=2, networked=true, canInteract="canSearchNcpdPlayer", onSelect="searchNcpdPlayer",
    })
    if playerAction then
        local token
        token, playerReason = playerAction:await()
        if token then playerReason = nil end
    end
    if playerReason then Open77.log.warn("NCPD player search registration failed: " .. tostring(playerReason)) end
    for _, selector in ipairs({"vehicle", "npc"}) do
        for first = 1, #actions, 4 do
            local entries = {}
            for index = first, math.min(first + 3, #actions) do
                local id, label, distance = table.unpack(actions[index])
                entries[#entries + 1] = {
                    id = "ncpd_" .. selector .. "_" .. id,
                    label = "NCPD: " .. (selector == "npc" and id == "plateview" and "Run registration" or label), group = "NCPD",
                    icon = "vehicle", distance = distance, networked = true, order = index,
                    danger = id == "fine" or id == "arrest", data = { action = id },
                    canInteract = "canUseNcpdVehicleAction", onSelect = "runNcpdVehicleAction",
                }
            end
            local method = selector == "vehicle" and "registerVehicles" or "registerNpcs"
            local pending, reason = Open77.exports.call(contextmenu, method, entries)
            if pending then
                local tokens
                tokens, reason = pending:await()
                if tokens then reason = nil end
            end
            if reason then Open77.log.warn("NCPD context menu registration failed: " .. tostring(reason)) end
        end
    end
end)
