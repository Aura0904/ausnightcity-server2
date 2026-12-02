local slots = {"operating_system", "arms", "legs", "self_ice", "purge"}
local requestedAt = {}

RegisterNetEvent("ewgc_inventory:cyberwareRequest", function()
    local player = tonumber(source)
    if not player or player <= 0 then return end
    local now = GetGameTimer()
    if requestedAt[player] and now - requestedAt[player] < 250 then return end
    requestedAt[player] = now

    local ok, record, reason = pcall(Open77.cyberware.current, player)
    if not ok or type(record) ~= "table" then
        reason = ok and reason or "cyberware_lookup_failed"
        TriggerClientEvent("ewgc_inventory:cyberware", player, {available = false,
            reason = type(reason) == "string" and reason or "cyberware_not_ready"})
        return
    end
    local _, effective = pcall(Open77.cyberware.effective, player)
    local result = {}
    for _, slot in ipairs(slots) do
        local implant = record[slot]
        if type(implant) == "table" then
            local active = type(effective) == "table" and effective[slot]
            local grade = type(implant.grade) == "table" and implant.grade or {}
            result[slot] = {
                profile = implant.profile, definition = implant.definition,
                active = type(active) == "table" and active.profile == implant.profile,
                grade = grade.label or grade.name or grade.id,
            }
        end
    end
    TriggerClientEvent("ewgc_inventory:cyberware", player, {available = true, slots = result})
end)

AddEventHandler("onPlayerDisconnected", function(player) requestedAt[tonumber(player) or 0] = nil end)

local balancePending = {}
RegisterNetEvent("ewgc_inventory:balanceRequest", function()
    local player = tonumber(source)
    if not player or player <= 0 or balancePending[player] then return end
    local id = GetPlayerIdentifier(player)
    if not id then return end
    balancePending[player] = true
    local ok, row = pcall(function()
        return MySQL.single.await("SELECT CAST(money AS CHAR) AS balance FROM players WHERE identifier = ?", {id})
    end)
    balancePending[player] = nil
    if GetPlayerIdentifier(player) ~= id then return end
    TriggerClientEvent("ewgc_inventory:balance", player, {
        amount = ok and row and row.balance or nil,
    })
end)
