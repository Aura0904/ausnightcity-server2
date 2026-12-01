FreeroamReconnect = {}
local R = FreeroamReconnect
local sessions, dbReady = {}, false
local disconnectSaves = {}
local gadgetStoreReady = false

local function identity(player)
    local ok, value = pcall(function() return exports.open77_appearance:character(player) end)
    if ok and type(value) == "table" and value.persistent and value.userId and value.characterKey then return value end
end

local function alive(player)
    local life = Open77.players.getLifeState(player)
    return life and tostring(life.phase):lower() == "alive" and (life.bucket or 0) == 0
        and not (FreeroamActivities and FreeroamActivities.ownsPlayer(player))
end

local function update(sql, args)
    local ok, result = pcall(function() return MySQL.update.await(sql, args) end)
    if not ok then print("[freeroam] reconnect database: " .. tostring(result)) end
    return ok and result ~= false
end

CreateThread(function()
    dbReady = update([[CREATE TABLE IF NOT EXISTS ewgc_freeroam_state (
        user_id VARCHAR(128) NOT NULL, character_key VARCHAR(128) NOT NULL,
        x DOUBLE NULL, y DOUBLE NULL, z DOUBLE NULL, heading DOUBLE NULL,
        weapon_one VARCHAR(200) NOT NULL DEFAULT '', weapon_two VARCHAR(200) NOT NULL DEFAULT '',
        PRIMARY KEY (user_id, character_key))]])
    gadgetStoreReady = update([[CREATE TABLE IF NOT EXISTS ewgc_freeroam_quick_slot (
        user_id VARCHAR(128) NOT NULL, character_key VARCHAR(128) NOT NULL,
        record VARCHAR(200) NOT NULL, quantity INT NOT NULL,
        PRIMARY KEY (user_id, character_key))]])
end)

local function finite(value)
    local number = tonumber(value)
    if number and number == number and math.abs(number) < math.huge then return number end
end

local function positionSample(player)
    if not alive(player) then return end
    local point = Open77.players.position(player)
    if not point or (point.bucket or 0) ~= 0 then return end
    local x, y, z = finite(point.x), finite(point.y), finite(point.z)
    if not x or not y or not z then return end
    local heading = finite(point.heading or point.yaw) or 0
    return {x = x, y = y, z = z, heading = heading}
end

local function savePosition(session, point)
    if not point then return end
    local key = string.format("%.2f/%.2f/%.2f/%.1f", point.x, point.y, point.z, point.heading)
    if key == session.positionKey then return end
    session.writingPosition = true
    local saved = update([[INSERT INTO ewgc_freeroam_state
        (user_id,character_key,x,y,z,heading) VALUES (?,?,?,?,?,?)
        ON DUPLICATE KEY UPDATE x=VALUES(x),y=VALUES(y),z=VALUES(z),heading=VALUES(heading)]],
        {session.owner.userId,session.owner.characterKey,point.x,point.y,point.z,point.heading})
    session.writingPosition = false
    if saved then session.positionKey = key end
end

function R.begin(player)
    local session = {}
    sessions[player] = session
    return session
end

function R.current(player, session)
    return sessions[player] == session
end

function R.load(player, session)
    local deadline = Open77.time.monotonic() + 5
    repeat
        if not R.current(player, session) then return end
        session.owner = identity(player)
        if dbReady and session.owner then break end
        Wait(100)
    until Open77.time.monotonic() >= deadline
    if not dbReady or not session.owner or not R.current(player, session) then
        print("[freeroam] reconnect storage unavailable for player " .. player)
        return
    end
    session.ownerKey = session.owner.userId .. "/" .. session.owner.characterKey
    local saveDeadline = Open77.time.monotonic() + 5
    while disconnectSaves[session.ownerKey] and R.current(player, session) do
        if Open77.time.monotonic() >= saveDeadline then
            print("[freeroam] previous location save is still pending for player " .. player)
            return
        end
        Wait(50)
    end
    if not R.current(player, session) then return end
    local ok, rows = pcall(function()
        return MySQL.query.await([[SELECT x,y,z,heading,weapon_one,weapon_two FROM ewgc_freeroam_state
            WHERE user_id=? AND character_key=?]], {session.owner.userId, session.owner.characterKey})
    end)
    if not R.current(player, session) then return end
    if not ok or type(rows) ~= "table" then
        print("[freeroam] reconnect load failed: " .. tostring(rows))
        return
    end
    session.loaded = true
    local row = rows[1]
    if not row then return end
    session.saved = {row.weapon_one or "", row.weapon_two or ""}
    local x, y, z = finite(row.x), finite(row.y), finite(row.z)
    if x and y and z then
        session.destination = {x=x,y=y,z=z}
        return {name = "saved location", position = session.destination, heading = finite(row.heading) or 0}
    end
end

local function readGear(rows)
    if type(rows) ~= "table" then return end
    local gear = {}
    for _, row in ipairs(rows) do
        local slot = tonumber(row.slot)
        if slot == 1 or slot == 2 then
            if row.equipped then
                if type(row.record) ~= "string" or #row.record > 200 or not row.record:match("^Items%.[%w_]+$") then return end
                gear[slot] = row.record
            else
                gear[slot] = ""
            end
        end
    end
    if gear[1] and gear[2] then return gear end
end

local function stillOwns(player, session)
    if not R.current(player, session) or not alive(player) then return false end
    local current = identity(player)
    return current and current.userId == session.owner.userId and current.characterKey == session.owner.characterKey
end

local function awaitWeapon(player, session, operation, request)
    if not request then return false end
    local pending = { id = tostring(request), operation = operation }
    session.pendingWeapon = pending
    local deadline = Open77.time.monotonic() + 8
    while R.current(player, session) and not pending.done and Open77.time.monotonic() < deadline do Wait(50) end
    session.pendingWeapon = nil
    if stillOwns(player, session) then return pending.accepted, pending.rows end
end

local function validGadget(record, quantity)
    return type(record) == "string" and #record <= 200 and record:match("^Items%.[%w_]+$")
        and quantity and quantity >= 1 and quantity <= 999 and quantity % 1 == 0
end

local function readGadgets(rows)
    if type(rows) ~= "table" then return end
    local counts, active = {}, {record = "", quantity = 0}
    for _, row in ipairs(rows) do
        if type(row) ~= "table" then return end
        local record, count = row.record, tonumber(row.quantity)
        if validGadget(record, count) then
            counts[record] = math.max(counts[record] or 0, count)
            if row.active == true then active = {record = record, quantity = count} end
        elseif row.active == true and count ~= 0 then
            return
        end
    end
    return active, counts
end

local function restoreGadget(player, session)
    local ok, rows = pcall(function()
        return MySQL.query.await([[SELECT record,quantity FROM ewgc_freeroam_quick_slot
            WHERE user_id=? AND character_key=?]], {session.owner.userId, session.owner.characterKey})
    end)
    if not stillOwns(player, session) or not ok or type(rows) ~= "table" then return end
    local saved = rows[1]
    if not saved then
        session.gadgetReady = true
        return
    end
    local quantity = tonumber(saved.quantity)
    if saved.record == "" and quantity == 0 then
        session.gadgetSaved, session.gadgetReady = {record = "", quantity = 0}, true
        return
    end
    if not validGadget(saved.record, quantity) then return end

    local accepted, current = awaitWeapon(player, session, "gadgets", Open77.weapons.requestGadgets(player))
    if not accepted then return end
    local _, counts = readGadgets(current)
    if not counts then return end
    -- Restore the missing count only. Existing stacks can survive a reconnect.
    local missing = quantity - (counts[saved.record] or 0)
    if missing > 0 and not awaitWeapon(player, session, "giveGadget",
        Open77.weapons.giveGadget(player, saved.record, missing, {equip = true})) then
        print("[freeroam] quick-slot restore unverified; saved stack retained for player " .. player)
        return
    end
    session.gadgetSaved = {record = saved.record, quantity = quantity}
    session.gadgetReady = true
end

local function saveGadget(session)
    local item, saved = session.gadget, session.gadgetSaved
    if not item or (saved and item.record == saved.record and item.quantity == saved.quantity) then return end
    session.writingGadget = true
    local written = update([[INSERT INTO ewgc_freeroam_quick_slot
        (user_id,character_key,record,quantity) VALUES (?,?,?,?)
        ON DUPLICATE KEY UPDATE record=VALUES(record),quantity=VALUES(quantity)]],
        {session.owner.userId,session.owner.characterKey,item.record,item.quantity})
    session.writingGadget = false
    if written then session.gadgetSaved = item end
end

function R.placed(player, session)
    if not session.loaded then return end
    CreateThread(function()
        local deadline = Open77.time.monotonic() + 20
        repeat
            if not R.current(player, session) then return end
            local position = positionSample(player)
            local expected = session.destination
            if position and (not expected or
                (position.x - expected.x)^2 + (position.y - expected.y)^2 + (position.z - expected.z)^2 <= 15^2) then
                session.lastPosition = position
                session.ready = true
                break
            end
            Wait(100)
        until Open77.time.monotonic() >= deadline
        if not session.ready then
            print("[freeroam] reconnect placement unverified; saved location retained for player " .. player)
        end
        if not stillOwns(player, session) then return end

        if gadgetStoreReady and type(Open77.weapons.requestGadgets) == "function"
            and type(Open77.weapons.giveGadget) == "function" then
            restoreGadget(player, session)
        end
        if not stillOwns(player, session) then return end
        local saved = session.saved or {}
        if (saved[1] or "") ~= "" or (saved[2] or "") ~= "" then
            local accepted, rows = awaitWeapon(player, session, "snapshot", Open77.weapons.requestSnapshot(player))
            local existing = accepted and readGear(rows)
            if not existing then
                print("[freeroam] initial weapon snapshot unavailable; saved loadout retained for player " .. player)
                return
            end
            for slot, record in ipairs(saved) do
                if not stillOwns(player, session) then return end
                if record ~= "" and record ~= existing[slot] then
                    if not record:match("^Items%.[%w_]+$") or not awaitWeapon(player, session,
                        "assign", Open77.weapons.assign(player, record, slot, {addToInventory = true})) then
                        print("[freeroam] weapon restore unverified; saved loadout retained for player " .. player)
                        return
                    end
                end
            end
        end
        session.gearReady = true
    end)
end

AddEventHandler("onPlayerDisconnected", function(player)
    player = tonumber(player)
    if not player then return end
    local session = sessions[player]
    sessions[player] = nil
    if not session or not session.ready or not session.ownerKey then return end
    local point = positionSample(player) or session.lastPosition
    if not point then return end
    disconnectSaves[session.ownerKey] = session
    CreateThread(function()
        while session.writingPosition or session.writingGadget do Wait(50) end
        savePosition(session, point)
        saveGadget(session)
        if disconnectSaves[session.ownerKey] == session then disconnectSaves[session.ownerKey] = nil end
    end)
end)

AddEventHandler("open77:weapons:completed", function(player, request, operation, accepted, _, rows)
    player = tonumber(player)
    local session = sessions[player]
    if not session then return end
    local id = tostring(request)
    local pending = session.pendingWeapon
    if pending and id == pending.id and operation == pending.operation then
        pending.done, pending.accepted, pending.rows = true, accepted == true, rows
    elseif id == session.gadgetSnapshot then
        session.gadgetSnapshot = nil
        if accepted == true and operation == "gadgets" and stillOwns(player, session) then
            session.gadget = readGadgets(rows)
        end
    elseif id == session.snapshot then
        session.snapshot = nil
        if accepted == true and operation == "snapshot" and alive(player) then
            session.gear = readGear(rows)
        end
    end
end)

CreateThread(function()
    while true do
        Wait(500)
        for player, session in pairs(sessions) do
            local current = session.ready and alive(player) and identity(player)
            if current and current.userId == session.owner.userId and current.characterKey == session.owner.characterKey then
                local now = Open77.time.monotonic()
                session.lastPosition = positionSample(player) or session.lastPosition
                if now >= (session.nextCheckpoint or 0) then
                    session.nextCheckpoint = now + 2.5
                    savePosition(session, session.lastPosition)
                end
                if session.gadgetReady and stillOwns(player, session) then
                    saveGadget(session)
                    if stillOwns(player, session) and now >= (session.nextGadgetSnapshot or 0) then
                        session.nextGadgetSnapshot = now + 5
                        local id = Open77.weapons.requestGadgets(player)
                        session.gadgetSnapshot = id and tostring(id)
                    end
                end
                if R.current(player, session) and session.gearReady and alive(player) then
                    local gear, saved = session.gear, session.saved or {}
                    if gear and (gear[1] ~= saved[1] or gear[2] ~= saved[2]) and update([[INSERT INTO ewgc_freeroam_state
                        (user_id,character_key,weapon_one,weapon_two) VALUES (?,?,?,?)
                        ON DUPLICATE KEY UPDATE weapon_one=VALUES(weapon_one),weapon_two=VALUES(weapon_two)]],
                        {current.userId,current.characterKey,gear[1],gear[2]}) then session.saved = gear end
                    if R.current(player, session) and now >= (session.nextWeaponSnapshot or 0) then
                        session.nextWeaponSnapshot = now + 2.5
                        local id = Open77.weapons.requestSnapshot(player)
                        session.snapshot = id and tostring(id)
                    end
                end
            end
        end
    end
end)