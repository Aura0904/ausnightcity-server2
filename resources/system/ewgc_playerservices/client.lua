local channel = "ewgc:playerServices:plate:"
local page, offer, ready

local function close()
    offer = nil
    if not page then return end
    page:setFocus(false, false)
    page:send("plate:close", {})
end

local function show()
    if not ready or not offer then return end
    if page:setFocus(true, true) == false then return end
    page:send("plate:open", offer)
end

RegisterNetEvent(channel .. "open", function(id, plate)
    offer = {id = id, plate = plate}
    if not page then
        page = WebUI.create({entry = "web/plate.html", layer = "menu", width = 1920, height = 1080,
            transparent = true, visible = true, zIndex = 725})
        if not page then return end
        page:on("plate:ready", function() ready = true; show() end)
        page:on("plate:close", close)
        page:on("plate:select", function(data)
            if offer and type(data) == "table" then
                if not TriggerServerEvent(channel .. "select", offer.id, data.digits) then
                    page:send("plate:error", {message = "Could not send the registration request. Try again."})
                end
            end
        end)
    end
    show()
end)

RegisterNetEvent(channel .. "result", function(id, ok, message)
    if not offer or offer.id ~= id then return end
    if ok then close() else page:send("plate:error", {message = message}) end
end)

AddEventHandler("open77:pauseKey", function()
    if offer then close() end
end)
