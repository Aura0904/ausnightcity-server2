local function call(resource, method, ...)
    local pending = Open77.exports.call(resource, method, ...)
    if pending then return pending:await() end
end

local function doorNotice(message)
    call("open77_quickhack", "interactionNotice", message)
end

local handling = false
AddEventHandler("ewgc_scanner:interact", function()
    if handling then return end
    handling = true
    local ok, reason = pcall(function()
        if not call("open77_quickhack", "isScanning") then return end
        local aimed = Open77.doors.aimed()
        if aimed then
            if type(aimed.distance) ~= "number" or aimed.distance > 2.5 then
                return doorNotice("Move closer to the door.")
            end
            local door = call("open77_doors", "get", aimed.id)
            if not door then return doorNotice("Door state is unavailable.") end
            if door.lift or (door.automatic and not door.locked) then return doorNotice("This door opens automatically.") end
            if door.sealed then return doorNotice("Door locked.") end
            if door.locked then
                if call("ewgc_ncpd_precincts", "canOpenPoliceDoor", door.id) then
                    TriggerServerEvent("ewgc_ncpd_precincts:openPoliceDoor", door.id)
                    return
                end
                return doorNotice("Door locked.")
            end
            if not call("open77_quickhack", "isScanning") then return end
            local current = Open77.doors.aimed()
            if not current or current.id ~= aimed.id or type(current.distance) ~= "number" or current.distance > 2.5 then return end
            if not call("open77_doors", "requestOpen", door.id, not door.open) then
                doorNotice("Door interaction was refused.")
            end
            return
        end

    end)
    handling = false
    if not ok then Open77.log.warn("Scanner interaction: " .. tostring(reason)) end
end)

exports("listActions", function(scanId, kind, targetId)
    if GetInvokingResource() ~= "open77_quickhack" then return {} end
    local aimed = Open77.doors.aimed()
    local rows, reason = call("open77_contextmenu", "scannerActions", scanId, kind, targetId)
    rows = rows or {}
    if aimed and (kind == "point" or kind == nil) then
        local door = call("open77_doors", "get", aimed.id)
        if door and not door.lift and (not door.automatic or door.locked) and type(aimed.distance) == "number" and aimed.distance <= 2.5 then
            local police = door.locked and not door.sealed and call("ewgc_ncpd_precincts", "canOpenPoliceDoor", door.id)
            table.insert(rows, 1, {token="door:" .. aimed.id, label=door.open and "Close door" or "Open door",
                description=police and "Relocks after 3 seconds." or (door.locked and "Door locked." or "Operate this door."),
                blocked=door.sealed or (door.locked and not police)})
        end
    end
    return rows, reason
end)

exports("runAction", function(scanId, token)
    if GetInvokingResource() ~= "open77_quickhack" then return false end
    if type(token) == "string" and token:sub(1,5) == "door:" then
        local aimed = Open77.doors.aimed()
        if not aimed or token ~= "door:" .. aimed.id then return end
        TriggerEvent("ewgc_scanner:interact")
        return
    end
    if not call("open77_contextmenu", "runScannerAction", scanId, token) then
        doorNotice("That interaction is no longer available.")
    end
end)
