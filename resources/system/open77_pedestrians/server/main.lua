local function output(source, raw, success, text)
    print(text)
    if source and source > 0 then
        TriggerClientEvent("open77:command:result", source, raw or "", success == true, text)
    end
end

-- A hit or a death on either kind scares both: `api.panicNear` reaches the two schedulers.
local seated, crowd

-- The player rows both passes read: one roster read (positions, then readiness and life per player)
-- serves the seated pass and the crowd's, unless it is older than PLAYERS_FRESH_S by then (the
-- seated pass may run across ticks first). Rows are never changed by the passes.
local PLAYERS_FRESH_S = 0.5
local playerRows, playersReadAt
local function readPlayers()
    local rows = {}
    for playerId, position in pairs(Open77.players.positions() or {}) do
        local id = tonumber(playerId)
        local ready = id ~= nil and Open77.ready.isReady(id) == true
        -- A dead or dying player's client still streams the NPCs around it: it counts as a watcher.
        if ready and position and position.x and position.y and position.z then
            local life = Open77.players.getLifeState(id)
            rows[#rows + 1] = { id = id, x = position.x, y = position.y,
                z = position.z, bucket = position.bucket or 0,
                alive = type(life) == "table" and life.phase == "alive" }
        end
    end
    return rows
end

-- Where this resource's NPCs are, for the crowd's pass: the platform's flat read when it has one
-- (Open77.npcs.positions: seven numbers per NPC in one table), its full rows otherwise (~30 fields,
-- two sub-tables and the loadout JSON each, 6.4 ms and 1.8 MiB of garbage for 1,400 NPCs). The
-- rows are kept from pass to pass and refreshed in place.
local npcRows, npcList, npcRead = {}, {}, 0
local function readNpcs()
    local positions = Open77.npcs.positions
    if type(positions) ~= "function" then return Open77.npcs.all() end
    local flat, count = positions()
    if type(flat) ~= "table" then return Open77.npcs.all() end
    count = math.tointeger(count) or #flat // 7
    npcRead = npcRead + 1
    for i = 1, count do
        local at = (i - 1) * 7
        local id = flat[at + 1]
        local row = npcRows[id]
        if not row then row = { id = id }; npcRows[id] = row end
        row.x, row.y, row.z, row.yaw = flat[at + 2], flat[at + 3], flat[at + 4], flat[at + 5]
        row.flags, row.authorityPlayerId, row.read = flat[at + 6], flat[at + 7], npcRead
        npcList[i] = row
    end
    for i = #npcList, count + 1, -1 do npcList[i] = nil end
    for id, row in pairs(npcRows) do
        if row.read ~= npcRead then npcRows[id] = nil end
    end
    return npcList
end

local api = {
    players = function()
        local now = Open77.time.monotonic()
        if not playerRows or now - playersReadAt > PLAYERS_FRESH_S then
            playerRows, playersReadAt = readPlayers(), now
        end
        return playerRows
    end,
    secondsOfDay = function(bucket)
        return (Open77.environment.getState(bucket) or {}).secondsOfDay
    end,
    now = function() return Open77.time.monotonic() end,
    clips = function(profile) return (Open77.animations.get(profile) or {}).clips end,
    -- The seated pedestrians are created frozen (the platform's default) and the walkers on tasks:
    -- each scheduler names its `aiMode`.
    create = function(def)
        def.aiMode = Open77.npcs.ai[def.aiMode or "frozen"]
        def.damagePolicy = Open77.npcs.damage[def.damagePolicy]
        return Open77.npcs.create(def)
    end,
    damage = function(id, amount, source, cause) return Open77.npcs.applyDamage(id, amount, source, cause or "shot") end,
    setDamagePolicy = function(id, policy) return Open77.npcs.setDamagePolicy(id, Open77.npcs.damage[policy]) end,
    remove = function(id) return Open77.npcs.remove(id) end,
    position = function(id)
        local npc = Open77.npcs.get(id)
        return npc and { x = npc.x, y = npc.y, z = npc.z, yaw = npc.yaw }
    end,
    -- This resource's NPC rows (id, x, y, z, flags, authorityPlayerId), once per crowd tick.
    npcs = readNpcs,
    markStreet = function(id)
        local bag = Open77.state.entity("npc", id)
        if bag then
            bag:set("ncpdStreetPedestrian", true)
            bag:set("ncpdStreetHoldOnly", true)
        end
    end,
    alive = function(id)
        local npc = Open77.npcs.get(id)
        return npc ~= nil and (npc.flags & Open77.npcs.flags.alive) ~= 0
    end,
    workspot = function(id, profile, options) return Open77.npcs.tasks.workspot(id, profile, options) end,
    cancel = function(id, taskId, reason) return Open77.npcs.tasks.cancel(id, taskId, reason) end,
    setAiMode = function(id, mode) return Open77.npcs.setAiMode(id, Open77.npcs.ai[mode]) end,
    flee = function(id, from, options) return Open77.npcs.tasks.flee(id, from, options) end,
    moveTo = function(id, position, options) return Open77.npcs.tasks.moveTo(id, position, options) end,
    traffic = function(id, options) return Open77.npcs.tasks.traffic(id, options) end,
    panicNear = function(bucket, origin, exceptNpc)
        seated:panicNeighbours(bucket, origin, exceptNpc)
        crowd:panicNeighbours(bucket, origin, exceptNpc)
    end,
    random = function(low, high) return math.random(low, high) end,
    yield = function() Wait(0) end,
    -- A clock that moves within a resume: the passes slice by time with it (Open77PedestrianSpatial.slicer).
    clock = type(Open77.time.precise) == "function" and Open77.time.precise or nil,
    log = function(fmt, ...) print(string.format(fmt, ...)) end,
}

-- Seats players hold (row B6, open77_seating): both schedulers keep their pedestrians off them.
local guard = Open77PedestrianSeatGuard.new(api.now)
-- Places no pedestrian may be (server/exclusions.lua): the convar's zones, then the exports' below.
local exclusions = Open77PedestrianExclusions.new()
do
    local zones, bad = Open77PedestrianExclusions.parseList(GetConvar("open77_pedestrians_exclusions", ""))
    for i, zone in ipairs(zones) do exclusions:set("convar", tostring(i), zone) end
    if #zones > 0 then print(string.format("[pedestrians] %d exclusion zone(s) from open77_pedestrians_exclusions", #zones)) end
    for _, entry in ipairs(bad) do print("[pedestrians] open77_pedestrians_exclusions: ignored entry '" .. entry .. "'") end
end
api.excluded = function(x, y, z) return exclusions:at(x, y, z) ~= nil end
-- A spot inside an exclusion zone counts as held: no spawn, no visit, no walk back there.
api.seatBlocked = function(bucket, x, y, z) return guard:blocks(bucket, x, y, z) ~= nil or exclusions:at(x, y, z) ~= nil end

seated = Open77PedestrianScheduler.new(Open77PedestrianSpotCatalog, Open77PedestrianConfig, api)
crowd = Open77CrowdScheduler.new(Open77CrowdLaneCatalog, Open77CrowdSpotCatalog, Open77PedestrianConfig, api)

-- ---------------------------------------------------------------------------
-- Seat holds for other resources (row B6, docs/world-interaction/b6-seating.md)
-- ---------------------------------------------------------------------------
-- The pedestrian holding a seat near a point: a seated (or returning) one at its spot, a corpse where it
-- lies, of either scheduler. Before the schedulers have indexed there is none.
local function occupantNear(bucket, x, y, z, radius)
    return seated:occupantNear(bucket, x, y, z, radius) or crowd:occupantNear(bucket, x, y, z, radius)
end

local function invoker()
    local owner = GetInvokingResource and GetInvokingResource() or nil
    if type(owner) ~= "string" or owner == "" then return nil end
    return owner
end

-- holdSeat(bucket, key, position, options?) -> true[, overlap] | nil, reason[, occupant]
--   options: radius (0.3-1.5 m, default 0.6), ttlMs (1000-600000, default 30000), force.
-- Atomic: refused with "npc_occupied" (and the occupant: npc, state, source, spot, distance) when a
-- pedestrian holds a seat within the radius, else the hold is registered or refreshed. From then on no
-- pedestrian spawns, visits or walks back within the radius until it is released, lapses or its owner
-- stops. `force` registers it anyway and returns the overlapping pedestrian second: the owner refreshes
-- a seat its player already sits on (this resource may have restarted in between).
exports("holdSeat", function(bucket, key, position, options)
    local owner = invoker()
    if not owner then return nil, "owner_unavailable" end
    local request, reason = Open77PedestrianSeatGuard.parse(bucket, key, position, options)
    if not request then return nil, reason end
    local occupant = occupantNear(request.bucket, request.x, request.y, request.z, request.radius)
    if occupant and not request.force then return nil, "npc_occupied", occupant end
    local entry, why = guard:hold(owner, request)
    if not entry then return nil, why end
    return true, occupant
end)

-- exclude(key, { x, y, z, radius, height? }) -> true | nil, reason: no pedestrian spawns, sits, visits a spot
-- or walks within `radius` metres (on the ground; `height`, default 20, above and below z) of the point, in
-- every bucket, until unexclude(key) or the caller stops. A walker already inside is retired.
exports("exclude", function(key, zone)
    local owner = invoker()
    if not owner then return nil, "owner_unavailable" end
    return exclusions:set(owner, key, zone)
end)

-- unexclude(key) -> boolean: drops the caller's own zone.
exports("unexclude", function(key)
    local owner = invoker()
    if not owner then return false end
    return exclusions:remove(owner, key)
end)

-- releaseSeat(bucket, key) -> boolean: drops the caller's own hold.
exports("releaseSeat", function(bucket, key)
    local owner = invoker()
    if not owner then return false end
    return guard:release(owner, bucket, key)
end)

-- seatOccupants(bucket, points, radius?) -> list aligned with `points` (at most 8 `{ x, y, z }`): false, or
-- the pedestrian holding a seat there. A read for prompts; `holdSeat` decides.
exports("seatOccupants", function(bucket, points, radius)
    bucket = math.tointeger(tonumber(bucket))
    if bucket == nil or type(points) ~= "table" or #points > 8 then return nil, "invalid_request" end
    radius = tonumber(radius) or Open77PedestrianSeatGuard.DEFAULT_RADIUS
    if radius ~= radius or radius < Open77PedestrianSeatGuard.MIN_RADIUS or
        radius > Open77PedestrianSeatGuard.MAX_RADIUS then
        return nil, "invalid_request"
    end
    local out = {}
    for i, point in ipairs(points) do
        local x, y, z = type(point) == "table" and tonumber(point.x), type(point) == "table" and tonumber(point.y),
            type(point) == "table" and tonumber(point.z)
        out[i] = (x and y and z) and occupantNear(bucket, x, y, z, radius) or false
    end
    return out
end)
local stopping = false
-- A fault that lasts would fill the log four times a second: the first failure of a scheduler is
-- printed, then one line a minute with the number of its failures since the previous line.
local REPORT_EVERY_S = 60
local function guarded(label)
    local failures, reportedAt = 0, nil
    return function(ok, err)
        if ok then return end
        failures = failures + 1
        local now = api.now()
        if not reportedAt or now - reportedAt >= REPORT_EVERY_S then
            print(string.format("pedestrians: %stick failed: %s (%d since the last report)",
                label, tostring(err), failures))
            failures, reportedAt = 0, now
        end
    end
end
local reportSeated, reportCrowd = guarded(""), guarded("crowd ")
CreateThread(function()
    -- Both passes spend one budget a resume: together they stay within the time (and the work the
    -- platform's instruction quota allows) of one slice between two yields.
    local budget = { work = 0, slices = 0 }
    while not stopping do
        local started = api.now()
        budget.work, budget.slices, budget.since = 0, 0, api.clock and api.clock() or nil
        playerRows = nil
        guard:sweep()
        -- An error in one pass (the instruction quota included) costs that pass, not the loop:
        -- the platform drops a thread that errors, and pedestrians would stop for good.
        reportSeated(pcall(seated.tick, seated, budget))
        reportCrowd(pcall(crowd.tick, crowd, budget))
        -- The crowd sets were copied into flat fragment arrays by the index: their ~20,000 small tables would only
        -- lengthen every major collection.
        if seated.indexed and Open77PedestrianSpotCatalog.entries then Open77PedestrianSpotCatalog.entries = nil end
        if crowd.indexed and Open77CrowdLaneCatalog.laneSpawnSet then
            Open77CrowdLaneCatalog.laneSpawnSet, Open77CrowdLaneCatalog.laneSpawnRate = nil, nil
        end
        -- The next pass starts tickMs after this one did: a pass that ran across ticks does not
        -- also wait the whole period afterwards.
        local spentMs = (api.now() - started) * 1000
        Wait(math.max(0, math.floor(Open77PedestrianConfig.tickMs - spentMs)))
    end
end)

AddEventHandler("onResourceStop", function(name)
    if name == GetCurrentResourceName() then
        stopping = true
    else
        -- A resource that held seats is gone: its players no longer sit there.
        guard:releaseOwner(name)
        exclusions:removeOwner(name)
    end
end)
-- Each scheduler ignores the NPCs it does not own.
AddEventHandler("onNpcDamaged", function(npcId, source)
    npcId = tostring(npcId)
    seated:onDamaged(npcId, source)
    crowd:onDamaged(npcId, source)
end)
AddEventHandler("onNpcDied", function(npcId)
    npcId = tostring(npcId)
    seated:onDied(npcId)
    crowd:onDied(npcId)
end)
AddEventHandler("onNpcTaskState", function(npcId, taskId, status, reason)
    npcId, taskId = tostring(npcId), tostring(taskId)
    seated:onTaskState(npcId, taskId, status)
    crowd:onTaskState(npcId, taskId, status, reason)
end)
AddEventHandler("onNpcRemoved", function(npcId)
    npcId = tostring(npcId)
    seated:onRemoved(npcId)
    crowd:onRemoved(npcId)
end)
-- A player fired (admitted firearm rounds, where the server saw it): the pedestrians around hear it, whether
-- the rounds hit anything or not, and run from the shooter. A volley is spread over many declarations: one
-- per gunfireCellM cell of a bucket each gunfireRepeatS does the scaring, the rest only finds them fleeing.
local gunfireAt, gunfireSweep = {}, 0
AddEventHandler("open77:playerGunfire", function(playerId, shot)
    local config = Open77PedestrianConfig
    if not config.panic or not config.gunfirePanic or type(shot) ~= "table" or type(shot.position) ~= "table" then return end
    local origin, bucket = shot.position, tonumber(shot.bucket) or 0
    if type(origin.x) ~= "number" or type(origin.y) ~= "number" or type(origin.z) ~= "number" or not config.buckets[bucket] then
        return
    end
    local now = api.now()
    local key = string.format("%d:%d:%d", bucket, math.floor(origin.x / config.gunfireCellM),
        math.floor(origin.y / config.gunfireCellM))
    if (gunfireAt[key] or -math.huge) > now - config.gunfireRepeatS then return end
    gunfireAt[key] = now
    if now - gunfireSweep > 30 then
        gunfireSweep = now
        for cell, at in pairs(gunfireAt) do
            if at <= now - config.gunfireRepeatS then gunfireAt[cell] = nil end
        end
    end
    local source = "player:" .. tostring(playerId)
    seated:panicNeighbours(bucket, origin, nil, config.gunfireRadiusM, source)
    crowd:panicNeighbours(bucket, origin, nil, config.gunfireRadiusM, source)
end)
-- A drawn weapon scares the walkers that come close (crowd.lua brandish); bare fists are no weapon.
AddEventHandler("onPlayerWeaponChanged", function(playerId, slot, record, drawn)
    local armed = tostring(drawn) == "true" and not tostring(record or ""):lower():find("fists", 1, true)
    crowd:setArmed(tonumber(playerId), tonumber(slot), armed)
end)
-- The shooter's client forwards its own hits (client/main.lua); the server prices them.
RegisterNetEvent("open77_pedestrians:hit", function(payload)
    local player = tonumber(source)
    if player == nil or player <= 0 or type(payload) ~= "table" then return end
    local npcId = tostring(payload.npcId)
    seated:onHit(npcId, player)
    crowd:onHit(npcId, player)
end)

RegisterCommand("pedestrians.status", function(source, _, raw)
    local state = seated:status()
    output(source, raw, true, string.format(
        "pedestrians enabled=%s spots=%d entries=%d profiles=%d disabledSpots=%d slices=%d groups=%d share=%d",
        tostring(state.enabled), state.spots, state.entries, state.profiles, state.disabledSpots, state.slices,
        state.groups, state.share))
    for bucket, counts in pairs(state.active) do
        output(source, raw, true, string.format(
            "pedestrians bucket=%s seated=%d panicking=%d cowering=%d returning=%d dead=%d", tostring(bucket),
            counts.seated, counts.panicking, counts.cowering, counts.returning, counts.dead))
    end
    output(source, raw, true, string.format("pedestrians cooldowns=%d", state.cooldowns))
    for reason, count in pairs(state.failures) do
        output(source, raw, true, string.format("pedestrians failure=%s count=%d", reason, count))
    end
    local walking = crowd:status()
    output(source, raw, true, string.format(
        "pedestrians crowd enabled=%s lanes=%d points=%d spots=%d slices=%d",
        tostring(walking.enabled), walking.lanes, walking.points, walking.spots, walking.slices))
    for bucket, counts in pairs(walking.active) do
        output(source, raw, true, string.format(
            "pedestrians crowd bucket=%s walking=%d seated=%d panicking=%d dead=%d", tostring(bucket),
            counts.walking, counts.seated, counts.panicking, counts.dead))
    end
    output(source, raw, true, string.format("pedestrians crowd cooldowns=%d", walking.cooldowns))
    output(source, raw, true, string.format("pedestrians crowd fragments=%d density=%.2f overflowRetired=%d",
        walking.fragments, walking.density, walking.overflowRetired))
    for bucket, period in pairs(walking.periods) do
        output(source, raw, true, string.format("pedestrians crowd bucket=%s period=%s", tostring(bucket),
            ({ "morning", "day", "evening", "night" })[period] or tostring(period)))
    end
    for id, want in pairs(walking.wants) do
        output(source, raw, true, string.format("pedestrians crowd player=%s want=%d", tostring(id), want))
    end
    for reason, count in pairs(walking.failures) do
        output(source, raw, true, string.format("pedestrians crowd failure=%s count=%d", reason, count))
    end
end, true)
RegisterCommand("pedestrians.seats", function(source, _, raw)
    local holds = guard:list()
    output(source, raw, true, string.format("pedestrians seat holds=%d", #holds))
    for _, hold in ipairs(holds) do
        output(source, raw, true, string.format(
            "pedestrians seat owner=%s bucket=%d key=%s at=%.3f,%.3f,%.3f radius=%.2f remainingMs=%d",
            hold.owner, hold.bucket, hold.key, hold.x, hold.y, hold.z, hold.radius, hold.remainingMs))
    end
    for reason, count in pairs(seated:status().failures) do
        if reason == "seat_held" then
            output(source, raw, true, string.format("pedestrians seat returnsDiverted=%d", count))
        end
    end
end, true)
RegisterCommand("pedestrians.reset", function(source, _, raw)
    seated:reset()
    crowd:reset()
    output(source, raw, true, "pedestrians reset")
end, true)
RegisterCommand("pedestrians.enable", function(source, args, raw)
    if args.n ~= 1 or (args[1] ~= "on" and args[1] ~= "off") then
        return output(source, raw, false, "usage: pedestrians.enable <on|off>")
    end
    seated:setEnabled(args[1] == "on")
    output(source, raw, true, "pedestrians enabled=" .. tostring(args[1] == "on"))
end, true)
RegisterCommand("pedestrians.crowd", function(source, args, raw)
    if args.n ~= 1 or (args[1] ~= "on" and args[1] ~= "off") then
        return output(source, raw, false, "usage: pedestrians.crowd <on|off>")
    end
    crowd:setEnabled(args[1] == "on")
    output(source, raw, true, "pedestrians crowd enabled=" .. tostring(args[1] == "on"))
end, true)
RegisterCommand("pedestrians.density", function(source, args, raw)
    local factor = args.n == 1 and tonumber(args[1]) or nil
    if not factor or factor < 0 or factor > 10 then
        return output(source, raw, false, "usage: pedestrians.density <0..10> (1 = the game's own crowd)")
    end
    crowd:setDensity(factor)
    output(source, raw, true, string.format("pedestrians crowd density=%.2f", factor))
end, true)
-- Live switches for the open77_pedestrians_mortal / _panic convars (which only seed them at start).
for name, apply in pairs({ mortal = "setMortal", panic = "setPanic" }) do
    RegisterCommand("pedestrians." .. name, function(source, args, raw)
        if args.n ~= 1 or (args[1] ~= "on" and args[1] ~= "off") then
            return output(source, raw, false, "usage: pedestrians." .. name .. " <on|off>")
        end
        seated[apply](seated, args[1] == "on")
        crowd[apply](crowd, args[1] == "on")
        output(source, raw, true, "pedestrians " .. name .. "=" .. tostring(args[1] == "on"))
    end, true)
end

-- NCPD holds belong to the same resource that owns the pedestrian and its route.
local ncpdHolds = {}
local ncpdPrefix = "open77_traffic:ncpd:"

local function deskOfficer(player)
    local ok, allowed = pcall(function() return exports.ewgc_ncpd_precincts:isSwornOnDuty(player) end)
    if not ok or not allowed then return end
    local life = Open77.players.getLifeState(player)
    if not life or tostring(life.phase):lower() ~= "alive" then return end
    return Open77.players.position(player)
end

local function custodyState(hold)
    local bag = Open77.state.entity("npc", hold.id)
    if bag then
        bag:set("ncpdCustodyOfficer", hold.walker.ncpdHold and hold.officer or nil)
        bag:set("ncpdEscorting", hold.escorting == true)
        bag:set("ncpdCustodyInVehicle", hold.vehicleId ~= nil)
        bag:set("ncpdStreetCuffed", hold.walker.ncpdHold ~= nil and hold.cuffed == true)
        bag:set("ncpdStreetArrested", hold.walker.ncpdHold ~= nil and hold.arrested == true)
        bag:set("ncpdStreetSearched", hold.walker.ncpdHold ~= nil and hold.searched == true)
        bag:set("ncpdStreetActiveWarrant", hold.walker.ncpdHold ~= nil and hold.wanted == true)
    end
end

local function endEscort(hold)
    if not hold.escorting then return end
    hold.escorting = false
    local follow = hold.followTask
    hold.followTask, hold.doorRetries, hold.escortFarSince = nil, nil, nil
    if follow then api.cancel(hold.id, follow, "ncpd_escort_ended") end
    Open77.npcs.setAIEnabled(tonumber(hold.id), false)
    api.setAiMode(hold.id, "frozen")
    hold.nextFacingAt = nil
    custodyState(hold)
    TriggerClientEvent(ncpdPrefix .. "escortState", hold.officer, false)
end

local function releaseHold(hold)
    if hold.seatTask then api.cancel(hold.id, hold.seatTask, "ncpd_release") end
    hold.vehicleId, hold.seatTask = nil, nil
    endEscort(hold)
    ncpdHolds[hold.officer] = nil
    local walker = hold.walker
    walker.ncpdHold = nil
    custodyState(hold)
    if crowd.walkers[hold.id] ~= walker or not api.alive(hold.id) then return end
    local pos = api.position(hold.id)
    if pos then walker.x, walker.y, walker.z = pos.x, pos.y, pos.z end
    Open77.npcs.setBehavior(tonumber(hold.id), {observerReplay = true})
    Open77.npcs.setAIEnabled(tonumber(hold.id), true)
    api.setAiMode(hold.id, "tasks")
    crowd:walk(walker, false, "ncpd_release")
end

local function replyOfficer(player, message)
    TriggerClientEvent("chat:addMessage", player, {type="system", author="NCPD", text=message})
end

local warrantStoreReady = false
CreateThread(function()
    local ok, reason = pcall(function()
        MySQL.update.await([[CREATE TABLE IF NOT EXISTS ncpd_warrants (
            subject VARCHAR(100) PRIMARY KEY, active TINYINT NOT NULL DEFAULT 0)]])
        MySQL.update.await([[CREATE TABLE IF NOT EXISTS ncpd_subjects (
            subject VARCHAR(100) PRIMARY KEY, name VARCHAR(100) NOT NULL, INDEX(name)
        ) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci]])
    end)
    warrantStoreReady = ok
    if not ok then print("[NCPD] Warrant storage unavailable: " .. tostring(reason)) end
end)

local function subjectFor(walker)
    if not walker.ncpdSubject then
        local first = {"Marcus", "David", "Vera", "Judy", "Alex", "Rosa"}
        local last = {"Rivera", "Morgan", "Chen", "Vega", "Reyes", "Park"}
        walker.ncpdSubject = {
            subject = "NPC-" .. math.floor(Open77.time.unix()) .. "-" .. walker.npc,
            name = first[math.random(#first)] .. " " .. last[math.random(#last)],
        }
    end
    return walker.ncpdSubject
end

local function stillWithPedestrian(hold)
    local point = deskOfficer(hold.officer)
    local npc = Open77.npcs.get(hold.id)
    return ncpdHolds[hold.officer] == hold and point and npc and api.alive(hold.id)
        and (point.bucket or 0) == hold.walker.bucket
        and (npc.x-point.x)^2 + (npc.y-point.y)^2 + (npc.z-point.z)^2 <= 5^2
end

local function sendDossier(player, subject, wanted, npc)
    TriggerClientEvent(ncpdPrefix .. "open", player, {message="Pedestrian record",
        npc=npc, dossier={subject=subject.subject, name=subject.name, wanted=wanted}})
end

local function checkCustody(hold, action)
    if hold.checking then return end
    if action ~= "identify" and not hold.identified then
        return replyOfficer(hold.officer, "Request the pedestrian's ID first.")
    end
    local player = hold.officer
    local subject = subjectFor(hold.walker)
    if action == "identify" then
        hold.identified = true
        TriggerClientEvent(ncpdPrefix .. "streetAccess", player, hold.id, true, hold.wanted)
        sendDossier(player, subject, hold.wanted, hold.id)
    end
    if not warrantStoreReady then return replyOfficer(player, "Warrant records are unavailable.") end
    hold.checking = true
    CreateThread(function()
        local ok, rows = pcall(function()
            MySQL.update.await("INSERT IGNORE INTO ncpd_subjects (subject, name) VALUES (?, ?)", {subject.subject, subject.name})
            return MySQL.query.await("SELECT active FROM ncpd_warrants WHERE subject = ? LIMIT 1", {subject.subject})
        end)
        hold.checking = false
        if not stillWithPedestrian(hold) then return end
        if not ok or type(rows) ~= "table" then return replyOfficer(player, "Warrant records are unavailable.") end
        hold.wanted = rows[1] ~= nil and tonumber(rows[1].active) == 1
        custodyState(hold)
        TriggerClientEvent(ncpdPrefix .. "streetAccess", player, hold.id, true, hold.wanted)
        if action == "identify" then return end
        if action == "lookup" then return sendDossier(player, subject, hold.wanted, hold.id) end
        if not hold.wanted then return replyOfficer(player, "No active warrant for this pedestrian.") end
        hold.cuffed = true
        if action == "menuArrest" then hold.arrested = true end
        custodyState(hold)
        TriggerClientEvent(ncpdPrefix .. "restrained", player)
        replyOfficer(player, hold.arrested and "Pedestrian placed under arrest. Use Escort suspect to move them."
            or "Pedestrian restrained.")
    end)
end

local lastMdtRead = {}
local function readMdt(player, lookup, callback)
    if not player or player <= 0 or not deskOfficer(player) then return end
    local now = GetGameTimer()
    if lastMdtRead[player] and now - lastMdtRead[player] < 400 then return end
    lastMdtRead[player] = now
    CreateThread(function()
        local ok, rows
        if warrantStoreReady then ok, rows = pcall(lookup) end
        if deskOfficer(player) then callback(ok and rows or nil) end
    end)
end

RegisterNetEvent(ncpdPrefix .. "warrantListRequest", function(cursor)
    local player = tonumber(source)
    cursor = cursor == nil and "" or cursor
    if type(cursor) ~= "string" or #cursor > 100 then return end
    readMdt(player, function()
        return MySQL.query.await([[SELECT w.subject, s.name FROM ncpd_warrants w
            LEFT JOIN ncpd_subjects s ON s.subject = w.subject
            WHERE w.active = 1 AND w.subject > ? ORDER BY w.subject LIMIT 26]], {cursor})
    end, function(rows)
        if not rows then return TriggerClientEvent(ncpdPrefix .. "warrantList", player, {error="Warrant records unavailable."}) end
        local nextPage
        if #rows > 25 then rows[26] = nil; nextPage = rows[25].subject end
        for _, row in ipairs(rows) do row.kind = row.subject:match("^NPC%-") and "NPC" or "Player" end
        TriggerClientEvent(ncpdPrefix .. "warrantList", player, {items=rows, cursor=nextPage})
    end)
end)

RegisterNetEvent(ncpdPrefix .. "subjectRequest", function(query)
    local player = tonumber(source)
    if type(query) ~= "string" or #query == 0 or #query > 100 then return end
    readMdt(player, function()
        return MySQL.query.await([[SELECT s.subject, s.name, w.active FROM ncpd_subjects s
            LEFT JOIN ncpd_warrants w ON w.subject = s.subject
            WHERE s.subject = ? OR s.name = ? ORDER BY (s.subject = ?) DESC, s.subject LIMIT 2]], {query, query, query})
    end, function(rows)
        if not rows then return replyOfficer(player, "Warrant records unavailable.") end
        if not rows[1] then return replyOfficer(player, "No matching subject record.") end
        if rows[2] and rows[1].subject ~= query then return replyOfficer(player, "Multiple subjects share that name. Use the subject ID.") end
        sendDossier(player, rows[1], tonumber(rows[1].active) == 1)
    end)
end)
AddEventHandler("onPlayerDisconnected", function(player)
    player = tonumber(player)
    if player then lastMdtRead[player] = nil end
end)

RegisterCommand("ncpdwarrant", function(source, args)
    local player = tonumber(source)
    if not player or player <= 0 or Open77.acl.isAllowed(player, "command.admin") ~= true then return end
    local subject, action = args[1], args[2]
    if type(subject) ~= "string" or #subject > 100 or not subject:match("^NPC%-%d+%-%d+$")
        or (action ~= "on" and action ~= "off") then
        return replyOfficer(player, "Usage: /ncpdwarrant <NPC subject ID> <on|off>")
    end
    if not warrantStoreReady then return replyOfficer(player, "Warrant records are unavailable.") end
    CreateThread(function()
        local ok = pcall(function()
            MySQL.update.await([[INSERT INTO ncpd_warrants (subject, active) VALUES (?, ?)
                ON DUPLICATE KEY UPDATE active = VALUES(active)]], {subject, action == "on" and 1 or 0})
        end)
        replyOfficer(player, ok and ("Warrant " .. action .. " for " .. subject .. ".") or "Could not update warrant.")
    end)
end, false)

RegisterCommand("ncpd", function(source, args)
    local player = tonumber(source)
    if not player or player <= 0 then return end
    if args[1] == "duty" then
        if args[2] ~= "on" and args[2] ~= "off" then
            return replyOfficer(player, "Usage: /ncpd duty on or /ncpd duty off")
        end
        local ok = pcall(function()
            return exports.ewgc_ncpd_precincts:setCommandDuty(player, args[2] == "on")
        end)
        if not ok then return replyOfficer(player, "The NCPD duty service is unavailable.") end
        return
    end
    if not deskOfficer(player) then return replyOfficer(player, "Go on duty with /ncpd duty on.") end
    if not args[1] or args[1] == "menu" then TriggerClientEvent(ncpdPrefix .. "open", player, {}) end
end, true)

local function changeCustodySeat(hold, point, npc, enter)
    if hold.seatTask then return end
    if not hold.escortBody then return replyOfficer(hold.officer, "Start escorting this pedestrian first.") end
    local id = tonumber(hold.id)
    local vehicleId, task, reason
    if enter then
        if hold.vehicleId then return end
        local bestDistance, bestSeat = 6^2, nil
        for _, candidate in ipairs(Open77.vehicles.nearby(point, 6, {bucket=hold.walker.bucket, limit=16}) or {}) do
            local vehicle = Open77.vehicles.get(candidate.id)
            local spot = vehicle and vehicle.position
            if spot and not vehicle.destroyed and not vehicle.locked
                and (spot.x-npc.x)^2 + (spot.y-npc.y)^2 + (spot.z-npc.z)^2 <= 6^2 then
                local occupied = {}
                for _, occupant in ipairs(vehicle.occupants or {}) do
                    local seat = tonumber(occupant.seat)
                    if seat then occupied[seat] = true end
                end
                local distance = (spot.x-point.x)^2 + (spot.y-point.y)^2 + (spot.z-point.z)^2
                if distance < bestDistance then
                    for _, seat in ipairs({1, 2, 0}) do
                        if not occupied[seat] then
                            vehicleId, bestDistance, bestSeat = candidate.id, distance, seat
                            break
                        end
                    end
                end
            end
        end
        if not vehicleId then return replyOfficer(hold.officer, "No nearby unlocked vehicle with a passenger seat.") end
        endEscort(hold)
        api.setAiMode(id, "tasks")
        Open77.npcs.setAIEnabled(id, true)
        task, reason = Open77.npcs.tasks.enterVehicle(id, vehicleId, bestSeat, {timeoutMs=12000})
    else
        vehicleId = hold.vehicleId
        if not vehicleId then return end
        api.setAiMode(id, "tasks")
        Open77.npcs.setAIEnabled(id, true)
        task, reason = Open77.npcs.tasks.exitVehicle(id, vehicleId)
    end
    if not task then
        Open77.npcs.setAIEnabled(id, false)
        api.setAiMode(id, "frozen")
        return replyOfficer(hold.officer, "Vehicle interaction refused: " .. tostring(reason))
    end
    hold.seatTask, hold.seatVehicle, hold.seatEntering = task, vehicleId, enter
end

local prisonIntake, searchPoint, prisonReady, savingPrisonIntake
local prisonIntakeRadius = 5
local searchRadius = 3

local function withinPoint(point, intake, radius)
    return intake and point and (point.bucket or 0) == 0
        and (point.x-intake.x)^2 + (point.y-intake.y)^2 + (point.z-intake.z)^2 <= radius^2
end

local function publishPrisonIntake(point)
    prisonIntake = point
    Open77.state.global:set("ewgcNcpdPrisonIntake", point)
end

CreateThread(function()
    local ok, rows = pcall(function()
        MySQL.update.await([[CREATE TABLE IF NOT EXISTS ewgc_prison_intake (
            id INT PRIMARY KEY, x DOUBLE NOT NULL, y DOUBLE NOT NULL, z DOUBLE NOT NULL)]])
        MySQL.update.await([[CREATE TABLE IF NOT EXISTS ewgc_prison_bookings (
            subject VARCHAR(100) PRIMARY KEY, subject_name VARCHAR(255) NOT NULL,
            officer_id VARCHAR(128) NOT NULL, officer_name VARCHAR(255) NOT NULL,
            booked_at DATETIME(3) NOT NULL) CHARACTER SET utf8mb4]])
        return MySQL.query.await("SELECT id,x,y,z FROM ewgc_prison_intake WHERE id IN (1,2)")
    end)
    prisonReady = ok and type(rows) == "table"
    if not prisonReady then
        print("[NCPD] Prison intake storage unavailable: " .. tostring(rows))
        return
    end
    for _, row in ipairs(rows) do
        local x, y, z = tonumber(row.x), tonumber(row.y), tonumber(row.z)
        if x and y and z then
            if tonumber(row.id) == 1 then publishPrisonIntake({x=x,y=y,z=z}) end
            if tonumber(row.id) == 2 then
                searchPoint = {x=x,y=y,z=z}
                Open77.state.global:set("ewgcNcpdSearchPoint", searchPoint)
            end
        end
    end
end)

local function saveCustodyPoint(source, id)
    local player = tonumber(source)
    if not player or player <= 0 or Open77.acl.isAllowed(player, "command.admin") ~= true then return end
    local point = Open77.players.position(player)
    if not point or (point.bucket or 0) ~= 0 then return replyOfficer(player, "Stand at the setup location in Night City.") end
    if not prisonReady then return replyOfficer(player, "Custody location storage is unavailable.") end
    if savingPrisonIntake then return replyOfficer(player, "A custody location is already being saved.") end
    savingPrisonIntake = true
    local ok, result = pcall(function()
        return MySQL.update.await([[INSERT INTO ewgc_prison_intake (id,x,y,z) VALUES (?,?,?,?)
            ON DUPLICATE KEY UPDATE x=VALUES(x),y=VALUES(y),z=VALUES(z)]], {id,point.x,point.y,point.z})
    end)
    savingPrisonIntake = false
    if not ok or result == nil or result == false then return replyOfficer(player, "Could not save custody location.") end
    local saved = {x=point.x,y=point.y,z=point.z}
    if id == 1 then
        publishPrisonIntake(saved)
        replyOfficer(player, "Prison intake point saved.")
    else
        searchPoint = saved
        Open77.state.global:set("ewgcNcpdSearchPoint", saved)
        replyOfficer(player, "PD contraband search point saved.")
    end
end

RegisterCommand("pdprisonset", function(source) saveCustodyPoint(source, 1) end, false)
RegisterCommand("pdsearchset", function(source) saveCustodyPoint(source, 2) end, false)

local function atPoliceSearchPoint(officerPoint, subjectPoint)
    return withinPoint(officerPoint, searchPoint, searchRadius) and withinPoint(subjectPoint, searchPoint, searchRadius)
end

local function searchContraband(hold, point, npc)
    if not atPoliceSearchPoint(point, {x=npc.x,y=npc.y,z=npc.z,bucket=hold.walker.bucket}) then
        return replyOfficer(hold.officer, "Both of you must be within 3 m of the PD search point.")
    end
    if not hold.arrested or not hold.cuffed or hold.vehicleId or hold.seatTask then
        return replyOfficer(hold.officer, "Arrest the pedestrian and have them stand outside the vehicle before searching.")
    end
    if not hold.searched then
        endEscort(hold)
        if hold.walker.contraband == nil then
            hold.walker.contraband = math.random(4) == 1 and "unregistered access chip" or false
        end
        hold.searched = true
        custodyState(hold)
    end
    local item = hold.walker.contraband
    replyOfficer(hold.officer, item and ("Search complete. Found: " .. item .. ".") or "Search complete. No contraband found.")
end

local playerSearches, equipmentSearches = {}, {}
local flaggedSearchItems = {["Items.GrenadeFragRegular"] = "frag grenade"}

RegisterNetEvent(ncpdPrefix .. "searchPlayer", function(rawTarget)
    local officer, target = tonumber(source), math.tointeger(tonumber(rawTarget))
    if not officer or officer <= 0 or not target or target <= 0 or officer == target then return end
    local point = deskOfficer(officer)
    if not point then return end
    if not atPoliceSearchPoint(point, Open77.players.position(target)) then
        return replyOfficer(officer, "Both of you must be within 3 m of the PD search point.")
    end
    local state, reason = Open77.playerInteractions.request(officer, target, "custom",
        {consent=true, startDistance=2, breakDistance=3, durationMs=1500})
    if not state then return replyOfficer(officer, "Search request refused: " .. tostring(reason)) end
    playerSearches[state.id] = {officer=officer, target=target}
    replyOfficer(target, "An NCPD officer requested a contraband search. Accept or decline the interaction.")
end)

AddEventHandler("onPlayerInteractionCancelled", function(state)
    playerSearches[state.id] = nil
end)

AddEventHandler("onPlayerInteractionCompleted", function(state)
    local search = playerSearches[state.id]
    playerSearches[state.id] = nil
    if not search then return end
    if not atPoliceSearchPoint(deskOfficer(search.officer), Open77.players.position(search.target)) then return end
    if type(Open77.weapons.requestGadgets) ~= "function" then
        return replyOfficer(search.officer, "Player equipment search is unavailable.")
    end
    local request, reason = Open77.weapons.requestGadgets(search.target)
    if not request then return replyOfficer(search.officer, "Equipment search refused: " .. tostring(reason)) end
    local id = tostring(request)
    search.officerIdentity, search.targetIdentity = GetPlayerIdentifier(search.officer), GetPlayerIdentifier(search.target)
    if not search.officerIdentity or not search.targetIdentity then return end
    equipmentSearches[id] = search
    SetTimeout(12000, function() if equipmentSearches[id] == search then equipmentSearches[id] = nil end end)
end)

AddEventHandler("open77:weapons:completed", function(player, request, operation, accepted, _, rows)
    local key = tostring(request)
    local search = equipmentSearches[key]
    if not search or tonumber(player) ~= search.target or operation ~= "gadgets" then return end
    equipmentSearches[key] = nil
    if GetPlayerIdentifier(search.officer) ~= search.officerIdentity
        or GetPlayerIdentifier(search.target) ~= search.targetIdentity
        or not atPoliceSearchPoint(deskOfficer(search.officer), Open77.players.position(search.target)) then return end
    if accepted ~= true or type(rows) ~= "table" then
        return replyOfficer(search.officer, "The player's equipment could not be verified.")
    end
    local found = {}
    for _, row in ipairs(rows) do
        local label = flaggedSearchItems[row.record]
        if label and (tonumber(row.quantity) or 0) > 0 then found[label] = true end
    end
    local labels = {}
    for label in pairs(found) do labels[#labels + 1] = label end
    table.sort(labels)
    replyOfficer(search.officer, #labels > 0 and ("Player search complete. Flagged equipment: " .. table.concat(labels, ", ") .. ".")
        or "Player search complete. No flagged equipment found.")
end)

local function bookPedestrian(hold, point, npc)
    local player = hold.officer
    if hold.booking then return end
    if not hold.arrested or not hold.cuffed or not hold.identified or hold.vehicleId or hold.seatTask then
        return replyOfficer(player, "Bring an identified, arrested pedestrian to intake on foot.")
    end
    if not hold.searched then return replyOfficer(player, "Search the pedestrian for contraband before booking.") end
    if not prisonReady or not prisonIntake then return replyOfficer(player, "Prison intake is unavailable.") end
    local inmatePoint = {x=npc.x,y=npc.y,z=npc.z,bucket=hold.walker.bucket}
    if not withinPoint(point, prisonIntake, prisonIntakeRadius) or not withinPoint(inmatePoint, prisonIntake, prisonIntakeRadius) then
        return replyOfficer(player, "Both you and the pedestrian must be within 5 m of intake.")
    end
    local officerId = GetPlayerIdentifier(player)
    if not officerId then return replyOfficer(player, "Your officer identity is unavailable.") end
    hold.booking = true
    endEscort(hold)
    local subject = subjectFor(hold.walker)
    local ok, result = pcall(function()
        local written = MySQL.update.await([[INSERT INTO ewgc_prison_bookings
            (subject,subject_name,officer_id,officer_name,booked_at)
            SELECT w.subject,?,?,?,UTC_TIMESTAMP(3) FROM ncpd_warrants w
            WHERE w.subject=? AND w.active=1
            ON DUPLICATE KEY UPDATE subject=VALUES(subject)]],
            {subject.name,officerId,Open77.players.name(player) or "Unknown officer",subject.subject})
        if written == nil or written == false then return nil end
        return MySQL.query.await([[SELECT b.subject FROM ewgc_prison_bookings b
            JOIN ncpd_warrants w ON w.subject=b.subject AND w.active=1
            WHERE b.subject=? LIMIT 1]], {subject.subject})
    end)
    hold.booking = nil
    if ncpdHolds[player] ~= hold then return end
    if not ok or type(result) ~= "table" then
        return replyOfficer(player, "Booking could not be verified. The pedestrian remains in custody.")
    end
    if not result[1] then
        hold.wanted = false
        custodyState(hold)
        return replyOfficer(player, "An active arrest warrant is required for prison intake.")
    end
    if api.alive(hold.id) and not api.remove(tonumber(hold.id)) then
        return replyOfficer(player, "Booking saved, but intake could not collect the pedestrian. Try booking again.")
    end
    ncpdHolds[player], hold.walker.ncpdHold = nil, nil
    replyOfficer(player, subject.name .. " booked into prison (" .. subject.subject .. ").")
end

RegisterNetEvent(ncpdPrefix .. "streetRequest", function(action, rawId)
    if action ~= "engage" and action ~= "startEscort" and action ~= "stopEscort"
        and action ~= "releaseCustody" and action ~= "release" and action ~= "identify"
        and action ~= "lookup" and action ~= "menuArrest" and action ~= "cuff"
        and action ~= "placeVehicle" and action ~= "removeVehicle" and action ~= "bookPrison" and action ~= "searchContraband" then return end
    local player, npcId = tonumber(source), math.tointeger(tonumber(rawId))
    if not player or player <= 0 or not npcId or npcId <= 0 then return end
    local id = tostring(npcId)
    local point, walker = deskOfficer(player), crowd.walkers[id]
    local npc = walker and Open77.npcs.get(id)
    if not point or not npc or not api.alive(id) or (point.bucket or 0) ~= walker.bucket then return end
    if (npc.x-point.x)^2 + (npc.y-point.y)^2 + (npc.z-point.z)^2 > 5^2 then
        return replyOfficer(player, "Move closer to the pedestrian.")
    end
    local hold = ncpdHolds[player]
    if hold and hold.booking then return end
    if action == "engage" then
        if hold and hold.id == id then return end
        if walker.ncpdHold or walker.state ~= "walking" then return replyOfficer(player, "This pedestrian cannot be stopped right now.") end
        if not Open77.npcs.setAIEnabled(npcId, false) then return replyOfficer(player, "Could not suspend pedestrian AI.") end
        if not api.setAiMode(id, "frozen") then
            Open77.npcs.setAIEnabled(npcId, true)
            return replyOfficer(player, "Could not stop this pedestrian.")
        end
        if hold then releaseHold(hold) end
        hold = {id=id, officer=player, walker=walker}
        ncpdHolds[player], walker.ncpdHold = hold, hold
        local replayDisabled, replayReason = Open77.npcs.setBehavior(npcId, {observerReplay = false})
        if not replayDisabled then print("[NCPD] Could not disable crowd replay: " .. tostring(replayReason)) end
        local task = walker.task
        walker.task, walker.visitsAt = nil, nil
        if task then api.cancel(id, task, "ncpd_hold") end
        custodyState(hold)
        replyOfficer(player, "Pedestrian stopped.")
    elseif hold and hold.id == id then
        if action == "bookPrison" then return bookPedestrian(hold, point, npc) end
        if action == "searchContraband" then return searchContraband(hold, point, npc) end
        if action == "placeVehicle" or action == "removeVehicle" then
            return changeCustodySeat(hold, point, npc, action == "placeVehicle")
        end
        if hold.seatTask or hold.vehicleId then return end
        if action == "identify" or action == "lookup" or action == "menuArrest" or action == "cuff" then
            checkCustody(hold, action)
        elseif action == "startEscort" and not hold.escorting then
            local follow, reason
            if not hold.escortBody then
                local subject = subjectFor(walker)
                local replacement, spawnReason = Open77.npcs.create({
                    record = npc.record, appearance = npc.appearance,
                    position = {x=npc.x, y=npc.y, z=npc.z}, yaw = npc.yaw or 0,
                    bucket = walker.bucket, aiMode = Open77.npcs.ai.tasks,
                    damagePolicy = npc.damagePolicy or Open77.npcs.damage.mortal,
                    health = npc.health, maxHealth = npc.maxHealth,
                    behavior = {aiEnabled=true, combatEnabled=false, perceptionEnabled=false, voiceEnabled=false},
                })
                if not replacement then return replyOfficer(player, "Could not prepare escort: " .. tostring(spawnReason)) end
                follow, reason = Open77.npcs.tasks.follow(replacement, {type="player", id=player},
                    {speed="walk", distance=1.5, timeoutMs=0, onTargetLost="wait"})
                if not follow then
                    api.remove(replacement)
                    return replyOfficer(player, "Could not start escort: " .. tostring(reason))
                end
                local replacementId = tostring(replacement)
                crowd.walkers[id] = nil
                if not api.remove(npcId) then
                    crowd.walkers[id] = walker
                    api.remove(replacement)
                    return replyOfficer(player, "Could not replace the crowd body for escort.")
                end
                walker.npc, walker.nid, walker.ncpdSubject = replacementId, tonumber(replacement), subject
                crowd.walkers[replacementId] = walker
                hold.id, hold.escortBody = replacementId, true
                api.markStreet(replacementId)
                if hold.identified then
                    TriggerClientEvent(ncpdPrefix .. "streetAccess", player, replacementId, true, hold.wanted == true)
                end
            else
                follow, reason = Open77.npcs.tasks.follow(npcId, {type="player", id=player},
                    {speed="walk", distance=1.5, timeoutMs=0, onTargetLost="wait"})
                if not follow then return replyOfficer(player, "Could not start escort: " .. tostring(reason)) end
                if not api.setAiMode(id, "tasks") or not Open77.npcs.setAIEnabled(npcId, true) then
                    api.cancel(id, follow, "ncpd_escort_failed")
                    api.setAiMode(id, "frozen")
                    return replyOfficer(player, "Could not resume pedestrian movement.")
                end
            end
            hold.followTask, hold.escorting = follow, true
            custodyState(hold)
            TriggerClientEvent(ncpdPrefix .. "escortState", player, true)
            replyOfficer(player, "Escort started. Press E to stop.")
        elseif action == "stopEscort" then endEscort(hold)
        elseif action == "release" or action == "releaseCustody" then releaseHold(hold) end
    end
end)

AddEventHandler("onNpcTaskState", function(npcId, taskId, status, reason)
    if status ~= "success" and status ~= "failure" and status ~= "interrupted" and status ~= "cancelled" then return end
    local walker = crowd.walkers[tostring(npcId)]
    local hold = walker and walker.ncpdHold
    if hold and hold.seatTask and tostring(taskId) == tostring(hold.seatTask) then
        if status == "success" then
            hold.vehicleId = hold.seatEntering and hold.seatVehicle or nil
            replyOfficer(hold.officer, hold.vehicleId and "Pedestrian seated." or "Pedestrian removed from vehicle.")
        else
            replyOfficer(hold.officer, "Vehicle interaction failed: " .. tostring(reason or status))
        end
        hold.seatTask, hold.seatVehicle, hold.seatEntering = nil, nil, nil
        if not hold.vehicleId then
            Open77.npcs.setAIEnabled(tonumber(hold.id), false)
            api.setAiMode(hold.id, "frozen")
        end
        custodyState(hold)
        return
    end
    if status ~= "success" and hold and hold.followTask and tostring(taskId) == tostring(hold.followTask) then
        hold.followTask = nil
        if status == "failure" and reason == "path_blocked" and (hold.doorRetries or 0) < 3 then
            hold.doorRetries = (hold.doorRetries or 0) + 1
            if hold.doorRetries == 1 then
                replyOfficer(hold.officer, "Escort waiting for a clear path. Hold the door open and stay nearby.")
            end
            SetTimeout(1000, function()
                if ncpdHolds[hold.officer] ~= hold or not hold.escorting or hold.followTask then return end
                local task, refusal = Open77.npcs.tasks.follow(tonumber(hold.id), {type="player", id=hold.officer},
                    {speed="walk", distance=1.5, timeoutMs=0, onTargetLost="wait"})
                if task then hold.followTask = task
                else
                    endEscort(hold)
                    replyOfficer(hold.officer, "Escort stopped: " .. tostring(refusal))
                end
            end)
            return
        end
        endEscort(hold)
        replyOfficer(hold.officer, "Escort stopped: " .. tostring(reason or status))
    end
end)

RegisterNetEvent("open77_pedestrians:escortInput", function(_, cancel)
    local player = tonumber(source)
    local hold = player and ncpdHolds[player]
    if hold and hold.escorting and cancel == true then
        endEscort(hold)
        replyOfficer(player, "Escort ended.")
    end
end)

CreateThread(function()
    while true do
        Wait(200)
        for _, hold in pairs(ncpdHolds) do
            local point = deskOfficer(hold.officer)
            local npc = Open77.npcs.get(hold.id)
            local valid = point and npc and api.alive(hold.id) and (point.bucket or 0) == hold.walker.bucket
            local gap = valid and (point.x-npc.x)^2 + (point.y-npc.y)^2 + (point.z-npc.z)^2
            if hold.booking then
                -- Keep custody stable until the database acknowledges intake.
            elseif not valid or (not hold.escorting and not hold.vehicleId and not hold.seatTask and gap > 8^2) then
                releaseHold(hold)
            elseif hold.escorting then
                local now = Open77.time.monotonic()
                if gap > 15^2 then
                    hold.escortFarSince = hold.escortFarSince or now
                    if now - hold.escortFarSince >= 4 then
                        releaseHold(hold)
                        replyOfficer(hold.officer, "Escort ended because the pedestrian fell too far behind.")
                    end
                else
                    hold.escortFarSince = nil
                end
            elseif not hold.escortBody and not hold.escorting
                and Open77.time.monotonic() >= (hold.nextFacingAt or 0) then
                hold.nextFacingAt = Open77.time.monotonic() + 0.5
                local dx, dy = point.x - npc.x, point.y - npc.y
                if dx^2 + dy^2 > 0.01 then
                    local yaw = math.deg(math.atan(-dx, dy)) % 360
                    if math.abs((yaw - (npc.yaw or 0) + 180) % 360 - 180) >= 8 then
                        local applied, reason = Open77.npcs.setTransform(tonumber(hold.id), {
                            position = {x=npc.x, y=npc.y, z=npc.z}, yaw = yaw,
                        })
                        if not applied and not hold.facingRefusal then
                            hold.facingRefusal = true
                            print("[NCPD] Stopped pedestrian turn refused: " .. tostring(reason))
                        end
                    end
                end
            end
        end
    end
end)