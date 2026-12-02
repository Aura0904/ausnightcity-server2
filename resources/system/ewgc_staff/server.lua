local duty = {}

local function authorized(player)
    return type(player) == "number" and player > 0
        and Open77.acl.isAllowed(player, "command.admin") == true
end

exports("isOnDuty", function(player)
    if GetInvokingResource() ~= "open77_admin" or not authorized(player) then return false end
    return duty[player] == true
end)

exports("setDuty", function(player, enabled)
    if GetInvokingResource() ~= "open77_admin" or not authorized(player) or type(enabled) ~= "boolean" then
        return false, "Staff access required."
    end
    if (duty[player] == true) == enabled then return true, enabled and "Already on duty." or "Already off duty." end
    duty[player] = enabled or nil
    local name = Open77.players.name(player) or ("Player " .. player)
    TriggerClientEvent("chat:addMessage", -1, {
        type="system", author="EWGC Staff",
        text="(Admin) " .. name .. (enabled and " is on duty." or " is off duty."),
    })
    return true, enabled and "Signed on duty." or "Signed off duty."
end)

AddEventHandler("onPlayerDisconnected", function(player)
    local id = tonumber(player)
    if id then duty[id] = nil end
end)
