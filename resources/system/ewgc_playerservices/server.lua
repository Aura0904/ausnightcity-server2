local activeRegistrations = {}
local channel = "ewgc:playerServices:plate:"

local function reply(player, message)
    TriggerClientEvent("chat:addMessage", player, {type = "system", author = "EWGC", text = message})
end

exports("hasActiveRego", function(vehicle, plate)
    return GetInvokingResource() == "freeroam" and activeRegistrations[vehicle] == plate
end)

exports("offerPlate", function(player, id, plate)
    if GetInvokingResource() ~= "freeroam" then return end
    TriggerClientEvent(channel .. "open", player, tostring(id), plate)
end)

RegisterNetEvent(channel .. "select", function(vehicle, digits)
    local player = tonumber(source)
    local id = type(vehicle) == "string" and math.tointeger(tonumber(vehicle))
    if not player or player <= 0 or not id then return end
    local function result(ok, message)
        TriggerClientEvent(channel .. "result", player, vehicle, ok, message)
    end
    if type(digits) ~= "string" or not digits:match("^[89]%d%d%d%d$") then
        return result(false, "Choose five digits from 80000 to 99999.")
    end
    if activeRegistrations[id] then return result(false, "This vehicle already has active rego.") end
    local plate = "NC" .. digits
    local applied, reason = exports.freeroam:chooseOwnedVehiclePlate(player, id, plate)
    if not applied then return result(false, reason) end
    activeRegistrations[id] = plate
    result(true, plate .. " now has active rego.")
    reply(player, plate .. " now has active rego.")
end)

AddEventHandler("onVehicleRemoved", function(id)
    local vehicle = tonumber(id)
    if vehicle then activeRegistrations[vehicle] = nil end
end)

RegisterCommand("registerplate", function(source, args)
    local player = tonumber(source)
    if not player or player <= 0 then return end
    local plate = type(args[1]) == "string" and args[1]:upper()
    if not plate or not plate:match("^NC%d%d%d%d%d$") or args[2] then
        return reply(player, "Usage: /registerplate NC12345")
    end
    local id = exports.freeroam:ownedVehicleForRego(player, plate)
    if not id then return reply(player, "You do not own an active vehicle with that plate.") end
    if activeRegistrations[id] == plate then
        return reply(player, plate .. " already has active rego.")
    end
    activeRegistrations[id] = plate
    reply(player, plate .. " now has active rego.")
end, false)
