-- ============================================================
-- Death / unconscious system (server)
--
-- Flow:
--   1. Player dies            -> "unconscious" on the ground (10 min).
--      The player presses G to request a medic. All online medics
--      get the request in their F6 menu (Accept / Decline buttons)
--      plus a blip at the player's location.
--   2. Unconscious timer expires OR the player dies again while
--      unconscious (shot / run over) -> "finished":
--      no medic request and no revive possible any more.
--   3. 5 minutes after "finished" the player presses G to respawn
--      in front of the hospital. The whole inventory is wiped.
--
-- The doctor ped treatment (paid full heal) is handled here too.
-- ============================================================

local DeathStates = {} -- [src] = { state, since, finishedAt, requested, assignedMedic, respawnSent }

local function deathNow() return os.time() end

local function deathCfg() return Config.Death or {} end

local function deathEnabled()
    local cfg = deathCfg()
    return cfg.enabled ~= false
end

local function sendDeathState(src)
    local st = DeathStates[src]
    if not st then
        TriggerClientEvent("plt_departments:client:DeathState", src, { state = "none" })
        return
    end

    local cfg = deathCfg()
    local payload = {
        state     = st.state,
        requested = st.requested == true,
    }

    if st.state == "unconscious" then
        payload.remaining = math.max(0,
            (tonumber(cfg.UnconsciousSeconds) or 600) - (deathNow() - (st.since or deathNow())))
    elseif st.state == "finished" then
        payload.respawnIn = math.max(0,
            (tonumber(cfg.RespawnDelaySeconds) or 300) - (deathNow() - (st.finishedAt or st.since or deathNow())))
        payload.respawnReady = payload.respawnIn <= 0
    end

    TriggerClientEvent("plt_departments:client:DeathState", src, payload)
end

local function getOnlineMedics()
    local out = {}
    if not (CoreEngine and CoreEngine.IsMedicalMember) then return out end
    for _, pid in ipairs(GetPlayers() or {}) do
        local id = tonumber(pid)
        if id and id ~= 0 and CoreEngine.IsMedicalMember(id) then
            table.insert(out, id)
        end
    end
    return out
end

local function broadcastMedicRequestUpdate(requesterId, status)
    local st = DeathStates[requesterId]
    if not st then return end

    local coords = { x = 0.0, y = 0.0, z = 0.0 }
    local ped = GetPlayerPed(requesterId)
    if ped and ped ~= 0 then
        local c = GetEntityCoords(ped)
        coords = { x = c.x, y = c.y, z = c.z }
    end

    local player = Framework.GetPlayer(requesterId)
    local payload = {
        requesterId   = requesterId,
        name          = (player and player.name) or "Patient",
        coords        = coords,
        status        = status,
        assignedMedic = st.assignedMedic,
    }

    for _, medicId in ipairs(getOnlineMedics()) do
        if medicId ~= requesterId then
            TriggerClientEvent("plt_departments:client:MedicRequestUpdate", medicId, payload)
        end
    end
end

local function finishDeath(src)
    local st = DeathStates[src]
    if not st or st.state ~= "unconscious" then return end

    st.state        = "finished"
    st.finishedAt   = deathNow()
    st.requested    = false
    st.assignedMedic = nil
    st.respawnSent  = false

    broadcastMedicRequestUpdate(src, "cancelled")
    sendDeathState(src)
    Framework.Notify(src, "You have died.", "error")
end

-- Called by the medic revive handler in server/officer_menu.lua.
function PLTDeath_IsFinished(src)
    local st = DeathStates[tonumber(src) or src]
    return st ~= nil and st.state == "finished"
end

function PLTDeath_OnRevived(src)
    src = tonumber(src) or src
    if not DeathStates[src] then return end
    broadcastMedicRequestUpdate(src, "revived")
    DeathStates[src] = nil
    TriggerClientEvent("plt_departments:client:DeathState", src, { state = "none" })
end

-- ============================================================
-- Death events
-- ============================================================

RegisterNetEvent("plt_departments:server:PlayerDied", function()
    local src = source
    if not deathEnabled() then return end

    local st = DeathStates[src]
    if not st then
        DeathStates[src] = {
            state         = "unconscious",
            since         = deathNow(),
            requested     = false,
            assignedMedic = nil,
        }
        sendDeathState(src)
        return
    end

    -- Died again while unconscious (shot / run over) -> finished.
    if st.state == "unconscious" then
        finishDeath(src)
    end
end)

RegisterNetEvent("plt_departments:server:PlayerRecovered", function()
    local src = source
    local st = DeathStates[src]
    if not st then return end

    local ped = GetPlayerPed(src)
    if ped and ped ~= 0 and not IsEntityDead(ped) and GetEntityHealth(ped) > 100 then
        broadcastMedicRequestUpdate(src, "revived")
        DeathStates[src] = nil
        TriggerClientEvent("plt_departments:client:DeathState", src, { state = "none" })
    end
end)

RegisterNetEvent("plt_departments:server:RequestMedic", function()
    local src = source
    if not deathEnabled() then return end

    local st = DeathStates[src]
    if not st then return end

    if st.state ~= "unconscious" then
        sendDeathState(src)
        return
    end

    local cfg = deathCfg()
    if deathNow() - (st.since or 0) >= (tonumber(cfg.UnconsciousSeconds) or 600) then
        finishDeath(src)
        return
    end

    if st.requested then return end
    st.requested = true

    broadcastMedicRequestUpdate(src, "pending")
    Framework.Notify(src, "Medic request sent. Help is on the way.", "success")
    sendDeathState(src)
end)

RegisterNetEvent("plt_departments:server:RespondToMedicRequest", function(requesterId, accept)
    local medicId = source
    requesterId = tonumber(requesterId)
    if not requesterId then return end

    if not (CoreEngine and CoreEngine.IsMedicalMember and CoreEngine.IsMedicalMember(medicId)) then
        return
    end

    if accept then
        local st = DeathStates[requesterId]
        if not st or st.state ~= "unconscious" or not st.requested then
            Framework.Notify(medicId, "This medic request is no longer active.", "error")
            TriggerClientEvent("plt_departments:client:MedicRequestUpdate", medicId,
                { requesterId = requesterId, status = "cancelled" })
            return
        end

        if st.assignedMedic and st.assignedMedic ~= medicId then
            Framework.Notify(medicId, "Another medic already accepted this request.", "error")
            TriggerClientEvent("plt_departments:client:MedicRequestUpdate", medicId,
                { requesterId = requesterId, status = "cancelled" })
            return
        end

        -- A medic can only handle one accepted request at a time.
        for pid, pst in pairs(DeathStates) do
            if pid ~= requesterId and pst.assignedMedic == medicId then
                Framework.Notify(medicId, "You already have an active medic request. Revive or cancel it before accepting another.", "error")
                return
            end
        end

        st.assignedMedic = medicId
        broadcastMedicRequestUpdate(requesterId, "accepted")
        Framework.Notify(medicId, "You accepted the medic request. Follow the blip.", "success")
        Framework.Notify(requesterId, "A medic accepted your request and is coming.", "success")
    else
        local st = DeathStates[requesterId]
        if st and st.assignedMedic == medicId then
            -- The assigned medic cancels: free the request for others.
            st.assignedMedic = nil
            broadcastMedicRequestUpdate(requesterId, "pending")
            Framework.Notify(medicId, "Medic request cancelled.", "inform")
            return
        end
        -- Decline only dismisses the request for this medic; other
        -- medics can still accept it.
        TriggerClientEvent("plt_departments:client:MedicRequestUpdate", medicId,
            { requesterId = requesterId, status = "declined" })
    end
end)

RegisterNetEvent("plt_departments:server:RequestRespawn", function()
    local src = source
    if not deathEnabled() then return end

    local cfg = deathCfg()
    local st = DeathStates[src]
    if not st or st.state ~= "finished" then return end

    if deathNow() - (st.finishedAt or st.since or 0) < (tonumber(cfg.RespawnDelaySeconds) or 300) then
        sendDeathState(src)
        return
    end

    -- Wipe the whole inventory (ox_inventory or any other inventory).
    local ok, items = pcall(function() return Inventory.GetItems(src) end)
    if ok and type(items) == "table" then
        for _, it in ipairs(items) do
            local amount = tonumber(it.amount or it.count) or 0
            if amount > 0 and it.name then
                local info = it.info
                if type(info) == "table" and next(info) == nil then info = nil end
                pcall(function() Inventory.RemoveItem(src, it.name, amount, info) end)
            end
        end
    end

    local spawn = cfg.HospitalSpawn or { x = -449.3, y = -341.1, z = 34.6, h = 269.0 }

    -- Any remaining medic request for this player is cancelled.
    if st.requested or st.assignedMedic then
        broadcastMedicRequestUpdate(src, "cancelled")
    end

    DeathStates[src] = nil
    TriggerClientEvent("plt_departments:client:DeathRespawn", src, spawn)
    Framework.Notify(src, "You respawned at the hospital. Your inventory was cleared.", "inform")
end)

-- Pending medic requests for a medic (used by the client to rebuild
-- its list after login / duty changes).
Framework.CreateCallback("plt_departments:server:GetMedicRequests", function(src, cb)
    local out = {}
    if CoreEngine and CoreEngine.IsMedicalMember and CoreEngine.IsMedicalMember(src) then
        for requesterId, st in pairs(DeathStates) do
            if st.state == "unconscious" and st.requested then
                if not st.assignedMedic or st.assignedMedic == src then
                    local coords = { x = 0.0, y = 0.0, z = 0.0 }
                    local ped = GetPlayerPed(requesterId)
                    if ped and ped ~= 0 then
                        local c = GetEntityCoords(ped)
                        coords = { x = c.x, y = c.y, z = c.z }
                    end
                    local player = Framework.GetPlayer(requesterId)
                    table.insert(out, {
                        requesterId   = requesterId,
                        name          = (player and player.name) or "Patient",
                        coords        = coords,
                        status        = st.assignedMedic == src and "accepted" or "pending",
                        assignedMedic = st.assignedMedic,
                    })
                end
            end
        end
    end
    cb(out)
end)

-- Timer thread: unconscious -> finished after the limit, and tell
-- the player once the respawn becomes available.
CreateThread(function()
    while true do
        Wait(1000)
        if deathEnabled() then
            local cfg = deathCfg()
            local now = deathNow()
            local toFinish, toNotify = {}, {}

            for src, st in pairs(DeathStates) do
                if st.state == "unconscious"
                    and now - (st.since or now) >= (tonumber(cfg.UnconsciousSeconds) or 600) then
                    table.insert(toFinish, src)
                elseif st.state == "finished" and not st.respawnSent
                    and now - (st.finishedAt or st.since or now) >= (tonumber(cfg.RespawnDelaySeconds) or 300) then
                    table.insert(toNotify, src)
                end
            end

            for _, src in ipairs(toFinish) do finishDeath(src) end
            for _, src in ipairs(toNotify) do
                local st = DeathStates[src]
                if st then
                    st.respawnSent = true
                    sendDeathState(src)
                end
            end
        end
    end
end)

AddEventHandler("playerDropped", function()
    local src = source
    if DeathStates[src] then
        broadcastMedicRequestUpdate(src, "cancelled")
        DeathStates[src] = nil
    end

    -- If the dropped player was a medic with an accepted request,
    -- free that request so another medic can take it.
    for pid, pst in pairs(DeathStates) do
        if pst.assignedMedic == src then
            pst.assignedMedic = nil
            broadcastMedicRequestUpdate(pid, "pending")
        end
    end
end)

-- ============================================================
-- Doctor ped treatment (paid full heal at a doctor_ped node)
-- ============================================================

RegisterNetEvent("plt_departments:server:DoctorTreatment", function(nodeId)
    local src = source
    if not deathEnabled() then return end

    if DeathStates[src] then
        Framework.Notify(src, "You cannot use the doctor while unconscious or dead.", "error")
        return
    end

    local ped = GetPlayerPed(src)
    if not ped or ped == 0 or IsEntityDead(ped) then return end

    local node = nil
    if DepartmentData and DepartmentData.nodes then
        for _, n in ipairs(DepartmentData.nodes) do
            if tostring(n.id) == tostring(nodeId) and n.type == "doctor_ped" and n.coords then
                node = n
                break
            end
        end
    end

    if not node then
        Framework.Notify(src, "Doctor not found.", "error")
        return
    end

    local cfg = deathCfg()
    local pc = GetEntityCoords(ped)
    local nc = node.coords
    local dist = #(pc - vector3(tonumber(nc.x) or 0.0, tonumber(nc.y) or 0.0, tonumber(nc.z) or 0.0))
    if dist > (tonumber(cfg.DoctorDistance) or 3.5) then
        Framework.Notify(src, "You are too far from the doctor.", "error")
        return
    end

    if GetEntityHealth(ped) >= GetPedMaxHealth(ped) then
        Framework.Notify(src, "You are already in perfect health.", "inform")
        return
    end

    local price = tonumber(cfg.DoctorPrice) or 500
    if price > 0 then
        local player = Framework.GetPlayer(src)
        if not player or not player.functions then return end

        local money = 0
        if player.functions.GetMoney then
            money = tonumber(player.functions.GetMoney("bank")) or 0
        end

        if money < price then
            Framework.Notify(src, ("Not enough money. Treatment costs $%d."):format(price), "error")
            return
        end

        local removed = player.functions.RemoveMoney("bank", price, "doctor-treatment")
        if not removed then
            Framework.Notify(src, "Payment failed.", "error")
            return
        end
    end

    TriggerClientEvent("plt_departments:client:DoctorHealMe", src)
    Framework.Notify(src, "The doctor treated you for $" .. price .. ".", "success")
end)

-- ============================================================
-- /revive command (admins)
--   /revive             -> revive yourself
--   /revive [targetId]  -> revive that player
-- Permission: ACE "plt_departments.revive" (the server console is
-- always allowed). Add to server.cfg:
--   add_ace group.admin plt_departments.revive allow
-- Reviving a patient also cancels their medic requests everywhere.
-- ============================================================

-- /revive access: the ACE permission, or membership of one of the
-- staff groups in Config.AllowAa (Config.Death.ReviveGroups wins
-- when set). The server console (src 0) is always allowed.
local function playerHasReviveAccess(src)
    if src == 0 then return true end

    local cfg = deathCfg()
    local permission = cfg.RevivePermission or "plt_departments.revive"
    if IsPlayerAceAllowed(src, permission) then return true end

    local groups = cfg.ReviveGroups or Config.AllowAa or {}
    if type(groups) ~= "table" then return false end

    local player = Framework.GetPlayer(src)
    for _, groupName in ipairs(groups) do
        local g = tostring(groupName)
        -- framework permission/group of the player
        if player and (player.permission == g or player.group == g) then
            return true
        end
        -- framework permission helper (ESX group / QBCore permission)
        if Framework.HasPermission and Framework.HasPermission(src, g) then
            return true
        end
        -- ACE group principal, e.g. add_ace group.admin ...
        if IsPlayerAceAllowed(src, "group." .. g) then
            return true
        end
    end

    return false
end

RegisterCommand("revive", function(src, args)
    if not deathEnabled() then return end

    local cfg = deathCfg()
    if cfg.ReviveCommandEnabled == false then return end

    if src ~= 0 and not playerHasReviveAccess(src) then
        Framework.Notify(src, "You don't have permission to use /revive.", "error")
        return
    end

    local targetId = tonumber(args[1]) or src
    if not targetId or targetId == 0 then
        if src ~= 0 then Framework.Notify(src, "Usage: /revive [targetId]", "error") end
        return
    end

    local targetPed = GetPlayerPed(targetId)
    if not targetPed or targetPed == 0 then
        if src ~= 0 then Framework.Notify(src, "Player not found.", "error") end
        return
    end

    -- Clears the death state and broadcasts "revived", which cancels
    -- the patient's medic requests for every medic.
    PLTDeath_OnRevived(targetId)

    local externalEvent = (Config.Medical or {}).UseExternalReviveEvent
    if externalEvent and externalEvent ~= "" then
        TriggerClientEvent(externalEvent, targetId, src)
    else
        TriggerClientEvent("plt_departments:client:MedicReviveMe", targetId, src)
    end
    TriggerClientEvent("plt_departments:client:DeathState", targetId, { state = "none" })

    if targetId ~= src then
        Framework.Notify(src, ("Revived player %d."):format(targetId), "success")
        Framework.Notify(targetId, "An admin revived you.", "success")
    else
        Framework.Notify(src, "You revived yourself.", "success")
    end
end, false)
