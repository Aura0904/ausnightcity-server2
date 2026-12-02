local prefix = "ewgc_ncpd_precincts:"
local prompts = {}
local latest, applying

local function call(name, ...)
    local pending, reason = Open77.exports.call("open77_interactions", name, ...)
    if not pending then return nil, reason end
    return pending:await()
end

RegisterNetEvent(prefix .. "points", function(points)
    if type(points) ~= "table" then return end
    latest = points
    if applying then return end
    applying = true
    CreateThread(function()
        local snapshot
        repeat
            snapshot = latest
            for id in pairs(prompts) do
                call("remove", id)
                prompts[id] = nil
            end
            for id, pair in pairs(snapshot) do
                local label = id:gsub("[_%-]", " "):gsub("(%a)([%w]*)", function(a,b) return a:upper() .. b end)
                for _, side in ipairs({"outside", "inside"}) do
                    local prompt = id .. ":" .. side
                    local created, reason = call("create", {
                        id = prompt, position = pair[side], distance = 2.25, markerDistance = 8,
                        label = (side == "outside" and "Enter " or "Exit ") .. label .. " Precinct",
                        key = "E", event = prefix .. "use", data = {id = id, side = side},
                    })
                    if created then prompts[prompt] = true
                    else print("[NCPD precincts] Prompt unavailable: " .. tostring(reason)) end
                end
            end
        until latest == snapshot
        applying = false
    end)
end)

AddEventHandler(prefix .. "use", function(payload)
    local data = type(payload) == "table" and (payload.interactionData or payload.data)
    if type(data) == "table" and prompts[tostring(data.id) .. ":" .. tostring(data.side)] then
        TriggerServerEvent(prefix .. "travel", data.id, data.side)
    end
end)

local doorPromptDistance = 2.5
local doors, doorDisplays = nil, {}
local nativeDoorLocks = {}
local onDuty, applyingDoors, doorDisplayDirty = false, false, false

local function doorLocked(id, door)
    if nativeDoorLocks[id] ~= nil then return nativeDoorLocks[id] end
    return door.locked
end

local function removeDoorDisplay(display)
    if display.handle then call("remove", display.handle) end
    if display.anchor then Open77.anchors.remove(display.anchor) end
end

local function refreshDoorDisplays()
    doorDisplayDirty = true
    if applyingDoors or not doors then return end
    applyingDoors = true
    CreateThread(function()
        repeat
            doorDisplayDirty = false
            local snapshot, officer = doors, onDuty
            for id, display in pairs(doorDisplays) do
                local door = snapshot[id]
                if not door or display.locked ~= doorLocked(id, door) or display.officer ~= officer or display.handlePoint ~= door.handle then
                    removeDoorDisplay(display)
                    doorDisplays[id] = nil
                end
            end
            for id, door in pairs(snapshot) do
                if not doorDisplays[id] then
                    local position = door.handle or {x = door.position.x, y = door.position.y, z = door.position.z + 0.9}
                    local locked = doorLocked(id, door)
                    local status = locked and "Locked" or "Unlocked"
                    local color = locked and "#FF5064" or "#45DCA6"
                    local display = {locked = locked, officer = officer, handlePoint = door.handle}
                    if officer then
                        local result = call("create", {
                            id = "pddoor." .. id,
                            position = position,
                            distance = doorPromptDistance, markerDistance = doorPromptDistance, priority = 20,
                            label = status, description = locked and "Unlock door" or "Lock door",
                            color = color, key = "L", event = prefix .. "useDoorLock", data = {id = id},
                        })
                        if type(result) == "table" and result.ok then display.handle = result.handle end
                    elseif Open77.anchors then
                        display.anchor = Open77.anchors.create({
                            position = position, tag = "pddoor." .. id, render = "card", maxDistance = doorPromptDistance,
                            presentation = {label = status, accent = color, color = "#F0F4F8"},
                        })
                    end
                    if display.handle or display.anchor then doorDisplays[id] = display end
                end
            end
        until not doorDisplayDirty
        applyingDoors = false
    end)
end

local function updateNativeDoorLock(id, state)
    local locked = state and state.locked
    if nativeDoorLocks[id] == locked then return end
    nativeDoorLocks[id] = locked
    if doors and doors[id] then refreshDoorDisplays() end
end

AddEventHandler("open77:doors:streamedIn", updateNativeDoorLock)
AddEventHandler("open77:doors:updated", updateNativeDoorLock)
AddEventHandler("open77:doors:streamedOut", updateNativeDoorLock)

exports("canOpenPoliceDoor", function(id)
    if GetInvokingResource() ~= "ewgc_scanner" then return false end
    local bag = Open77.state.localPlayer()
    local duty = bag and bag:get("ewgcNcpdOnDuty")
    if type(duty) ~= "boolean" then duty = onDuty end
    return duty == true and doors ~= nil and doors[id] ~= nil
end)

RegisterNetEvent(prefix .. "pickDoorHandle", function()
    local door = Open77.doors.aimed()
    local ray = Open77.camera.screenRaycast(0.5, 0.5, 4.0, {self=true})
    if door and ray and ray.hit == true and ray.position then
        TriggerServerEvent(prefix .. "saveDoorHandle", door.id, ray.position)
    else
        print("[NCPD precincts] Aim at the registered door handle and run /pdhandle again.")
    end
end)

RegisterNetEvent(prefix .. "doors", function(snapshot)
    if type(snapshot) ~= "table" then return end
    doors = snapshot
    refreshDoorDisplays()
end)

local computerPosition, wardrobePosition, garagePosition, returnBayPosition
local stationHandles = {}
local computerAllowed, computerDirty, updatingComputer = false, false, false

local function refreshComputer()
    computerDirty = true
    if updatingComputer then return end
    updatingComputer = true
    CreateThread(function()
        repeat
            computerDirty = false
            local wasOnDuty = onDuty
            local stations = {
                {id = "ncpd.duty-computer", point = computerPosition,
                    label = wasOnDuty and "Duty officer · Sign off" or "Duty officer · Sign on", dutyOfficer = true},
                {id = "ncpd.uniform-wardrobe", point = wardrobePosition,
                    label = "Choose NCPD uniform", uniform = true},
                {id = "ncpd.vehicle-garage", point = garagePosition, label = "NCPD vehicle garage", garage = true},
                {id = "ncpd.vehicle-return", point = returnBayPosition, label = "Return NCPD vehicle", returnAtBay = true},
            }
            for _, handle in ipairs(stationHandles) do call("remove", handle) end
            stationHandles = {}
            for _, station in ipairs(stations) do
                local point = station.point
                if point and (station.dutyOfficer or computerAllowed and wasOnDuty) then
                    local result = call("create", {
                        id = station.id, position = {x = point.x, y = point.y, z = point.z + (station.returnAtBay and 1.2 or 1.6)},
                        distance = station.returnAtBay and 3.5 or 2,
                        markerDistance = station.returnAtBay and 3.5 or 2, priority = 25,
                        requireLookAt = false, key = "E", event = prefix .. "activateDutyComputer",
                        label = station.label, data = {onDuty = wasOnDuty, dutyOfficer = station.dutyOfficer == true, uniform = station.uniform == true, garage = station.garage == true, returnAtBay = station.returnAtBay == true},
                    })
                    if type(result) == "table" and result.ok then
                        stationHandles[#stationHandles + 1] = result.handle
                    end
                end
            end
        until not computerDirty
        updatingComputer = false
    end)
end

RegisterNetEvent(prefix .. "dutyComputer", function(point, wardrobe)
    computerPosition = type(point) == "table" and point or nil
    wardrobePosition = type(wardrobe) == "table" and wardrobe or nil
    refreshComputer()
end)

RegisterNetEvent(prefix .. "returnBayPrompt", function(point)
    returnBayPosition = type(point) == "table" and point or nil
    refreshComputer()
end)

local garageBayOutline
local drawingGarageBay = false
local garageBayDrawKey = "ewgc:ncpd:vehicle-bay"

local function refreshGarageBayOutline()
    if not onDuty or not garageBayOutline then
        Open77.debugDraw.clear(garageBayDrawKey)
        return
    end
    if drawingGarageBay then return end
    drawingGarageBay = true
    CreateThread(function()
        while onDuty and garageBayOutline do
            Open77.debugDraw.set(garageBayDrawKey, garageBayOutline)
            Wait(250)
        end
        drawingGarageBay = false
        Open77.debugDraw.clear(garageBayDrawKey)
    end)
end

RegisterNetEvent(prefix .. "garagePoint", function(point, bays)
    garagePosition = type(point) == "table" and point or nil
    garageBayOutline = nil
    local lines = {}
    for _, entry in ipairs(bays or {}) do
        local bay = entry.point
        local yaw = math.rad(bay.heading or 0)
        local cos, sin = math.cos(yaw), math.sin(yaw)
        local corners = {}
        for index, offset in ipairs({{-1.75, -3.25}, {1.75, -3.25}, {1.75, 3.25}, {-1.75, 3.25}}) do
            local x, y = offset[1], offset[2]
            corners[index] = {x = bay.x + x * cos - y * sin,
                y = bay.y + x * sin + y * cos, z = bay.z + 0.08}
        end

        for index, corner in ipairs(corners) do
            lines[#lines + 1] = {a = corner, b = corners[index % #corners + 1], color = "#61D6ECFF"}
        end
    end
    if #lines > 0 then
        garageBayOutline = {lines = lines, triangles = {}, maxDistance = 35, ttl = 0.5}
    end
    refreshGarageBayOutline()
    refreshComputer()
end)

local garageOptions
local uniformPage
local uniformMenuOpen = false

local wardrobeBaseline
local policeBaseLayers = {
    Head = "OutfitSlots.Head", Face = "OutfitSlots.Mask",
    InnerChest = "OutfitSlots.TorsoInner", OuterChest = "OutfitSlots.TorsoOuter",
    Legs = "OutfitSlots.LegsMiddle", Feet = "OutfitSlots.Feet", Outfit = "OutfitSlots.BodyMiddle",
    UnderwearTop = "OutfitSlots.TorsoUnder", UnderwearBottom = "OutfitSlots.LegsInner",
}

local function wardrobeRows()
    local rows = {}
    for _, category in ipairs(NcpdWardrobe) do
        local current = wardrobeBaseline[category.slot]
        local info = current and Open77.equipment.info(current)
        local currentChoice = not current and "empty" or nil
        local currentLabel = type(info) == "table" and (info.displayName or info.label or info.name)
        local options = {}
        for key, entry in pairs(category.items) do
            options[#options + 1] = {id = key, label = entry.label}
            if current == entry.record then currentLabel, currentChoice = entry.label, key end
        end
        table.sort(options, function(a, b) return a.label < b.label end)
        rows[#rows + 1] = {slot = category.slot, label = category.label, options = options,
            currentChoice = currentChoice, current = currentLabel or (current and tostring(current) or "Empty")}
    end
    return rows
end

local function menuVisibility()
    return {visible = uniformMenuOpen, garage = garageOptions,
        wardrobe = uniformMenuOpen and not garageOptions and wardrobeRows() or nil}
end

local previewOwners = {"open77_appearance", "open77_equipment", "open77_wardrobe"}
local previewLeases = {}
local previewRequest, previewBusy, previewCamera

local function previewLease(owner, action)
    local pending, reason = Open77.exports.call(owner, action)
    if not pending then return nil, reason end
    return pending:await()
end

local function releasePreviewCamera()
    if not previewCamera then return end
    local camera = previewCamera
    previewCamera = nil
    local ok, state = pcall(Open77.camera.cameras)
    if ok and state and state.activeCamera == camera then
        pcall(Open77.camera.deactivate, {blendMs = 140})
    end
    pcall(Open77.camera.destroy, camera)
end

local function clearUniformCamera(x, y, target)
    -- Check the view and a margin around the lens, including behind it.
    for _, offset in ipairs({{0, 0}, {-0.28, 0}, {0.28, 0}, {0, -0.28}, {0, 0.28}}) do
        local endpoint = Open77.character.offsetToWorld(vector3(x + offset[1], y + 0.28, 1.2 + offset[2]))
        if not endpoint then return false end
        local hit = Open77.world.raycast(target, endpoint, {static = true, dynamic = false})
        if not hit or hit.hit ~= false then return false end
    end
    return true
end

local function frameUniformPreview()
    if previewCamera then return true end
    local state = Open77.camera.cameras()
    if state and state.activeCamera and state.activeCamera ~= 0 then return false, "Close the other camera preview first." end

    local target, targetError = Open77.character.offsetToWorld(vector3(0, 0, 0.92))
    if not target then return false, "Camera target unavailable: " .. tostring(targetError or "character not ready") end
    local position
    for _, distance in ipairs({2.45, 2.05, 1.7}) do
        for _, side in ipairs({0, -0.8, 0.8, -1.4, 1.4}) do
            if clearUniformCamera(side, distance, target) then
                position = Open77.character.offsetToWorld(vector3(side, distance, 1.2))
                if position then break end
            end
        end
        if position then break end
    end
    if not position then return false, "Move away from the wall and reopen the wardrobe to see your character." end
    local reason
    previewCamera, reason = Open77.camera.create({
        position = position, lookAt = target, fov = 54, thirdPersonBody = true,
    })
    if not previewCamera then return false, "Camera creation failed: " .. tostring(reason or "no camera returned") end
    local active, activationError = Open77.camera.activate(previewCamera, {blendMs = 0})
    if not active then return false, "Camera activation failed: " .. tostring(activationError or "no active camera") end
    return true
end

local function releaseUniformPreview()
    releasePreviewCamera()
    for index = #previewLeases, 1, -1 do
        pcall(previewLease, previewLeases[index], "endPreview")
        previewLeases[index] = nil
    end
end

local function applyUniformPreview(request)
    local character = Open77.character.state()
    if not character or character.alive ~= true or (character.vehicle and character.vehicle.mounted) then
        return false
    end
    for index = #previewLeases + 1, #previewOwners do
        local owner = previewOwners[index]
        local acquired, reason = previewLease(owner, "beginPreview")
        if not acquired then return false, owner .. ": " .. tostring(reason or "preview not ready") end
        previewLeases[index] = owner
        if previewRequest ~= request or not uniformMenuOpen then return false end
    end
    local wardrobeActive, wardrobeError = Open77.wardrobe.activate(false)
    if not wardrobeActive then return false, "Wardrobe preview failed: " .. tostring(wardrobeError or "not ready") end
    local slots = {}
    for _, category in ipairs(NcpdWardrobe) do
        local slot = category.slot
        slots[slot] = request.slots[slot]
        if slots[slot] == nil then slots[slot] = request.baseline[slot] or false end
    end
    local accessory = slots.LegAccessory
    slots.LegAccessory = nil
    local dressed, equipmentError = Open77.equipment.apply(slots, {allowRestricted = true})
    if not dressed then return false, "Uniform preview failed: " .. tostring(equipmentError or "not ready") end
    if Open77.layers and Open77.layers.apply then
        local layers = {}
        if accessory then
            layers["OutfitSlots.LegsOuter"] = accessory
            for base, layer in pairs(policeBaseLayers) do
                local record = slots[base]
                if record == nil then record = request.baseline[base] end
                if record then layers[layer] = record end
            end
        end
        local applied, reason = Open77.layers.apply({active = not not accessory, slots = layers}, {replace = true})
        if not applied and accessory then return false, "Accessory preview failed: " .. tostring(reason) end
    end
    return frameUniformPreview()
end

local function setUniformPreview(slots)
    previewRequest = slots and {slots = slots, baseline = wardrobeBaseline} or nil
    if previewBusy then return end
    previewBusy = true
    CreateThread(function()
        local request
        repeat
            request = previewRequest
            if request and uniformMenuOpen then
                local called, applied, reason = pcall(applyUniformPreview, request)
                if not called or not applied then releaseUniformPreview() end
                if request == previewRequest and uniformMenuOpen then
                    local failure = not called and tostring(applied) or reason
                    uniformPage:send("uniform:previewResult", {ok = called and applied == true, reason = failure})
                end
            else
                releaseUniformPreview()
            end
        until request == previewRequest
        previewBusy = false
    end)
end

local function closeUniformMenu()
    if garageOptions then
        TriggerServerEvent(prefix .. "garageRequest", "cancelPreview")
        releasePreviewCamera()
    end
    uniformMenuOpen = false
    garageOptions = nil
    if previewRequest or previewBusy or #previewLeases > 0 then setUniformPreview(nil) end
    if not uniformPage then return end
    uniformPage:setFocus(false, false)
    uniformPage:send("uniform:visibility", {visible = false})
end

local function openUniformMenu(options)
    if uniformMenuOpen or previewBusy then return end
    if not uniformPage then
        uniformPage = WebUI.create({
            entry = "web/index.html", layer = "menu", width = 1920, height = 1080,
            zIndex = 724, transparent = true, visible = true,
        })
        if not uniformPage then return end
        uniformPage:on("uniform:ready", function()
            uniformPage:send("uniform:visibility", menuVisibility())
        end)
        uniformPage:on("uniform:close", closeUniformMenu)
        uniformPage:on("garage:select", function(data)
            if not uniformMenuOpen or not garageOptions or not onDuty or type(data) ~= "table" then return end
            if data.action ~= "spawn" and data.action ~= "return" and data.action ~= "preview" and data.action ~= "open" then return end
            TriggerServerEvent(prefix .. "garageRequest", data.action, data.model or "", data.bay or 0)
            if data.action == "spawn" or data.action == "return" then closeUniformMenu() end
        end)
        uniformPage:on("uniform:preview", function(data)
            if not uniformMenuOpen or garageOptions or not onDuty or type(data) ~= "table" then return end
            local slots = NcpdWardrobe.resolve(data.choices)
            if slots or (type(data.choices) == "table" and next(data.choices) == nil) then
                setUniformPreview(slots or {})
            end
        end)
        uniformPage:on("uniform:savePreset", function(data)
            if not uniformMenuOpen or garageOptions or not onDuty or type(data) ~= "table" then return end
            TriggerServerEvent(prefix .. "wardrobePresets", data.name, data.choices)
        end)
        uniformPage:on("uniform:select", function(data)
            if not uniformMenuOpen or garageOptions or not onDuty or type(data) ~= "table" then return end
            if not NcpdWardrobe.resolve(data.choices) then return end
            TriggerServerEvent(prefix .. "equipWardrobeSlots", data.choices)
        end)
    end
    if uniformPage:setFocus(true, true) ~= true then return end
    garageOptions = options
    wardrobeBaseline = not options and (Open77.equipment.registry() or {}) or nil
    if wardrobeBaseline and Open77.layers and Open77.layers.get then
        local layers = Open77.layers.get()
        local record = layers and layers.active and layers.slots and layers.slots["OutfitSlots.LegsOuter"]
        if type(record) == "string" and record:match("^Items%.ash_ncpd_acc_0[1-6]$") then
            wardrobeBaseline.LegAccessory = record
        end
    end
    uniformMenuOpen = true
    uniformPage:send("uniform:visibility", menuVisibility())
    if not options then
        setUniformPreview({})
        TriggerServerEvent(prefix .. "wardrobePresets")
    end
end

RegisterNetEvent(prefix .. "wardrobePresets", function(presets, message)
    if not uniformMenuOpen or garageOptions then return end
    uniformPage:send("uniform:presets", {presets = presets, message = message})
end)

RegisterNetEvent(prefix .. "wardrobeEquipResult", function(ok, reason)
    if not uniformMenuOpen or garageOptions then return end
    if ok then
        closeUniformMenu()
    else
        uniformPage:send("uniform:previewResult", {ok = false, reason = reason or "Could not equip those slots."})
    end
end)

RegisterNetEvent(prefix .. "garagePreview", function(bay)
    if not uniformMenuOpen or not garageOptions or not onDuty then return end
    if type(bay) ~= "table" or not garagePosition then
        releasePreviewCamera()
        return
    end
    if previewCamera then return end
    local state = Open77.camera.cameras()
    if state and state.activeCamera and state.activeCamera ~= 0 then return end
    local dx, dy = garagePosition.x - bay.x, garagePosition.y - bay.y
    local distance = math.sqrt(dx * dx + dy * dy)
    if distance < 0.1 then return end
    local scale = math.min(distance, 6.5) / distance
    previewCamera = Open77.camera.create({
        position = {x = bay.x + dx * scale, y = bay.y + dy * scale, z = bay.z + 2.5},
        lookAt = {x = bay.x, y = bay.y, z = bay.z + 0.8},
        fov = 58,
    })
    if previewCamera and not Open77.camera.activate(previewCamera, {blendMs = 180}) then releasePreviewCamera() end
end)

RegisterNetEvent(prefix .. "garageMenu", function(options)
    if not onDuty or type(options) ~= "table" then return end
    if uniformMenuOpen and garageOptions then
        garageOptions = options
        uniformPage:send("uniform:visibility", menuVisibility())
    else
        openUniformMenu(options)
    end
end)

AddEventHandler("open77:pauseKey", closeUniformMenu)

AddEventHandler(prefix .. "activateDutyComputer", function(payload)
    local data = type(payload) == "table" and (payload.interactionData or payload.data)
    if type(data) == "table" and (computerAllowed or data.dutyOfficer) and data.onDuty == onDuty then
        if data.returnAtBay then
            if onDuty then TriggerServerEvent(prefix .. "garageRequest", "returnAtBay") end
        elseif data.garage then
            if onDuty then TriggerServerEvent(prefix .. "garageRequest", "open") end
        elseif data.uniform then
            if onDuty then openUniformMenu() end
        else
            TriggerServerEvent(prefix .. "useDutyComputer", onDuty)
        end
    end
end)

RegisterNetEvent(prefix .. "doorDuty", function(value, allowed)
    onDuty = value == true
    refreshGarageBayOutline()
    computerAllowed = allowed == true
    if not onDuty then closeUniformMenu() end
    refreshComputer()
    refreshDoorDisplays()
end)

AddEventHandler(prefix .. "useDoorLock", function(payload)
    local data = type(payload) == "table" and (payload.interactionData or payload.data)
    local display = type(data) == "table" and doorDisplays[data.id]
    if onDuty and display and display.handle then
        TriggerServerEvent(prefix .. "toggleDoor", data.id)
    end
end)

local pdMarkerPosition, nativePdMarker, cityPdMarker
local pdMarkerLabel = "The Glen NCPD"

local function clearPdMarker()
    if nativePdMarker then Open77.blips.remove(nativePdMarker); nativePdMarker = nil end
    if cityPdMarker then
        pcall(function() exports.op77_map3d:removeBlip(cityPdMarker) end)
        cityPdMarker = nil
    end
end

local function drawPdMarker()
    if not pdMarkerPosition then return end
    if not nativePdMarker then
        nativePdMarker = Open77.blips.create({
            position = pdMarkerPosition, title = pdMarkerLabel,
            color = "#61D6EC", routable = true,
        })
    end
    if not cityPdMarker then
        local ok, id = pcall(function()
            return exports.op77_map3d:addBlip({
                id = "ewgc-glen-ncpd", position = pdMarkerPosition, label = pdMarkerLabel,
                color = "#61D6EC", map = true, minimap = true, routable = true,
            })
        end)
        if ok then cityPdMarker = id end
    end
end

RegisterNetEvent(prefix .. "mapMarker", function(point)
    clearPdMarker()
    pdMarkerPosition = type(point) == "table" and point or nil
    drawPdMarker()
end)

AddEventHandler("open77:worldReady", drawPdMarker)
AddEventHandler("op77_map3d:ready", function()
    cityPdMarker = nil
    drawPdMarker()
end)

local function scannerDutyOfficer(context)
    local id = context and context.target and context.target.npcId
    local action = context and context.action and context.action.data
    if not id or not action or type(action.onDuty) ~= "boolean" or action.onDuty == onDuty then return end
    local bag = Open77.state.entity("npc", id)
    if bag and bag:get("ewgcNcpdDutyOfficer") == true then return id end
end

exports("canUseScannerDutyOfficer", function(context)
    return scannerDutyOfficer(context) ~= nil
end)
exports("useScannerDutyOfficer", function(context)
    local id = scannerDutyOfficer(context)
    if not id then return false end
    return TriggerServerEvent(prefix .. "useDutyOfficer", tostring(id), context.action.data.onDuty)
end)

local function registerScannerDutyOfficer()
    local actions = {
        {id="duty_officer_sign_on", label="NCPD: Sign on duty", icon="person", distance=3,
            data={onDuty=true}, canInteract="canUseScannerDutyOfficer", onSelect="useScannerDutyOfficer"},
        {id="duty_officer_sign_off", label="NCPD: Sign off duty", icon="person", distance=3,
            data={onDuty=false}, canInteract="canUseScannerDutyOfficer", onSelect="useScannerDutyOfficer"},
    }
    local request, reason = Open77.exports.call("open77_contextmenu", "registerNpcs", actions)
    local registered
    if request then registered, reason = request:await() end
    if not registered then print("[NCPD precincts] Duty officer interaction unavailable: " .. tostring(reason)) end
end

AddEventHandler("onClientResourceStart", function(name)
    if name ~= GetCurrentResourceName() and name ~= "open77_contextmenu" then return end
    CreateThread(registerScannerDutyOfficer)
    if name ~= GetCurrentResourceName() then return end
    CreateThread(function()
        for _ = 1, 10 do
            if latest and doors then return end
            TriggerServerEvent(prefix .. "sync")
            Wait(1500)
        end
    end)
end)
AddEventHandler("onClientResourceStop", function(name)
    if name ~= GetCurrentResourceName() then return end
    closeUniformMenu()
    releasePreviewCamera()
    Open77.debugDraw.clear(garageBayDrawKey)
    clearPdMarker()
end)
