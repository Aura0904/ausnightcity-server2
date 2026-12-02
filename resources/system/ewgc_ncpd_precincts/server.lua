local prefix = "ewgc_ncpd_precincts:"
local dutyComputer = "duty-computer"
local uniformWardrobe = "uniform-wardrobe"
local pdMarker = "pd-map-marker"
local garage = "pd-vehicle-garage"
local points, busy = {}, {}
local databaseReady = false
local dutyOfficer, dutyOfficerYaw, dutyOfficerFaceTask
local deskDuty, deskOutfits = {}, {}
local limit = 16

local function reply(player, message)
    TriggerClientEvent("chat:addMessage", player, {type = "system", author = "NCPD", text = message})
end

local function finite(n)
    return type(n) == "number" and n == n and math.abs(n) <= 16000
end

local function position(player)
    local life = Open77.players.getLifeState(player)
    if not life or tostring(life.phase):lower() ~= "alive" then return end
    local point = Open77.players.position(player)
    if point and (point.bucket or 0) == 0 and finite(point.x) and finite(point.y) and finite(point.z) then
        local heading = tonumber(point.heading or point.yaw)
        return {x = point.x, y = point.y, z = point.z, heading = finite(heading) and heading or 0}
    end
end

local garageBayPrefix = "pd-vehicle-bay-"

local function garageBays()
    local bays = {}
    for number = 1, 8 do
        local entry = points[number == 1 and garage or (garageBayPrefix .. number)]
        if entry and entry.inside then bays[#bays + 1] = {number = number, point = entry.inside} end
    end
    return bays
end

local function doorwayEnabled(id)
    return id ~= dutyComputer and id ~= uniformWardrobe and id ~= pdMarker and id ~= garage and not id:match("^pd%-vehicle%-bay%-%d+$") and id ~= "glen" and id:gsub("[_%-]", "") ~= "glenpd"
end

local function spawnDutyOfficer()
    local station = points[dutyComputer]
    local point = station and station.outside
    if not point then return end
    if dutyOfficer then
        if Open77.npcs.remove(dutyOfficer) ~= true then return end
        dutyOfficer, dutyOfficerFaceTask = nil, nil
    end
    local id, reason = Open77.npcs.create({
        record = "Character.arr_ncpd_constable_ranged1_lexington_ma",
        position = {x = point.x, y = point.y, z = point.z},
        yaw = ((point.heading or 0) + 180) % 360,
        bucket = 0, aiMode = Open77.npcs.ai.tasks, damagePolicy = Open77.npcs.damage.immortal,
        behavior = {combatEnabled = false, perceptionEnabled = false, voiceEnabled = false},
    })
    dutyOfficer = id
    dutyOfficerYaw = ((point.heading or 0) + 180) % 360
    local bag = id and Open77.state.entity("npc", id)
    if bag then bag:set("ewgcNcpdDutyOfficer", true) end
    if not id then print("[NCPD precincts] Duty officer could not spawn: " .. tostring(reason)) end
end

CreateThread(function()
    while true do
        Wait(500)
        local station = dutyOfficer and points[dutyComputer]
        local anchor = station and station.outside
        if anchor then
            local nearest, nearestYaw, nearestDistance = nil, nil, 5^2
            for _, player in pairs(Open77.players.all() or {}) do
                local point = position(player)
                if point then
                    local dx, dy = point.x - anchor.x, point.y - anchor.y
                    local distance = dx^2 + dy^2 + (point.z - anchor.z)^2
                    if distance <= nearestDistance and dx^2 + dy^2 > 0.01 then
                        nearest, nearestYaw, nearestDistance = point, math.deg(math.atan(-dx, dy)) % 360, distance
                    end
                end
            end
            if nearest and math.abs((nearestYaw - dutyOfficerYaw + 180) % 360 - 180) >= 8 then
                local task = Open77.npcs.tasks.face(dutyOfficer, {x=nearest.x, y=nearest.y, z=nearest.z},
                    {tolerance=5, speed=360, timeoutMs=1000})
                if task then
                    if dutyOfficerFaceTask then
                        Open77.npcs.tasks.cancel(dutyOfficer, dutyOfficerFaceTask, "duty_officer_retarget")
                    end
                    dutyOfficerYaw, dutyOfficerFaceTask = nearestYaw, task
                end
            end
        end
    end
end)

local function officerOnDuty(player)
    if Open77.acl.isAllowed(player, "command.ncpd") ~= true then return false end
    local ok, allowed = pcall(function() return exports.open77_traffic:isPrecinctOfficerOnDuty(player) end)
    if ok and type(allowed) == "boolean" then return allowed end
    return deskDuty[player] == true
end

exports("isSwornOnDuty", function(player)
    local caller = GetInvokingResource()
    return (caller == "open77_pedestrians" or caller == "open77_traffic") and officerOnDuty(player)
end)

local function publish(player)
    local complete = {}
    for id, pair in pairs(points) do
        if doorwayEnabled(id) and pair.outside and pair.inside then
            complete[id] = {outside = pair.outside, inside = pair.inside}
        end
    end
    TriggerClientEvent(prefix .. "points", player, complete)
    local computer = points[dutyComputer]
    local wardrobe = points[uniformWardrobe]
    TriggerClientEvent(prefix .. "dutyComputer", player, computer and computer.outside or false,
        wardrobe and wardrobe.outside or false)
    local garagePoints = points[garage]
    local bays = garageBays()
    TriggerClientEvent(prefix .. "garagePoint", player,
        garagePoints and #bays > 0 and garagePoints.outside or false, bays)
    local marker = points[pdMarker] or points["glen-pd"] or points.glen_pd or points.glenpd or points.glen
    TriggerClientEvent(prefix .. "mapMarker", player,
        (marker and marker.outside) or (computer and computer.outside) or false)
end

CreateThread(function()
    local ok, rows = pcall(function()
        MySQL.update.await([[CREATE TABLE IF NOT EXISTS ewgc_ncpd_precinct_entries (
            precinct VARCHAR(32) NOT NULL, side VARCHAR(7) NOT NULL,
            x DOUBLE NOT NULL, y DOUBLE NOT NULL, z DOUBLE NOT NULL, heading DOUBLE NOT NULL,
            PRIMARY KEY (precinct, side))]])
        return MySQL.query.await([[SELECT precinct,side,x,y,z,heading FROM ewgc_ncpd_precinct_entries
            ORDER BY precinct,side LIMIT 32]])
    end)
    if not ok or type(rows) ~= "table" then
        print("[NCPD precincts] Could not load entrances: " .. tostring(rows))
        return
    end
    for _, row in ipairs(rows) do
        local point = {x=tonumber(row.x), y=tonumber(row.y), z=tonumber(row.z), heading=tonumber(row.heading) or 0}
        if type(row.precinct) == "string" and (row.side == "outside" or row.side == "inside")
            and finite(point.x) and finite(point.y) and finite(point.z) then
            points[row.precinct] = points[row.precinct] or {}
            points[row.precinct][row.side] = point
        end
    end
    databaseReady = true
    spawnDutyOfficer()
    publish(-1)
end)

local function savePoint(source, args)
    local player = tonumber(source)
    if not player or player <= 0 then return end
    if Open77.acl.isAllowed(player, "command.admin") ~= true then return reply(player, "Admin access is required.") end
    local id, side = tostring(args[1] or ""):lower(), args[2]
    if #id > 32 or not id:match("^[a-z0-9][a-z0-9_%-]*$") or (side ~= "outside" and side ~= "inside") then
        return reply(player, "Usage: /precinctset <station-id> <outside|inside>")
    end
    local fixture = id == dutyComputer or id == uniformWardrobe or id == pdMarker
    if fixture and side ~= "outside" then return reply(player, "Use /pddutyset, /pdwardrobeset or /pdmarkerset.") end
    local bayNumber = tonumber(id:match("^pd%-vehicle%-bay%-(%d+)$"))
    if bayNumber and (bayNumber < 2 or bayNumber > 8 or side ~= "inside") then
        return reply(player, "Use /pdvehiclespawnset <1–8> to save a vehicle bay.")
    end
    if not fixture and not bayNumber and id ~= garage and not doorwayEnabled(id) then return reply(player, "Glen PD doorway prompts are disabled.") end
    if not databaseReady then return reply(player, "The precinct database is unavailable.") end
    local point = position(player)
    if not point then return reply(player, "Enter Night City and stand at the doorway first.") end
    local pair = points[id]
    if not pair then
        local count = 0
        for _ in pairs(points) do count = count + 1 end
        if count >= limit then return reply(player, "The precinct limit has been reached.") end
        pair = {}
        points[id] = pair
    end
    if pair.saving then return reply(player, "Wait for the current save to finish.") end
    pair.saving = true
    CreateThread(function()
        local ok, err = pcall(function()
            return MySQL.update.await([[INSERT INTO ewgc_ncpd_precinct_entries
                (precinct,side,x,y,z,heading) VALUES (?,?,?,?,?,?)
                ON DUPLICATE KEY UPDATE x=VALUES(x),y=VALUES(y),z=VALUES(z),heading=VALUES(heading)]],
                {id, side, point.x, point.y, point.z, point.heading})
        end)
        pair.saving = nil
        if not ok or err == false then
            if not pair.inside and not pair.outside then points[id] = nil end
            print("[NCPD precincts] Save failed: " .. tostring(err))
            return reply(player, "Could not save the doorway.")
        end
        pair[side] = point
        if id == dutyComputer then spawnDutyOfficer() end
        publish(-1)
        if id == dutyComputer then return reply(player, "Saved the NCPD duty officer location.") end
        if id == uniformWardrobe then return reply(player, "Saved the NCPD uniform wardrobe.") end
        if id == pdMarker then return reply(player, "Saved The Glen NCPD map marker.") end
        if bayNumber then return reply(player, ("Saved NCPD vehicle bay %d."):format(bayNumber)) end
        if id == garage then
            return reply(player, side == "outside" and "Saved the NCPD garage terminal." or "Saved NCPD vehicle bay 1.")
        end
        reply(player, "Saved " .. id .. " " .. side .. (pair.outside and pair.inside and ". Entrance active." or ". Save the other side to activate it."))
    end)
end

RegisterCommand("precinctset", savePoint)
RegisterCommand("pddutyset", function(player)
    savePoint(player, {dutyComputer, "outside"})
end)

RegisterCommand("pdwardrobeset", function(player)
    savePoint(player, {uniformWardrobe, "outside"})
end)

RegisterCommand("pdmarkerset", function(player)
    savePoint(player, {pdMarker, "outside"})
end)

RegisterCommand("pdgarageset", function(player)
    savePoint(player, {garage, "outside"})
end)
RegisterCommand("pdvehiclespawnset", function(player, args)
    if not player or player <= 0 then return end
    if Open77.acl.isAllowed(player, "command.admin") ~= true then return reply(player, "Admin access is required.") end
    local number = tonumber(args[1] or "1")
    if not number or number % 1 ~= 0 or number < 1 or number > 8 then
        return reply(player, "Usage: /pdvehiclespawnset <1–8>")
    end
    savePoint(player, {number == 1 and garage or (garageBayPrefix .. math.floor(number)), "inside"})
end)

local function publishDuty(player, current, sworn)
    local bag = Open77.state.player(player)
    if bag then
        local ok, reason = bag:set("ewgcNcpdOnDuty", current == true and sworn == true)
        if ok ~= true then print("[NCPD precincts] Duty state replication failed: " .. tostring(reason)) end
    end
    TriggerClientEvent(prefix .. "doorDuty", player, current, sworn)
    TriggerClientEvent("open77_traffic:ncpd:duty", player, current)
end

local function setDeskDuty(player, desired, expected)
    if Open77.acl.isAllowed(player, "command.ncpd") ~= true then
        reply(player, "You are not a sworn officer.")
        return false
    end
    local current = deskDuty[player] == true
    if (expected == nil or expected == current) and current ~= desired then
        if not desired and deskOutfits[player] then
            local cleared, reason = exports.open77_appearance:clearTemporaryOutfit(player)
            if not cleared then
                reply(player, "Could not restore civilian clothing: " .. tostring(reason))
                return false
            end
            deskOutfits[player] = nil
        end
        current = desired
        deskDuty[player] = current or nil
        reply(player, current and "You are now on NCPD duty." or "You are now off NCPD duty.")
    elseif expected == nil then
        reply(player, current and "You are already on NCPD duty." or "You are already off NCPD duty.")
    end
    publishDuty(player, current, true)
    return true
end

exports("setCommandDuty", function(player, desired)
    if GetInvokingResource() ~= "open77_pedestrians" or type(desired) ~= "boolean" then return false end
    if type(player) ~= "number" or player <= 0 then return false end
    return setDeskDuty(player, desired)
end)

RegisterNetEvent(prefix .. "useDutyOfficer", function(id, desired)
    local player = tonumber(source)
    if not player or player <= 0 or type(desired) ~= "boolean" or not dutyOfficer
        or math.tointeger(tonumber(id)) ~= math.tointeger(tonumber(dutyOfficer)) then return end
    local station = points[dutyComputer]
    local anchor = station and station.outside
    local point = position(player)
    if not point or not anchor
        or (point.x-anchor.x)^2 + (point.y-anchor.y)^2 + (point.z-anchor.z)^2 > 3^2 then return end
    setDeskDuty(player, desired)
end)

RegisterNetEvent(prefix .. "useDutyComputer", function(expectedOnDuty, uniform)
    local player = tonumber(source)
    if not player or player <= 0 or type(expectedOnDuty) ~= "boolean" then return end
    if uniform ~= nil and uniform ~= "patrol" and uniform ~= "maxtac" then return end
    local station = points[uniform and uniformWardrobe or dutyComputer]
    local target = station and station.outside
    local point = position(player)
    if not point or not target then return end
    if (point.x - target.x)^2 + (point.y - target.y)^2 + (point.z - target.z)^2 > 2^2 then return end
    if Open77.acl.isAllowed(player, "command.ncpd") ~= true then
        if deskOutfits[player] then exports.open77_appearance:clearTemporaryOutfit(player) end
        deskOutfits[player], deskDuty[player] = nil, nil
        publishDuty(player, false, false)
        return reply(player, "You are not a sworn officer.")
    end
    local ok, handled = pcall(function()
        return exports.open77_traffic:usePrecinctDutyComputer(player, expectedOnDuty, uniform)
    end)
    if ok and handled ~= nil then return end
    if uniform then return reply(player, "The NCPD uniform service is unavailable.") end
    setDeskDuty(player, not expectedOnDuty, expectedOnDuty)
end)
RegisterNetEvent(prefix .. "equipWardrobeSlots", function(choices)
    local player = tonumber(source)
    if not player or player <= 0 or Open77.acl.isAllowed(player, "command.ncpd") ~= true then return end
    local station = points[uniformWardrobe]
    local target = station and station.outside
    local point = position(player)
    if not point or not target or (point.x-target.x)^2 + (point.y-target.y)^2 + (point.z-target.z)^2 > 2^2 then
        return TriggerClientEvent(prefix .. "wardrobeEquipResult", player, false, "Move closer to the wardrobe.")
    end
    local slots = NcpdWardrobe.resolve(choices)
    if not slots then
        return TriggerClientEvent(prefix .. "wardrobeEquipResult", player, false, "Choose clothing for at least one slot.")
    end
    local called, applied, reason = pcall(function()
        return exports.open77_traffic:equipPrecinctWardrobeSlots(player, slots)
    end)
    if not called and deskDuty[player] then
        local outfit = {}
        for slot, record in pairs(deskOutfits[player] or {}) do outfit[slot] = record end
        for slot, record in pairs(slots) do outfit[slot] = record end
        called, applied, reason = pcall(function() return exports.open77_appearance:setTemporaryOutfit(player, outfit) end)
        if called and applied then deskOutfits[player] = outfit end
    end
    TriggerClientEvent(prefix .. "wardrobeEquipResult", player, called and applied == true,
        called and reason or "The NCPD wardrobe is unavailable.")
end)

local savingWardrobePreset = {}
local wardrobePresetsReady = false

CreateThread(function()
    local ok, reason = pcall(function()
        MySQL.update.await([[CREATE TABLE IF NOT EXISTS ewgc_ncpd_wardrobe_presets (
            user_id VARCHAR(128) NOT NULL,
            character_key VARCHAR(64) NOT NULL,
            preset_key VARCHAR(32) NOT NULL,
            name VARCHAR(32) NOT NULL,
            choices_json TEXT NOT NULL,
            PRIMARY KEY (user_id, character_key, preset_key)
        )]])
    end)
    wardrobePresetsReady = ok
    if not ok then print("NCPD wardrobe preset storage failed: " .. tostring(reason)) end
end)

local function presetCharacter(player)
    local point = position(player)
    local target = points[uniformWardrobe] and points[uniformWardrobe].outside
    if not point or not target or (point.x-target.x)^2 + (point.y-target.y)^2 + (point.z-target.z)^2 > 2^2
        or not officerOnDuty(player) then return end
    return exports.open77_appearance:character(player)
end

local function readPresets(character)
    return MySQL.query.await([[SELECT preset_key, name, choices_json FROM ewgc_ncpd_wardrobe_presets
        WHERE user_id = ? AND character_key = ? ORDER BY name]], {character.userId, character.characterKey})
end

RegisterNetEvent(prefix .. "wardrobePresets", function(name, choices)
    local player = tonumber(source)
    if not player or player <= 0 then return end
    local character = presetCharacter(player)
    local function send(presets, message)
        TriggerClientEvent(prefix .. "wardrobePresets", player, presets or false, message)
    end
    if not character or not character.userId then return send(nil, "Go on duty and stand near the wardrobe.") end
    if not wardrobePresetsReady or not character.persistent then return send(nil, "Preset storage is unavailable.") end
    local saving = name ~= nil
    if saving then
        if type(name) ~= "string" then return send(nil, "Enter a preset name.") end
        name = name:match("^%s*(.-)%s*$")
        if #name > 32 or not name:match("^[%w][%w _%-]*$") then
            return send(nil, "Use 1 to 32 letters, numbers, spaces, underscores or hyphens for the preset name.")
        end
        if not NcpdWardrobe.resolve(choices) then return send(nil, "Choose at least one clothing item or slot.") end
    end

    local lock = character.userId .. ":" .. character.characterKey
    if savingWardrobePreset[lock] then return send(nil, "A preset save is already in progress.") end
    if saving then savingWardrobePreset[lock] = true end
    local ok, presets, message = pcall(function()
        local rows = readPresets(character)
        if saving then
            local key = name:lower()
            local existing = false
            for _, row in ipairs(rows) do
                if row.preset_key == key then existing = true end
            end
            if #rows >= 8 and not existing then
                return nil, "You have eight presets. Save under an existing name to replace it."
            end
            MySQL.update.await([[INSERT INTO ewgc_ncpd_wardrobe_presets
                (user_id, character_key, preset_key, name, choices_json) VALUES (?, ?, ?, ?, ?)
                ON DUPLICATE KEY UPDATE name = VALUES(name), choices_json = VALUES(choices_json)]],
                {character.userId, character.characterKey, key, name, json.encode(choices)})
            rows = readPresets(character)
        end
        local list = {}
        for _, row in ipairs(rows) do
            local decoded = NcpdWardrobe.normalize(json.decode(row.choices_json))
            if NcpdWardrobe.resolve(decoded) then list[#list + 1] = {name = row.name, choices = decoded} end
        end
        return list, saving and ("Saved " .. name .. ".") or nil
    end)
    if saving then savingWardrobePreset[lock] = nil end
    local current = presetCharacter(player)
    if not current or current.userId ~= character.userId or current.characterKey ~= character.characterKey then return end
    if ok then send(presets, message) else send(nil, "Could not access saved wardrobe presets.") end
end)

local registeredDoors = {}
local locksReady = false
local lockRadius = 4

local function nearDoor(from, to)
    return (from.x - to.x)^2 + (from.y - to.y)^2 + (from.z - to.z)^2 <= lockRadius^2
end

local doorHack = "ewgc_precinct_unlock"
local function doorHackTarget(id) return "ewgc_door:" .. id end

local function publishDoorHack(door)
    local point = door.handle or {x=door.position.x, y=door.position.y, z=door.position.z + 0.95}
    local ok, reason = exports.open77_quickhack:addTarget({
        kind = "point", id = doorHackTarget(door.id), name = "NCPD Security Door", tone = "device",
        position = point, radius = 0.8,
        bucket = 0, quickhacks = {doorHack},
    })
    if not ok then print("[NCPD precincts] Could not publish door quickhack: " .. tostring(reason)) end
end

local function openDoorTemporarily(door)
    local id = door.id
    local service = exports.open77_doors
    local state = service:get(id, 0)
    if not state or state.sealed or state.lift or not state.locked then return false, "door_unavailable" end
    local ok, reason = service:configure(id, 0, {locked=false, open=true, automatic=false, autoClose=false})
    if not ok then return false, reason end
    local token = {}
    door.passToken = token
    SetTimeout(3000, function()
        if registeredDoors[id] ~= door or door.passToken ~= token then return end
        door.passToken = nil
        local closed, refusal = service:configure(id, 0, {open=false, locked=true, automatic=state.automatic == true, autoClose=state.autoClose == true})
        if not closed then print("[NCPD precincts] Door relock failed: " .. tostring(refusal)) end
    end)
    return true
end

local function hackableDoor(ctx)
    local target = type(ctx) == "table" and ctx.target
    local id = type(target) == "table" and target.kind == "point" and type(target.id) == "string"
        and target.id:match("^ewgc_door:(0x%x+)$")
    local door = id and registeredDoors[id]
    if not door or door.saving then return nil, "unknown_door" end
    local state = exports.open77_doors:get(id, 0)
    if not state or state.owner ~= GetCurrentResourceName() or state.sealed or state.lift then
        return nil, "action_not_allowed"
    end
    if not state.locked or state.open then return nil, "door_already_open_or_unlocked" end
    return id
end

exports("canQuickhackDoor", function(ctx)
    if GetInvokingResource() ~= "open77_quickhack" then return false, "forbidden_resource" end
    local id, reason = hackableDoor(ctx)
    return id ~= nil, reason
end)

exports("executeQuickhackDoor", function(ctx)
    if GetInvokingResource() ~= "open77_quickhack" then return end
    local id, reason = hackableDoor(ctx)
    local player = tonumber(ctx.source)
    if not player or player <= 0 then return end
    local door = id and registeredDoors[id]
    local point = door and position(player)
    local target = door and (door.handle or door.position)
    local opened
    if point and (point.x-target.x)^2 + (point.y-target.y)^2 + (point.z-target.z)^2 <= 30^2 then
        if math.random(100) <= 80 then
            return reply(player, "Door hack failed. The lock held.")
        end
        opened, reason = openDoorTemporarily(door)
    elseif door then
        reason = "out_of_range"
    end
    if not opened then reply(player, "Door hack failed: " .. tostring(reason)) end
end)

local function applyLock(door, locked)
    local service = exports.open77_doors
    local claimed, reason = service:register(door)
    if not claimed then return false, reason end
    if not claimed.lift and not claimed.sealed then
        local actions = exports.ewgc_lockable:doorActions()
        local enabled, actionError = service:setActions(door.id, 0, actions)
        if not enabled then return false, actionError end
    end
    return service:setLocked(door.id, 0, locked)
end

local garageModels = {
    hella = {label = "Archer Hella Patrol", record = "Vehicle.cs_savable_archer_hella_police_siren"},
    cortes = {label = "Villefort Cortes Patrol", record = "Vehicle.cs_savable_villefort_cortes_police_siren"},
    emperor = {label = "Chevalier Emperor SUV", record = "Vehicle.cs_savable_chevalier_emperor_police_siren"},
    merrimac = {label = "Thorton Merrimac SUV", record = "Vehicle.cs_savable_v_standard25_thorton_merrimac_police_siren"},
}
local issuedVehicles = {}
local vehiclePreviews = {}

local function clearVehiclePreview(player)
    local preview = vehiclePreviews[player]
    if not preview then return true end
    if Open77.vehicles.get(preview.id) and not Open77.vehicles.remove(preview.id) then return false end
    vehiclePreviews[player] = nil
    return true
end


local function inBay(point, bay, margin)
    local dx, dy = point.x - bay.x, point.y - bay.y
    local yaw = math.rad(bay.heading or 0)
    local cos, sin = math.cos(yaw), math.sin(yaw)
    return math.abs(dx * cos + dy * sin) <= 1.75 + margin
        and math.abs(-dx * sin + dy * cos) <= 3.25 + margin
        and math.abs(point.z - bay.z) <= 2
end

local function bayBlocked(bay, ownPreview, number)
    for _, preview in pairs(vehiclePreviews) do
        if preview.number == number and preview.id ~= ownPreview then return true end
    end
    local nearby = Open77.vehicles.nearby(bay, 6, {bucket = 0, limit = 32})
    if type(nearby) ~= "table" or #nearby >= 32 then return true end
    for _, entry in ipairs(nearby) do
        if type(entry) ~= "table" or not entry.id then return true end
        if tostring(entry.id) ~= tostring(ownPreview) then
            local vehicle = Open77.vehicles.get(entry.id)
            if not vehicle or not vehicle.position or inBay(vehicle.position, bay, 0.75) then return true end
        end
    end
    for _, id in ipairs(Open77.players.all()) do
        local player = Open77.players.position(tonumber(id))
        if player and (player.bucket or 0) == 0 and inBay(player, bay, 0.25) then return true end
    end
    return false
end

local returnPrompts = {}

local function parkedBay(vehicle, bays)
    if not vehicle or not vehicle.position or (vehicle.bucket or 0) ~= 0 then return end
    for _, bay in ipairs(bays) do
        if inBay(vehicle.position, bay.point, 0) then return bay end
    end
end

local function isReturnablePoliceVehicle(vehicle)
    if not vehicle or (vehicle.bucket or 0) ~= 0 or type(vehicle.record) ~= "string"
        or type(vehicle.occupants) ~= "table" or next(vehicle.occupants) ~= nil then return false end
    local record = vehicle.record:lower()
    if not (record:match("^vehicle%.v_[%w_]+_police[%w_]*$")
        or record:match("^vehicle%.cs_savable_[%w_]+_police[%w_]*$")
        or record:match("^vehicle%.hackable_[%w_]+_police[%w_]*$")
        or record:match("^vehicle%.ncpd_[%w_]+_police[%w_]*$")) then return false end
    for _, preview in pairs(vehiclePreviews) do
        if tostring(preview.id) == tostring(vehicle.id) then return false end
    end
    return true
end

local function findBayReturn(point, bays)
    for _, bay in ipairs(bays) do
        if inBay(point, bay.point, 1.5) then
            local nearby = Open77.vehicles.nearby(bay.point, 5, {bucket = 0, limit = 16})
            if type(nearby) ~= "table" then return end
            local closest, distance
            for _, entry in ipairs(nearby) do
                local vehicle = entry.id and Open77.vehicles.get(entry.id)
                if isReturnablePoliceVehicle(vehicle) and vehicle.position and inBay(vehicle.position, bay.point, 0) then
                    local dx, dy, dz = point.x - vehicle.position.x, point.y - vehicle.position.y, point.z - vehicle.position.z
                    local squared = dx * dx + dy * dy + dz * dz
                    if not distance or squared < distance then closest, distance = vehicle, squared end
                end
            end
            if closest then return closest, bay end
        end
    end
end

CreateThread(function()
    while true do
        local bays = garageBays()
        if #bays > 0 then
            for _, rawId in ipairs(Open77.players.all()) do
                local player = tonumber(rawId)
                local bay
                if player and officerOnDuty(player) then
                    local point = position(player)
                    if point then
                        local _, parked = findBayReturn(point, bays)
                        bay = parked
                    end
                end
                local target = bay and bay.point
                if returnPrompts[player] ~= target then
                    returnPrompts[player] = target
                    TriggerClientEvent(prefix .. "returnBayPrompt", player, target or false)
                end
            end
        end
        Wait(750)
    end
end)

RegisterNetEvent(prefix .. "garageRequest", function(action, model, bayNumber)
    local player = tonumber(source)
    if not player or player <= 0 then return end
    if action == "cancelPreview" then clearVehiclePreview(player); return end
    if not officerOnDuty(player) then return end
    local setup = points[garage]
    local point = position(player)
    local returningAtBay = action == "returnAtBay"
    if not point or (not returningAtBay and (not setup or not setup.outside or not nearDoor(point, setup.outside))) then
        return reply(player, "Use the NCPD garage terminal.")
    end
    local bays = garageBays()
    local ownPreview = vehiclePreviews[player]
    if action == "open" then
        local options = {}
        for _, key in ipairs({"hella", "cortes", "emperor", "merrimac"}) do
            options[#options + 1] = {id = key, label = garageModels[key].label}
        end
        local status = {}
        for _, bay in ipairs(bays) do
            status[#status + 1] = {number = bay.number, blocked = bayBlocked(bay.point, ownPreview and ownPreview.id, bay.number)}
        end
        return TriggerClientEvent(prefix .. "garageMenu", player, {vehicles = options, bays = status})
    end

    local identity = GetPlayerIdentifier(player)
    if not identity then return end
    local issued = issuedVehicles[identity]
    local vehicle = issued and Open77.vehicles.get(issued)
    local bay
    for _, entry in ipairs(bays) do
        if entry.number == tonumber(bayNumber) then bay = entry.point; break end
    end
    if action == "return" or returningAtBay then
        if returningAtBay then
            vehicle = findBayReturn(point, bays)
            if not vehicle then return reply(player, "No empty police vehicle is parked beside you.") end
        end
        if not vehicle then return reply(player, "You have no issued vehicle to return.") end
        local parked = parkedBay(vehicle, bays)
        if not parked then
            return reply(player, "Park your vehicle in the spawn bay before returning it.")
        end
        if returningAtBay and not inBay(point, parked.point, 1.5) then
            return reply(player, "Step beside your parked vehicle to return it.")
        end
        if type(vehicle.occupants) ~= "table" or next(vehicle.occupants) ~= nil then
            return reply(player, "Make sure the vehicle is empty before returning it.")
        end
        local removed, reason = Open77.vehicles.remove(vehicle.id)
        if not removed then return reply(player, "Could not return vehicle: " .. tostring(reason)) end
        for owner, vehicleId in pairs(issuedVehicles) do
            if tostring(vehicleId) == tostring(vehicle.id) then issuedVehicles[owner] = nil; break end
        end
        returnPrompts[player] = nil
        TriggerClientEvent(prefix .. "returnBayPrompt", player, false)
        return reply(player, "NCPD vehicle returned.")
    end
    local choice = type(model) == "string" and garageModels[model]
    if (action ~= "spawn" and action ~= "preview") or not choice then return end
    if not bay then return reply(player, "Select a configured spawn bay.") end
    if bayBlocked(bay, ownPreview and ownPreview.id, tonumber(bayNumber)) then
        return reply(player, ("Bay %s is occupied or unavailable."):format(bayNumber))
    end
    if not clearVehiclePreview(player) then return reply(player, "Could not clear the current preview.") end
    if vehicle then return reply(player, "Return your issued vehicle before taking another.") end

    local id, reason = Open77.vehicles.create({
        record = choice.record, position = {x = bay.x, y = bay.y, z = bay.z},
        bucket = 0, yaw = bay.heading, persistent = false,
        flags = action == "preview" and Open77.vehicles.flags.locked or 0,
    })
    if not id then return reply(player, "Could not spawn vehicle: " .. tostring(reason)) end
    if action == "preview" then
        local preview = {id = id, number = tonumber(bayNumber)}
        vehiclePreviews[player] = preview
        SetTimeout(30000, function()
            if vehiclePreviews[player] == preview then
                clearVehiclePreview(player)
                TriggerClientEvent(prefix .. "garagePreview", player, false)
            end
        end)
        TriggerClientEvent(prefix .. "garagePreview", player, bay)
        return
    end
    issuedVehicles[identity] = id
    reply(player, choice.label .. " is ready in the spawn bay.")
end)

local function publishDoors(player)
    local doors = {}
    for id, door in pairs(registeredDoors) do
        if not door.saving then
            doors[id] = {position = door.position, handle = door.handle, locked = door.locked}
        end
    end
    TriggerClientEvent(prefix .. "doors", player, doors)
end

exports("refreshDoorDuty", function(player, onDuty)
    if GetInvokingResource() == "open77_traffic" then
        TriggerClientEvent(prefix .. "doorDuty", player, onDuty == true, Open77.acl.isAllowed(player, "command.ncpd") == true)
    end
end)

RegisterNetEvent(prefix .. "sync", function()
    local player = tonumber(source)
    if not player or player <= 0 then return end
    if databaseReady then publish(player) end
    publishDuty(player, officerOnDuty(player), Open77.acl.isAllowed(player, "command.ncpd") == true)
    if locksReady then publishDoors(player) end
end)

local function changeDoorLock(player, door, locked)
    local applied, reason = applyLock(door, locked)
    if not applied then return reply(player, "Door update failed: " .. tostring(reason)) end
    if door.passToken then
        exports.open77_doors:configure(door.id, 0, {automatic=door.automatic == true, autoClose=door.autoClose == true})
    end
    door.locked, door.passToken = locked, nil
    publishDoors(-1)
    reply(player, (locked and "Locked " or "Unlocked ") .. door.id .. ".")
end

RegisterNetEvent(prefix .. "openPoliceDoor", function(id)
    local player = tonumber(source)
    if not player or not locksReady or not officerOnDuty(player) or type(id) ~= "string" then return end
    local door, point = registeredDoors[id], position(player)
    if not door or door.saving or not point or not nearDoor(point, door.position) then return end
    local ok, reason = openDoorTemporarily(door)
    if not ok then reply(player, "Door could not open: " .. tostring(reason)) end
end)

RegisterCommand("pdhandle", function(source)
    local player = tonumber(source)
    if not player or player <= 0 then return end
    if Open77.acl.isAllowed(player, "command.admin") ~= true then return reply(player, "Admin access is required.") end
    TriggerClientEvent(prefix .. "pickDoorHandle", player)
end, false)

RegisterNetEvent(prefix .. "saveDoorHandle", function(id, handle)
    local player = tonumber(source)
    if not player or player <= 0 or Open77.acl.isAllowed(player, "command.admin") ~= true then return end
    local door = type(id) == "string" and registeredDoors[id]
    local point = position(player)
    if not locksReady or not door or door.saving or not point or type(handle) ~= "table"
        or not finite(handle.x) or not finite(handle.y) or not finite(handle.z)
        or not nearDoor(point, handle) or not nearDoor(door.position, handle) then
        return reply(player, "Aim at the handle of a registered NCPD door within reach.")
    end
    local ok = pcall(function()
        MySQL.update.await([[INSERT INTO ewgc_ncpd_door_handles (door_id,x,y,z) VALUES (?,?,?,?)
            ON DUPLICATE KEY UPDATE x=VALUES(x),y=VALUES(y),z=VALUES(z)]], {id,handle.x,handle.y,handle.z})
    end)
    if not ok or registeredDoors[id] ~= door then return reply(player, "Could not save the door handle.") end
    door.handle = {x=handle.x,y=handle.y,z=handle.z}
    local state = exports.open77_doors:get(id, 0)
    if state and not state.sealed and not state.lift then publishDoorHack(door) end
    publishDoors(-1)
    reply(player, "Door lock prompt moved to the handle.")
end)

RegisterNetEvent(prefix .. "toggleDoor", function(id)
    local player = tonumber(source)
    if not player or not locksReady or not officerOnDuty(player) or type(id) ~= "string" then return end
    local door = registeredDoors[id]
    local point = position(player)
    if not door or door.saving or not point or not nearDoor(point, door.position) then return end
    local state = exports.open77_doors:get(id, 0)
    if state then changeDoorLock(player, door, not state.locked) end
end)

CreateThread(function()
    local ok, rows = pcall(function()
        MySQL.update.await([[CREATE TABLE IF NOT EXISTS ewgc_ncpd_precinct_doors (
            door_id VARCHAR(20) PRIMARY KEY, x DOUBLE NOT NULL, y DOUBLE NOT NULL, z DOUBLE NOT NULL,
            is_automatic TINYINT NOT NULL, auto_close TINYINT NOT NULL)]])
        MySQL.update.await([[CREATE TABLE IF NOT EXISTS ewgc_ncpd_door_handles (
            door_id VARCHAR(20) PRIMARY KEY, x DOUBLE NOT NULL, y DOUBLE NOT NULL, z DOUBLE NOT NULL)]])
        return MySQL.query.await([[SELECT d.*, h.x AS handle_x, h.y AS handle_y, h.z AS handle_z
            FROM ewgc_ncpd_precinct_doors d LEFT JOIN ewgc_ncpd_door_handles h ON h.door_id=d.door_id]])
    end)
    if not ok or type(rows) ~= "table" then
        print("[NCPD precincts] Door registry unavailable: " .. tostring(rows))
        return
    end
    local registered, reason = exports.open77_quickhack:register({
        id = doorHack, label = "Open Door", description = "20% chance to open the door for 3 seconds.",
        icon = "takeover", category = "covert", targets = {"point"}, ram = 2, upload = 0.3,
        cooldown = 0, range = 30, uploadDetected = false,
        canUse = "canQuickhackDoor", onExecute = "executeQuickhackDoor",
    })
    if not registered then print("[NCPD precincts] Could not register Open Door quickhack: " .. tostring(reason)) end
    for _, row in ipairs(rows) do
        local door = {
            id = "0x" .. row.door_id:sub(3):upper(), position = {x = tonumber(row.x), y = tonumber(row.y), z = tonumber(row.z)},
            automatic = tonumber(row.is_automatic) == 1 or row.is_automatic == true,
            autoClose = tonumber(row.auto_close) == 1 or row.auto_close == true,
            locked = true,
        }
        local x, y, z = tonumber(row.handle_x), tonumber(row.handle_y), tonumber(row.handle_z)
        if finite(x) and finite(y) and finite(z) then door.handle = {x=x,y=y,z=z} end
        registeredDoors[door.id] = door
        local applied, reason = applyLock(door, true)
        if not applied then print("[NCPD precincts] Could not lock " .. door.id .. ": " .. tostring(reason))
        else
            local state = exports.open77_doors:get(door.id, 0)
            if registered and state and not state.sealed and not state.lift then publishDoorHack(door) end
        end
    end
    locksReady = true
    publishDoors(-1)
end)

local function removeRegisteredDoor(player, id)
    if not locksReady then return reply(player, "The precinct door database is unavailable.") end
    if type(id) ~= "string" or #id ~= 18 or not id:match("^0[xX]%x+$") then
        return reply(player, "Usage: /pddoor remove <door ID>")
    end
    id = "0x" .. id:sub(3):upper()
    local door = registeredDoors[id]
    if not door then return reply(player, "This door is not registered for NCPD.") end
    if door.saving then return reply(player, "Wait for the current door update to finish.") end
    door.saving = true
    CreateThread(function()
        local ok, result = pcall(function()
            return MySQL.update.await("DELETE FROM ewgc_ncpd_precinct_doors WHERE door_id = ?", {id})
        end)
        door.saving = nil
        if not ok or type(result) ~= "number" then
            return reply(player, "Could not remove the saved door registration.")
        end

        registeredDoors[id] = nil
        exports.open77_quickhack:removeTarget(doorHackTarget(id))
        local called, released, reason = pcall(function()
            local service = exports.open77_doors
            local state = service:get(id, 0)
            if not state or state.owner ~= GetCurrentResourceName() then return true end
            return service:remove(id, 0)
        end)
        publishDoors(-1)
        if not called or not released then
            print("[NCPD precincts] Could not release " .. id .. ": " .. tostring(called and reason or released))
            return reply(player, "Removed the saved registration. Reload the precinct resource to clear its live lock.")
        end
        reply(player, "Removed " .. id .. " from NCPD door control.")
    end)
end

RegisterCommand("pddoor", function(source, args)
    local player = tonumber(source)
    if not player or player <= 0 then return end
    local action, id = args[1], args[2]
    if action ~= "list" and action ~= "add" and action ~= "remove" and action ~= "lock" and action ~= "unlock" then
        return reply(player, "Usage: /pddoor list | add <door ID> | remove <door ID> | lock <door ID> | unlock <door ID>")
    end
    if action == "add" or action == "remove" then
        if Open77.acl.isAllowed(player, "command.admin") ~= true then
            return reply(player, "Admin access is required to change door registrations.")
        end
        if action == "remove" then return removeRegisteredDoor(player, id) end
    elseif not (action == "list" and Open77.acl.isAllowed(player, "command.admin") == true)
        and not officerOnDuty(player) then
        return reply(player, "Go on duty with /ncpd duty on.")
    end
    local point = position(player)
    if not point then return reply(player, "Stand next to the door in Night City.") end
    if not locksReady then return reply(player, "The precinct door database is unavailable.") end

    local doors = exports.open77_doors:near(point, 0, lockRadius).doors
    local target
    for _, door in ipairs(doors) do
        if not door.lift then
            if action == "list" then
                local status = door.locked and "LOCKED" or "UNLOCKED"
                if door.sealed then status = status .. " / SEALED" end
                reply(player, door.id .. " | " .. status .. (registeredDoors[door.id] and " (NCPD door)" or ""))
            elseif id == door.id then
                target = door
            end
        end
    end
    if action == "list" then
        if #doors == 0 then reply(player, "No doors detected nearby.") end
        return
    end
    if not target then return reply(player, "Door ID not found nearby. Use /pddoor list.") end
    local registered = registeredDoors[id]
    if action == "add" then
        if registered then return reply(player, "This door is already registered.") end
        local applied, reason = applyLock(target, true)
        if not applied then return reply(player, "Could not register door: " .. tostring(reason)) end
        target.locked, target.saving = true, true
        registeredDoors[id] = target
        CreateThread(function()
            local ok, result = pcall(function()
                return MySQL.update.await([[INSERT INTO ewgc_ncpd_precinct_doors
                    (door_id,x,y,z,is_automatic,auto_close) VALUES (?,?,?,?,?,?)]],
                    {id, target.position.x, target.position.y, target.position.z,
                    target.automatic and 1 or 0, target.autoClose and 1 or 0})
            end)
            target.saving = nil
            if not ok or not result or result == 0 then
                exports.open77_doors:remove(id, 0)
                registeredDoors[id] = nil
                return reply(player, "Could not save the door registration.")
            end
            publishDoors(-1)
            local state = exports.open77_doors:get(id, 0)
            if state and not state.sealed and not state.lift then publishDoorHack(target) end
            reply(player, "Registered and locked " .. id .. ".")
        end)
        return
    end
    if not registered then return reply(player, "This door is not registered for NCPD.") end
    if registered.saving then return reply(player, "Door registration is still saving.") end
    changeDoorLock(player, registered, action == "lock")
end)
RegisterNetEvent(prefix .. "travel", function(id, side)
    local player = tonumber(source)
    local pair = type(id) == "string" and doorwayEnabled(id) and points[id]
    if not player or player <= 0 or busy[player] or not pair
        or not pair.outside or not pair.inside or (side ~= "outside" and side ~= "inside") then return end
    local from, destination = pair[side], pair[side == "outside" and "inside" or "outside"]
    local point = position(player)
    if not point or (point.x - from.x)^2 + (point.y - from.y)^2 > 3^2
        or math.abs(point.z - from.z) > 2 then return end
    if not locksReady then return reply(player, "The precinct door registry is unavailable.") end
    for _, door in pairs(registeredDoors) do
        if nearDoor(from, door.position) or nearDoor(destination, door.position) then
            local state = exports.open77_doors:get(door.id, 0)
            if not state or state.locked or state.sealed then
                return reply(player, "This precinct entrance is locked.")
            end
        end
    end
    local request = {}
    busy[player] = request
    CreateThread(function()
        local ok, arrived, why = pcall(function()
            local pending, reason = Open77.players.teleport(player,
                {x = destination.x, y = destination.y, z = destination.z},
                {heading = destination.heading, fade = true})
            if not pending then return nil, reason end
            return pending:await()
        end)
        if busy[player] ~= request then return end
        busy[player] = nil
        if not ok or not arrived then
            print("[NCPD precincts] Travel refused: " .. tostring(ok and why or arrived))
            reply(player, "The entrance is unavailable right now.")
        end
    end)
end)

AddEventHandler("onPlayerDisconnected", function(player)
    player = tonumber(player)
    if player then
        deskOutfits[player], deskDuty[player] = nil, nil
        busy[player] = nil
        returnPrompts[player] = nil
        clearVehiclePreview(player)
    end
end)
