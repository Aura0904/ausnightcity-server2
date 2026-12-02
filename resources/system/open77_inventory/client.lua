local slots = {
    {"Head", "Head"}, {"Face", "Face"}, {"OuterChest", "Outer torso"},
    {"InnerChest", "Inner torso"}, {"Legs", "Legs"}, {"Feet", "Feet"}, {"Outfit", "Uniforms"},
}
local page
local opened, ready = false, false
local closedAt = -1
local weapons, gadgets = {}, {}
local weaponRequest, gadgetRequest
local weaponsReady, gadgetsReady = false, false
local equipmentAvailable = false
local implantRequest = 0

local function itemName(record, info)
    local display = info and (info.displayName or info.name or info.label)
    if type(display) == "string" and display ~= "" and not display:match("^LocKey") then return display end
    return tostring(record):gsub("^Items%.", ""):gsub("^Preset_", ""):gsub("_", " ")
        :gsub("(%l)(%u)", "%1 %2")
end

local function render()
    if not opened or not ready then return end
    local registry = Open77.equipment.registry()
    equipmentAvailable = type(registry) == "table"
    local clothing = {}
    for index, slot in ipairs(slots) do
        local record = equipmentAvailable and registry[slot[1]]
        local row = { slot = slot[2] }
        if record then
            row.name = itemName(record, Open77.equipment.info(record))
            row.record = tostring(record)
        end
        clothing[index] = row
    end
    local equipment = {
        {slot = "Handgun", name = weapons[1] and weapons[1].name, record = weapons[1] and weapons[1].record},
        {slot = "Assault rifle / SMG", name = weapons[2] and weapons[2].name, record = weapons[2] and weapons[2].record},
    }
    for slot = 3, 6 do
        local item = weapons[slot]
        if item then
            equipment[#equipment + 1] = {slot = "Slot " .. slot, name = item.name, record = item.record}
        end
    end
    local quickItems = {{slot = "Equipment"}}
    for index = 1, 12 do
        if gadgets[index] and gadgets[index].active then
            quickItems[1] = gadgets[index]
            break
        end
    end
    local backpack = {}
    local function addCarried(rows, category)
        for _, row in ipairs(rows) do
            if row.record then
                backpack[#backpack + 1] = {
                    slot = row.slot, name = row.name, record = row.record, category = category,
                    quantity = row.quantity, equipped = true,
                }
            end
        end
    end
    addCarried(equipment, "weapons")
    addCarried(clothing, "clothing")
    for index = 1, 12 do
        local gadget = gadgets[index]
        if gadget then
            backpack[#backpack + 1] = {
                slot = gadget.slot, name = gadget.name, record = gadget.record, category = "gadgets",
                quantity = gadget.quantity, equipped = gadget.active,
            }
        end
    end
    page:send("inventory:data", {
        backpack = backpack, backpackAvailable = equipmentAvailable or weaponsReady or gadgetsReady,
        clothing = clothing, weapons = equipment, gadgets = quickItems,
        equipmentAvailable = equipmentAvailable, weaponsAvailable = weaponsReady, gadgetsAvailable = gadgetsReady,
    })
end

local preview
local returningCamera, pendingFrame

local function endPreview()
    pendingFrame = nil
    local state = preview
    if not state then return end
    preview = nil
    local ok, view = pcall(Open77.camera.cameras)
    if state.camera then
        if ok and view and view.activeCamera == state.camera then
            local called, released = pcall(Open77.camera.deactivate, {blendMs = 240})
            if called and released then
                returningCamera = state.camera
                CreateThread(function()
                    Wait(260)
                    pcall(Open77.camera.destroy, state.camera)
                    if returningCamera == state.camera then returningCamera = nil end
                end)
            else
                pcall(Open77.camera.destroy, state.camera)
            end
        else
            pcall(Open77.camera.destroy, state.camera)
        end
    end
    if state.blocked then pcall(Open77.input.blockAll, false) end
    if page and ready then page:send("inventory:previewState", {open = false}) end
end

local function setPreviewFrame(state, frame)
    if type(frame) ~= "table" then return end
    local function clamp(value, low, high, fallback)
        if type(value) ~= "number" or value ~= value then return fallback end
        return math.max(low, math.min(high, value))
    end
    state.x = clamp(frame.x, -2, 2, 0)
    state.y = clamp(frame.y, -1.5, 1.5, 0)
    state.height = clamp(frame.height, 0.25, 0.8, 0.45)
end

local function previewPose(state)
    local sin, cos = math.sin(state.angle), math.cos(state.angle)
    local distance = math.max(2.6, math.min(8.0, 2.05 / state.height + state.zoom))
    local scale = 2 * distance * math.tan(math.rad(21))
    local dx, dy, dz = cos * state.x * scale, -sin * state.x * scale, state.y * scale
    local position = Open77.character.offsetToWorld(vector3(sin * distance + dx, cos * distance + dy, 1.25 + dz))
    local target = Open77.character.offsetToWorld(vector3(dx, dy, 0.95 + dz))
    return position, target
end

local function startPreview(frame)
    if not opened or not ready or preview then return end
    if returningCamera then
        local queued = {frame = frame}
        pendingFrame = queued
        CreateThread(function()
            while returningCamera and pendingFrame == queued do Wait(20) end
            if pendingFrame ~= queued then return end
            pendingFrame = nil
            startPreview(queued.frame)
        end)
        return
    end
    local state = {angle = 0, zoom = 0, x = 0, y = 0, height = 0.45}
    setPreviewFrame(state, frame)
    state.pose = {angle = state.angle, zoom = state.zoom, x = state.x, y = state.y, height = state.height}
    preview = state
    local ok, why = pcall(function()
        local body = Open77.character.state()
        if not body or body.alive ~= true or Open77.character.isInVehicle() then
            error("Step out of your vehicle to preview your character.")
        end
        local view = Open77.camera.cameras()
        if view and view.activeCamera and view.activeCamera ~= 0 then error("Another camera is active.") end
        local position, target = previewPose(state)
        if not position or not target then error("Character position unavailable.") end
        local blocked, reason = Open77.input.blockAll()
        if not blocked then error(tostring(reason or "Input lock unavailable.")) end
        state.blocked = true
        state.camera, reason = Open77.camera.create({
            position = position, lookAt = target, fov = 42, thirdPersonBody = true,
        })
        if not state.camera then error(tostring(reason or "Camera unavailable.")) end
        local active
        active, reason = Open77.camera.activate(state.camera, {blendMs = 180})
        if not active then error(tostring(reason or "Camera could not activate.")) end
    end)
    if not ok then
        endPreview()
        Open77.log.warn("Inventory character preview: " .. tostring(why))
        page:send("inventory:previewState", {open = false, message = "Character preview unavailable here."})
        return
    end
    page:send("inventory:previewState", {open = true})
    CreateThread(function()
        Wait(400)
        while preview == state do
            local body = Open77.character.state()
            local view = Open77.camera.cameras()
            if not body or body.alive ~= true or Open77.character.isInVehicle()
                or not view or view.activeCamera ~= state.camera then
                endPreview()
                return
            end
            Wait(200)
        end
    end)
end

local function movePreviewCamera(state)
    if state.moving then return end
    state.moving = true
    CreateThread(function()
        local previous = Open77.time.monotonic()
        while preview == state do
            Wait(0)
            if preview ~= state then return end
            local now = Open77.time.monotonic()
            local step = 1 - math.exp(-12 * math.max(0, now - previous))
            previous = now
            local moving = false
            for key, current in pairs(state.pose) do
                local difference = state[key] - current
                if math.abs(difference) < 0.001 then
                    state.pose[key] = state[key]
                else
                    state.pose[key] = current + difference * step
                    moving = true
                end
            end
            local position, target = previewPose(state.pose)
            if not position or not target then endPreview(); return end
            Open77.camera.setTransform(state.camera, {position = position})
            Open77.camera.lookAt(state.camera, target)
            if not moving then break end
        end
        state.moving = false
    end)
end
local function updatePreviewFrame(frame)
    if pendingFrame then pendingFrame.frame = frame end
    if not preview or not preview.camera then return end
    setPreviewFrame(preview, frame)
    movePreviewCamera(preview)
end

local function controlPreview(payload)
    local state = preview
    if not state or type(payload) ~= "table" then return end
    local action = payload.action
    if action == "left" then state.angle = state.angle - math.pi / 6
    elseif action == "right" then state.angle = state.angle + math.pi / 6
    elseif action == "closer" then state.zoom = math.max(-0.5, state.zoom - 0.25)
    elseif action == "wider" then state.zoom = math.min(1.25, state.zoom + 0.25)
    else return end
    movePreviewCamera(state)
end

local function close()
    if not opened then return end
    opened = false
    endPreview()
    closedAt = Open77.time.monotonic()
    weaponRequest, gadgetRequest = nil, nil
    if page and ready then
        page:setFocus(false, false)
        page:send("inventory:close", {})
    end
end

local function renderCyberdeck()
    if not opened or not ready then return end
    local ok, deck = pcall(function() return exports.open77_quickhack:inventoryCyberdeck() end)
    page:send("inventory:cyberdeck", ok and deck or false)
end

CreateThread(function()
    while true do
        Wait(1000)
        renderCyberdeck()
    end
end)

local function focusInventory()
    if not opened or not ready then return end
    if page:setFocus(true, true) ~= true then close(); return end
    page:send("inventory:open", {})
    TriggerServerEvent("ewgc_inventory:balanceRequest")
    weapons, gadgets = {}, {}
    weaponsReady, gadgetsReady = false, false
    weaponRequest = Open77.weapons.all()
    gadgetRequest = Open77.weapons.gadgets()
    renderCyberdeck()
    render()
end

RegisterNetEvent("ewgc_inventory:cyberware", function(state)
    implantRequest = implantRequest + 1
    if opened and ready then
        page:send("inventory:implants", type(state) == "table" and state
            or {available = false, reason = "invalid_implant_response"})
    end
end)

local function requestImplants()
    if not opened or not ready then return end
    implantRequest = implantRequest + 1
    local request = implantRequest
    CreateThread(function()
        for _ = 1, 2 do
            if request ~= implantRequest or not opened or not ready then return end
            local sent, reason = TriggerServerEvent("ewgc_inventory:cyberwareRequest")
            if sent == false then
                page:send("inventory:implants", {available = false, reason = reason or "request_refused"})
                return
            end
            Wait(1500)
        end
        if request == implantRequest and opened and ready then
            page:send("inventory:implants", {available = false, reason = "implant_request_timeout"})
        end
    end)
end

RegisterNetEvent("ewgc_inventory:balance", function(balance)
    if opened and ready then page:send("inventory:balance", balance) end
end)

local function createPage()
    local reason
    page, reason = WebUI.create({
        entry = "web/index.html", layer = "menu", width = 1920, height = 1080,
        fps = 30, zIndex = 724, transparent = true, visible = true,
    })
    if not page then Open77.log.warn("Inventory surface unavailable: " .. tostring(reason)); return end
    page:on("inventory:ready", function()
        if ready then return end
        ready = true
        focusInventory()
    end)
    page:on("inventory:close", close)
    page:on("inventory:openMap", function()
        if not opened or not ready then return end
        local pending = Open77.exports.call("op77_map3d", "isReady")
        if not pending or pending:await() ~= true then
            if opened then page:send("inventory:mapError", {}) end
            return
        end
        if not opened then return end
        close()
        local opening = Open77.exports.call("op77_map3d", "open")
        if not opening or opening:await() ~= true then
            Open77.log.warn("Inventory could not open the map.")
        end
    end)
    page:on("inventory:requestImplants", requestImplants)
    page:on("inventory:manageCyberware", function()
        if not opened or not ready then return end
        local sent = TriggerServerEvent("open77:cyberlab:panel:openSelf")
        if sent ~= false then close() end
    end)
    page:on("inventory:previewOpen", startPreview)
    page:on("inventory:previewFrame", updatePreviewFrame)
    page:on("inventory:previewClose", endPreview)
    page:on("inventory:previewControl", controlPreview)
    CreateThread(function()
        for _ = 1, 20 do
            if ready then return end
            page:send("inventory:probe", {})
            Wait(250)
        end
        if not ready then close() end
    end)
end

AddEventHandler("open77:weapons:state", function(request, slot, record)
    if not opened or not weaponRequest or tostring(request) ~= tostring(weaponRequest) then return end
    slot = tonumber(slot)
    if not slot or slot < 1 or slot > 6 or slot % 1 ~= 0 then return end
    if type(record) == "string" and record ~= "" then
        weapons[slot] = {slot = "Slot " .. slot, name = itemName(record), record = record}
    else
        weapons[slot] = nil
    end
    render()
end)

AddEventHandler("open77:weapons:gadget", function(request, slot, record, _, quantity, active)
    if not opened or not gadgetRequest or tostring(request) ~= tostring(gadgetRequest) then return end
    slot, quantity = tonumber(slot), tonumber(quantity)
    if not slot or slot < 1 or slot > 12 or slot % 1 ~= 0 then return end
    if type(record) == "string" and record ~= "" and quantity and quantity > 0 then
        gadgets[slot] = {slot = "Equipment", name = itemName(record), record = record, quantity = quantity, active = active == true or active == "true"}
    else
        gadgets[slot] = nil
    end
    render()
end)

AddEventHandler("open77:weapons:completed", function(request, _, accepted)
    if not opened then return end
    local id = tostring(request)
    local ok = accepted == true or accepted == "true"
    if weaponRequest and id == tostring(weaponRequest) then weaponsReady = ok
    elseif gadgetRequest and id == tostring(gadgetRequest) then gadgetsReady = ok
    else return end
    render()
end)

AddEventHandler("open77:equipment:changed", render)
AddEventHandler("open77:equipment:ready", render)
AddEventHandler("open77:pauseKey", close)
AddEventHandler("onClientResourceStop", function(name)
    if name == GetCurrentResourceName() then close() end
end)

local creatorOpen = false
AddEventHandler("open77_creator:visibility", function(visible)
    creatorOpen = visible == true
    if creatorOpen then close() end
end)

local function toggle()
    if creatorOpen then return end
    if opened then close(); return end
    if Open77.time.monotonic() - closedAt < 0.28 or Open77.input.isCaptured() then return end
    local player = Open77.character.state()
    if not player or player.alive ~= true then return end
    opened = true
    if not page then createPage() end
    if not page then opened = false; return end
    if ready then focusInventory() end
end

local registered, reason = RegisterKeyMapping({
    id = "inventory.open", name = "Open inventory", key = "I",
    consume = true, onPressed = toggle,
})
if not registered then Open77.log.warn("Inventory binding unavailable: " .. tostring(reason)) end
