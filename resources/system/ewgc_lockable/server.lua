local function reply(player, message)
    TriggerClientEvent("chat:addMessage", player, {type = "system", author = "EWGC", text = message})
end

exports("doorActions", function()
    if GetInvokingResource() ~= "ewgc_ncpd_precincts" then return nil end
    return {hack = true}
end)

exports("trafficLocked", function(driverAssigned, carsStealable)
    if GetInvokingResource() ~= "open77_traffic" then return nil end
    return driverAssigned == true or carsStealable ~= true
end)

RegisterCommand("carlock", function(source, args)
    local player = tonumber(source)
    if not player or player <= 0 then return end
    local plate = args[1] and args[1]:upper()
    if args[2] or (plate and not plate:match("^NC%d%d%d%d%d$")) then
        return reply(player, "Usage: /carlock [plate]")
    end
    local called, applied, locked = pcall(function()
        return exports.freeroam:toggleNearbyOwnedVehicleLock(player, plate)
    end)
    if not called or applied == false then
        return reply(player, "Could not change that vehicle's lock.")
    end
    if not applied then return reply(player, "No matching vehicle you own within 8 metres.") end
    reply(player, locked and "Vehicle locked." or "Vehicle unlocked.")
end, false)
