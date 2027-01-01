-- ============================================================
-- Death / unconscious system (client)
--
-- - Watches the local ped for death. First death: the server puts
--   the player into "unconscious" state - the ped stays lying on
--   the ground (ragdoll + locked controls) with a small bottom UI
--   ("You are unconscious"). Press G to request a medic.
-- - If the player gets shot / run over again while unconscious,
--   or the 10 minute timer runs out, the server marks the player
--   "finished" (no request, no revive). After 5 more minutes G
--   respawns the player in front of the hospital (inventory wipe
--   happens on the server).
-- - Medics receive requests with a blip + Accept/Decline buttons
--   inside their F6 menu.
-- - Doctor ped options (treatment / health check) live here too.
-- ============================================================

local deathState = nil          -- { mode, requested, endsAt(ms game timer) }
local deathReported = false     -- current death already reported to the server
local secondDeathReported = false
local ignoreDeathUntil = 0
local medicRequests = {}        -- [tostring(requesterId)] = entry (medics only)

local function deathCfg() return Config.Death or {} end

local function getMyServerId()
    return GetPlayerServerId(PlayerId())
end

local function formatClock(msRemaining)
    local totalSec = math.max(0, math.floor(msRemaining / 1000))
    return string.format("%d:%02d", math.floor(totalSec / 60), totalSec % 60)
end

local function sendDeathOverlay()
    if not deathState then
        SendNUIMessage({ action = "deathOverlay", show = false })
        return
    end

    local remainingMs = deathState.endsAt - GetGameTimer()
    local timer = formatClock(remainingMs)
    local title, hint

    if deathState.mode == "unconscious" then
        title = "You are unconscious"
        hint = deathState.requested
            and "Medic requested - help is on the way"
            or  "Press G to request a medic"
    else
        title = "You have died"
        if remainingMs > 0 then
            hint = "Respawn available in " .. timer
        else
            hint = "Press G to respawn at the hospital"
        end
    end

    SendNUIMessage({
        action = "deathOverlay",
        show   = true,
        title  = title,
        timer  = timer,
        hint   = hint,
    })
end

local function clearLocalDeathState()
    deathState = nil
    deathReported = false
    secondDeathReported = false
    sendDeathOverlay()
end

-- ============================================================
-- Server-driven death state
-- ============================================================

RegisterNetEvent("plt_departments:client:DeathState", function(payload)
    if type(payload) ~= "table" then return end

    if payload.state == "none" then
        clearLocalDeathState()
        ignoreDeathUntil = GetGameTimer() + 3000
        return
    end

    local now = GetGameTimer()
    if payload.state == "unconscious" then
        deathState = {
            mode      = "unconscious",
            requested = payload.requested == true,
            endsAt    = now + ((tonumber(payload.remaining) or 600) * 1000),
        }
        secondDeathReported = false
    elseif payload.state == "finished" then
        deathState = {
            mode      = "finished",
            requested = false,
            endsAt    = now + ((tonumber(payload.respawnIn) or 300) * 1000),
        }
    else
        return
    end

    deathReported = true
    sendDeathOverlay()
end)

RegisterNetEvent("plt_departments:client:DeathRespawn", function(spawn)
    if type(spawn) ~= "table" then return end

    clearLocalDeathState()
    ignoreDeathUntil = GetGameTimer() + 5000

    local x = tonumber(spawn.x) or -449.3
    local y = tonumber(spawn.y) or -341.1
    local z = tonumber(spawn.z) or 34.6
    local h = tonumber(spawn.h) or 269.0

    CreateThread(function()
        DoScreenFadeOut(500)
        Wait(600)

        NetworkResurrectLocalPlayer(x, y, z, h, true, false)

        local ped = PlayerPedId()
        SetEntityCoords(ped, x, y, z, false, false, false, false)
        SetEntityHeading(ped, h)
        SetEntityHealth(ped, GetPedMaxHealth(ped))
        ClearPedTasksImmediately(ped)
        ClearPedSecondaryTask(ped)
        SetPedArmour(ped, 0)

        Wait(300)
        DoScreenFadeIn(500)
    end)
end)

-- ============================================================
-- Death watchdog: ragdoll + control lock + recovery detection
-- ============================================================

CreateThread(function()
    local lastOverlaySend = 0

    while true do
        local cfg = deathCfg()
        local ped = PlayerPedId()
        local now = GetGameTimer()
        local loggedIn = deathState ~= nil
            or (Framework and Framework.GetPlayerData and Framework.GetPlayerData() ~= nil)

        if cfg.enabled ~= false and loggedIn and ped ~= 0 then
            local dead = IsEntityDead(ped) or GetEntityHealth(ped) <= 100

            if dead and not deathState and not deathReported and now >= ignoreDeathUntil then
                -- Optimistic local state so the visual lock starts
                -- immediately; the server reply confirms/adjusts it.
                deathReported = true
                secondDeathReported = false
                deathState = {
                    mode      = "unconscious",
                    requested = false,
                    endsAt    = now + ((tonumber(cfg.UnconsciousSeconds) or 600) * 1000),
                }
                TriggerServerEvent("plt_departments:server:PlayerDied")
                sendDeathOverlay()
            end

            if deathState then
                if not dead then
                    -- Alive again (revived / respawned by something):
                    -- clear locally and let the server resync.
                    clearLocalDeathState()
                    ignoreDeathUntil = now + 3000
                    TriggerServerEvent("plt_departments:server:PlayerRecovered")
                else
                    for i = 0, 255 do
                        DisableControlAction(0, i, true)
                    end

                    if not IsPedRagdoll(ped) then
                        SetPedToRagdoll(ped, 1000, 1000, 0, false, false, false)
                    end

                    if now - lastOverlaySend >= 500 then
                        lastOverlaySend = now
                        sendDeathOverlay()
                    end
                end
            end
        end

        Wait(deathState and 0 or 250)
    end
end)

-- Dying again while unconscious (shot / run over) -> report once,
-- the server then marks the player "finished".
AddEventHandler("gameEventTriggered", function(name, args)
    if name ~= "CEventNetworkEntityDamage" then return end
    if not deathState or deathState.mode ~= "unconscious" or secondDeathReported then return end

    local ped = PlayerPedId()
    if not ped or ped == 0 or args[1] ~= ped then return end

    local victimDied  = args[4]
    local weaponHash  = tonumber(args[5]) or 0
    local damage      = tonumber(args[6]) or 0

    if victimDied == true or weaponHash ~= 0 or damage > 0 then
        secondDeathReported = true
        TriggerServerEvent("plt_departments:server:PlayerDied")
    end
end)

-- G key: request medic while unconscious / respawn when finished.
RegisterKeyMapping("plt_death_action", "Death: Request Medic / Respawn", "keyboard", "G")
RegisterCommand("plt_death_action", function()
    if not deathState then return end

    if deathState.mode == "unconscious" then
        if not deathState.requested then
            deathState.requested = true
            TriggerServerEvent("plt_departments:server:RequestMedic")
            sendDeathOverlay()
        end
    elseif deathState.mode == "finished" then
        if GetGameTimer() >= deathState.endsAt then
            TriggerServerEvent("plt_departments:server:RequestRespawn")
        else
            Framework.Notify("Respawn is not available yet.", "error")
        end
    end
end, false)

-- ============================================================
-- Medic requests (receiving side)
-- ============================================================

local function medicRequestListForNui()
    local list = {}
    for _, r in pairs(medicRequests) do
        table.insert(list, {
            requesterId   = r.requesterId,
            name          = r.name,
            status        = r.status,
            assignedMedic = r.assignedMedic,
        })
    end
    table.sort(list, function(a, b) return (a.requesterId or 0) < (b.requesterId or 0) end)
    return list
end

local function refreshMedicNui()
    SendNUIMessage({
        action   = "medicRequestsUpdate",
        requests = medicRequestListForNui(),
    })
end

local function removeMedicRequest(key)
    local r = medicRequests[key]
    if r and r.blip and DoesBlipExist(r.blip) then
        RemoveBlip(r.blip)
    end
    medicRequests[key] = nil
end

local function upsertMedicRequest(data, announce)
    local requesterId = tonumber(data.requesterId)
    if not requesterId then return end

    local key = tostring(requesterId)
    local existing = medicRequests[key]
    local blip = existing and existing.blip

    if not blip or not DoesBlipExist(blip) then
        local c = data.coords or { x = 0.0, y = 0.0, z = 0.0 }
        blip = AddBlipForCoord(tonumber(c.x) or 0.0, tonumber(c.y) or 0.0, tonumber(c.z) or 0.0)
        SetBlipSprite(blip, 153)
        SetBlipColour(blip, 1)
        SetBlipScale(blip, 1.0)
        SetBlipAsShortRange(blip, false)
        BeginTextCommandSetBlipName("STRING")
        AddTextComponentString("Medic Request")
        EndTextCommandSetBlipName(blip)
    end

    medicRequests[key] = {
        requesterId   = requesterId,
        name          = data.name or "Patient",
        status        = data.status or "pending",
        assignedMedic = data.assignedMedic,
        blip          = blip,
    }

    if announce and data.status == "pending" and not (existing and existing.status == "pending") then
        Framework.Notify("New medic request from " .. (data.name or "Patient") .. " - open F6 to accept.", "inform")
    end
end

RegisterNetEvent("plt_departments:client:MedicRequestUpdate", function(data)
    if type(data) ~= "table" then return end

    local requesterId = tonumber(data.requesterId)
    if not requesterId then return end
    local key = tostring(requesterId)
    local status = data.status or "pending"

    if status == "declined" or status == "cancelled" or status == "revived" then
        removeMedicRequest(key)
        refreshMedicNui()
        return
    end

    if status == "accepted" and tonumber(data.assignedMedic) ~= getMyServerId() then
        -- Another medic took this request.
        removeMedicRequest(key)
        refreshMedicNui()
        return
    end

    upsertMedicRequest(data, true)
    refreshMedicNui()
end)

-- Exposed for the F6 officer menu payload.
function PLTGetMedicRequests()
    return medicRequestListForNui()
end

-- Periodically rebuild the medic's list from the server so requests
-- that arrived before login / duty-on are not missed.
CreateThread(function()
    while true do
        Wait(5000)
        local deptKind = PLTGetLocalDeptKind and PLTGetLocalDeptKind()
        if deptKind == "medical" then
            Framework.TriggerCallback("plt_departments:server:GetMedicRequests", function(list)
                if type(list) ~= "table" then return end

                local seen = {}
                for _, r in ipairs(list) do
                    local id = tonumber(r.requesterId)
                    if id then
                        seen[tostring(id)] = true
                        upsertMedicRequest(r, false)
                    end
                end

                for key in pairs(medicRequests) do
                    if not seen[key] then
                        removeMedicRequest(key)
                    end
                end

                refreshMedicNui()
            end)
        end
    end
end)

RegisterNUICallback("medicRequestRespond", function(data, cb)
    cb("ok")
    if type(data) ~= "table" then return end
    local requesterId = tonumber(data.requesterId)
    if not requesterId then return end
    TriggerServerEvent("plt_departments:server:RespondToMedicRequest", requesterId, data.accept == true)
end)

-- ============================================================
-- Doctor ped
-- ============================================================

RegisterNetEvent("plt_departments:client:DoctorTreatment", function(data)
    local nodeId = type(data) == "table" and data.nodeId or nil
    TriggerServerEvent("plt_departments:server:DoctorTreatment", nodeId)
end)

RegisterNetEvent("plt_departments:client:DoctorCheck", function()
    local ped = PlayerPedId()
    local hp = GetEntityHealth(ped) - 100
    if hp < 0 then hp = 0 end
    if hp > 100 then hp = 100 end
    Framework.Notify(("Health: %d%%"):format(math.floor(hp)), "inform")
end)

RegisterNetEvent("plt_departments:client:DoctorHealMe", function()
    local ped = PlayerPedId()
    if not ped or ped == 0 or IsEntityDead(ped) then return end
    SetEntityHealth(ped, GetPedMaxHealth(ped))
    ClearPedBloodDamage(ped)
    Framework.Notify("You feel fully treated by the doctor.", "success")
end)
