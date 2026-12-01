local slots = {"operating_system", "arms", "legs", "self_ice", "purge"}
local requestedAt = {}

RegisterNetEvent("ewgc_inventory:cyberwareRequest", function()
    local player = tonumber(source)
    if not player or player <= 0 then return end
    local now = GetGameTimer()
    if requestedAt[player] and now - requestedAt[player] < 250 then return end
    requestedAt[player] = now

    local record = Open77.cyberware.effective(player)
    if type(record) ~= "table" then
        TriggerClientEvent("ewgc_inventory:cyberware", player, false)
        return
    end
    local result = {}
    for _, slot in ipairs(slots) do
        local implant = record[slot]
        if type(implant) == "table" then
            local grade = type(implant.grade) == "table" and implant.grade or {}
            result[slot] = {
                profile = implant.profile, definition = implant.definition,
                grade = grade.label or grade.name or grade.id,
            }
        end
    end
    TriggerClientEvent("ewgc_inventory:cyberware", player, result)
end)

AddEventHandler("onPlayerDisconnected", function(player) requestedAt[tonumber(player) or 0] = nil end)
