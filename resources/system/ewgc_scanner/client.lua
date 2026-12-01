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
            if door.lift or door.automatic then return doorNotice("This door opens automatically.") end
            if door.locked or door.sealed then return doorNotice("Door locked.") end
            if not call("open77_quickhack", "isScanning") then return end
            local current = Open77.doors.aimed()
            if not current or current.id ~= aimed.id or type(current.distance) ~= "number" or current.distance > 2.5 then return end
            if not call("open77_doors", "requestOpen", door.id, not door.open) then
                doorNotice("Door interaction was refused.")
            end
            return
        end
        if not call("open77_contextmenu", "isReady") then return end
        if not call("open77_quickhack", "isScanning") then return end
        if call("open77_quickhack", "close") then call("open77_contextmenu", "openScannerInteraction") end
    end)
    handling = false
    if not ok then Open77.log.warn("Scanner interaction: " .. tostring(reason)) end
end)

AddEventHandler("ewgc_scanner:listActions", function(scanId, kind, targetId)
    local aimed = Open77.doors.aimed()
    local rows = call("open77_contextmenu", "scannerActions", scanId, kind, targetId) or {}
    if aimed and (kind == "point" or kind == nil) then
        local door = call("open77_doors", "get", aimed.id)
        if door and not door.lift and not door.automatic and type(aimed.distance) == "number" and aimed.distance <= 2.5 then
            table.insert(rows, 1, {token="door:" .. aimed.id, label=door.open and "Close door" or "Open door",
                description=door.locked and "Door locked." or "Operate this door.", blocked=door.locked or door.sealed})
        end
    end
    TriggerEvent("ewgc_scanner:actions", scanId, rows)
end)

AddEventHandler("ewgc_scanner:runAction", function(scanId, token)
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
