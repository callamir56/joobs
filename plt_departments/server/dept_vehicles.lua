-- ============================================================
-- Department vehicles (server)
--
-- - Garage spawn approval: grade check (vehicle.minGrade) and
--   per-vehicle limit (vehicle.limit = max copies of that vehicle
--   that may be out of this department's garage at the same time;
--   0/unset = unlimited).
-- - Registry of spawned department vehicles (for the limit and
--   for the boss menu vehicle list).
-- - Boss menu: list department vehicles and respawn them all to
--   the garage after a 10 second warning notification to every
--   online department member. Occupied vehicles are never
--   respawned.
-- ============================================================

local DeptVehicleRegistry = {} -- [netId] = {deptId, model, label, plate, owner, ownerName}
local PendingRespawns = {} -- [netId] = true while a vehicle respawn countdown is running

local function respawnSeconds()
    local cfg = Config.DeptVehicles or {}
    return math.max(1, math.floor(tonumber(cfg.RespawnSeconds) or 10))
end

local function vehicleKey(model, label)
    return tostring(model or '') .. '|' .. tostring(label or '')
end

local function getMemberRecord(src)
    local player = Framework.GetPlayer(src)
    if not player then return nil, nil end
    local cid = player.citizenid
    if cid and MemberData and MemberData[cid] then
        return MemberData[cid], player
    end
    return nil, player
end

local function gcRegistry()
    for netId in pairs(DeptVehicleRegistry) do
        local entity = NetworkGetEntityFromNetworkId(netId)
        if not entity or entity == 0 then
            DeptVehicleRegistry[netId] = nil
        end
    end
end

local function countActive(deptId, key)
    local n = 0
    for _, rec in pairs(DeptVehicleRegistry) do
        if tostring(rec.deptId) == tostring(deptId) and vehicleKey(rec.model, rec.label) == key then
            n = n + 1
        end
    end
    return n
end

local function findVehicleEntry(deptId, model, label)
    if not (DepartmentData and DepartmentData.nodes and deptId) then return nil, nil end
    local wanted = tostring(model or ''):lower()
    for _, node in ipairs(DepartmentData.nodes) do
        if node.type == 'vehicle' or node.type == 'helipad' then
            local nodeDept = PLTServerNodes.ResolveDepartment(node.id, DepartmentData)
            if nodeDept and tostring(nodeDept) == tostring(deptId) then
                for _, veh in ipairs(node.vehicles or {}) do
                    if tostring(veh.model or ''):lower() == wanted then
                        if not label or label == '' or tostring(veh.label or '') == tostring(label) then
                            return node, veh
                        end
                    end
                end
            end
        end
    end
    return nil, nil
end

local function isVehicleOccupied(entity)
    if not entity or entity == 0 then return false end
    for _, pid in ipairs(GetPlayers() or {}) do
        local id = tonumber(pid)
        if id then
            local ped = GetPlayerPed(id)
            if ped and ped ~= 0 then
                for seat = -1, 7 do
                    if GetPedInVehicleSeat(ped, seat) == entity then
                        return true
                    end
                end
            end
        end
    end
    return false
end

local function notifyDeptMembers(deptId, msg, ntype)
    for _, pid in ipairs(GetPlayers() or {}) do
        local id = tonumber(pid)
        if id then
            local member = getMemberRecord(id)
            if member and tostring(member.dept) == tostring(deptId) then
                Framework.Notify(id, msg, ntype or 'inform')
            end
        end
    end
end

local function hasBossAccess(src)
    return PLTServerNodes.HasBossMenuAccess(src, DepartmentData, MemberData)
end

-- ============================================================
-- Garage availability (for the garage menu counts)
-- ============================================================

Framework.CreateCallback("plt_departments:server:GetGarageAvailability", function(src, cb, deptId)
    local out = {}
    gcRegistry()
    if DepartmentData and DepartmentData.nodes and deptId then
        for _, node in ipairs(DepartmentData.nodes) do
            if node.type == 'vehicle' or node.type == 'helipad' then
                local nodeDept = PLTServerNodes.ResolveDepartment(node.id, DepartmentData)
                if nodeDept and tostring(nodeDept) == tostring(deptId) then
                    for _, veh in ipairs(node.vehicles or {}) do
                        local key = vehicleKey(veh.model, veh.label)
                        out[key] = {
                            active = countActive(deptId, key),
                            limit  = tonumber(veh.limit) or 0,
                            model  = veh.model,
                            label  = veh.label,
                        }
                    end
                end
            end
        end
    end
    cb(out)
end)

-- ============================================================
-- Garage spawn approval (grade + limit + duty), server checked
-- ============================================================

Framework.CreateCallback("plt_departments:server:RequestGarageVehicle", function(src, cb, req)
    local function deny(msg) cb({ ok = false, msg = msg }) end

    -- Legacy flows without node info keep working (client trusted).
    if type(req) ~= 'table' or not req.nodeId then
        cb({ ok = true })
        return
    end

    local member, player = getMemberRecord(src)
    if not member or not member.dept or member.dept == 'none' then
        deny('You are not a member of a department.')
        return
    end

    local deptId = PLTServerNodes.ResolveDepartment(req.nodeId, DepartmentData)
    if not deptId or tostring(deptId) ~= tostring(member.dept) then
        deny('This garage does not belong to your department.')
        return
    end

    if member.onDuty == false then
        deny('You must be on duty to take a department vehicle.')
        return
    end

    local node, veh = findVehicleEntry(deptId, req.model, req.label)
    if not veh then
        deny('Vehicle not found in this garage.')
        return
    end

    local grade = tonumber(player and player.job and player.job.grade)
        or tonumber(member.grade) or 0
    local minGrade = tonumber(veh.minGrade) or 0
    if grade < minGrade then
        deny(('Your rank is too low for this vehicle (requires grade %d).'):format(minGrade))
        return
    end

    local limit = tonumber(veh.limit) or 0
    if limit > 0 then
        gcRegistry()
        if countActive(deptId, vehicleKey(veh.model, veh.label)) >= limit then
            deny(('No %s left in the garage - all of them are already out.'):format(tostring(veh.label or veh.model)))
            return
        end
    end

    cb({ ok = true })
end)

-- ============================================================
-- Registry
-- ============================================================

RegisterNetEvent("plt_departments:server:RegisterDeptVehicle", function(netId, nodeId, model, label, plate)
    local src = source
    netId = tonumber(netId)
    if not netId then return end

    local entity = NetworkGetEntityFromNetworkId(netId)
    if not entity or entity == 0 then return end

    local member, player = getMemberRecord(src)
    if not member or not member.dept or member.dept == 'none' then return end

    local deptId = member.dept
    local node, veh = findVehicleEntry(deptId, model, label)

    if veh then
        local limit = tonumber(veh.limit) or 0
        if limit > 0 then
            gcRegistry()
            if countActive(deptId, vehicleKey(veh.model, veh.label)) >= limit then
                DeleteEntity(entity)
                Framework.Notify(src, 'Vehicle limit reached. The vehicle was returned to the garage.', 'error')
                return
            end
        end
        model = veh.model
        label = veh.label
    end

    DeptVehicleRegistry[netId] = {
        deptId    = deptId,
        model     = model,
        label     = label or model,
        plate     = plate or '',
        owner     = src,
        ownerName = (player and player.name) or 'Unknown',
    }
end)

RegisterNetEvent("plt_departments:server:UnregisterDeptVehicle", function(netId)
    local src = source
    netId = tonumber(netId)
    if not netId then return end

    local rec = DeptVehicleRegistry[netId]
    if not rec then return end

    local member = getMemberRecord(src)
    if rec.owner == src or (member and tostring(member.dept) == tostring(rec.deptId)) then
        DeptVehicleRegistry[netId] = nil
    end
end)

CreateThread(function()
    while true do
        Wait(5000)
        gcRegistry()
    end
end)

-- ============================================================
-- Boss menu: vehicle list + respawn to garage
-- ============================================================

Framework.CreateCallback("plt_departments:server:GetDeptVehicles", function(src, cb)
    local member = getMemberRecord(src)
    if not member or not member.dept or member.dept == 'none' or not hasBossAccess(src) then
        cb({ vehicles = {}, garage = {} })
        return
    end

    gcRegistry()

    -- Configured garage vehicles of this department (inside/outside counts)
    local garage = {}
    if DepartmentData and DepartmentData.nodes then
        for _, node in ipairs(DepartmentData.nodes) do
            if node.type == 'vehicle' or node.type == 'helipad' then
                local nodeDept = PLTServerNodes.ResolveDepartment(node.id, DepartmentData)
                if nodeDept and tostring(nodeDept) == tostring(member.dept) then
                    for _, veh in ipairs(node.vehicles or {}) do
                        table.insert(garage, {
                            label    = veh.label,
                            model    = veh.model,
                            minGrade = tonumber(veh.minGrade) or 0,
                            limit    = tonumber(veh.limit) or 0,
                            outCount = countActive(member.dept, vehicleKey(veh.model, veh.label)),
                        })
                    end
                end
            end
        end
    end

    local out = {}
    for netId, rec in pairs(DeptVehicleRegistry) do
        if tostring(rec.deptId) == tostring(member.dept) then
            local entity = NetworkGetEntityFromNetworkId(netId)
            local coords = vector3(0.0, 0.0, 0.0)
            local occupied = false
            if entity and entity ~= 0 then
                coords = GetEntityCoords(entity)
                occupied = isVehicleOccupied(entity)
            end
            table.insert(out, {
                netId     = netId,
                label     = rec.label,
                model     = rec.model,
                plate     = rec.plate,
                ownerName = rec.ownerName,
                occupied  = occupied,
                x         = coords.x,
                y         = coords.y,
                z         = coords.z,
            })
        end
    end

    table.sort(out, function(a, b) return tostring(a.label or '') < tostring(b.label or '') end)
    cb({ vehicles = out, garage = garage })
end)

RegisterNetEvent("plt_departments:server:ReturnDeptVehicle", function(netId)
    local src = source
    netId = tonumber(netId)
    if not netId then return end

    local rec = DeptVehicleRegistry[netId]
    if not rec then return end

    local member = getMemberRecord(src)
    if not member or tostring(member.dept) ~= tostring(rec.deptId) then return end
    if not hasBossAccess(src) then return end

    if PendingRespawns[netId] then
        Framework.Notify(src, 'This vehicle is already being respawned.', 'error')
        return
    end

    local entity = NetworkGetEntityFromNetworkId(netId)
    if entity and entity ~= 0 then
        if isVehicleOccupied(entity) then
            Framework.Notify(src, 'This vehicle is occupied and cannot be respawned.', 'error')
            return
        end
        DeleteEntity(entity)
    end

    DeptVehicleRegistry[netId] = nil
    Framework.Notify(src, 'Vehicle returned to the garage.', 'success')
end)

RegisterNetEvent("plt_departments:server:RespawnDeptVehicles", function()
    local src = source

    local member = getMemberRecord(src)
    if not member or not member.dept or member.dept == 'none' then return end

    if not hasBossAccess(src) then
        Framework.Notify(src, 'You do not have boss menu access.', 'error')
        return
    end

    local deptId = member.dept
    local seconds = respawnSeconds()

    gcRegistry()

    local netIds = {}
    for netId, rec in pairs(DeptVehicleRegistry) do
        if tostring(rec.deptId) == tostring(deptId) then
            table.insert(netIds, netId)
            PendingRespawns[netId] = true
        end
    end

    local warnMsg = ('Department vehicles will respawn in %d seconds. Please return them to the garage.'):format(seconds)
    notifyDeptMembers(deptId, warnMsg, 'inform')

    CreateThread(function()
        -- second warning halfway through the countdown
        Wait(math.floor(seconds * 1000 / 2))
        notifyDeptMembers(deptId, warnMsg, 'inform')

        Wait(seconds * 1000 - math.floor(seconds * 1000 / 2))
        gcRegistry()

        local removed, skipped = 0, 0
        for _, netId in ipairs(netIds) do
            PendingRespawns[netId] = nil
            local entity = NetworkGetEntityFromNetworkId(netId)
            if entity and entity ~= 0 then
                if isVehicleOccupied(entity) then
                    skipped = skipped + 1 -- keep it registered, it is still out
                else
                    DeleteEntity(entity)
                    removed = removed + 1
                    DeptVehicleRegistry[netId] = nil
                end
            else
                DeptVehicleRegistry[netId] = nil
            end
        end

        local msg = ('Department vehicles respawned (%d returned'):format(removed)
        if skipped > 0 then
            msg = msg .. (', %d occupied kept'):format(skipped)
        end
        msg = msg .. ').'
        notifyDeptMembers(deptId, msg, 'success')
    end)
end)

-- Single vehicle respawn: warns every online member of the department
-- twice (start + halfway) with the vehicle label and plate, then returns
-- the vehicle after the countdown. Occupied vehicles are never touched.
RegisterNetEvent("plt_departments:server:RespawnDeptVehicle", function(netId)
    local src = source
    netId = tonumber(netId)
    if not netId then return end

    local rec = DeptVehicleRegistry[netId]
    if not rec then return end

    local member = getMemberRecord(src)
    if not member or tostring(member.dept) ~= tostring(rec.deptId) then return end
    if not hasBossAccess(src) then return end

    if PendingRespawns[netId] then
        Framework.Notify(src, 'This vehicle is already being respawned.', 'error')
        return
    end

    local entity = NetworkGetEntityFromNetworkId(netId)
    if entity and entity ~= 0 and isVehicleOccupied(entity) then
        Framework.Notify(src, 'This vehicle is occupied and cannot be respawned.', 'error')
        return
    end

    local deptId  = rec.deptId
    local seconds = respawnSeconds()
    local label   = tostring(rec.label or rec.model or 'Vehicle')
    local plate   = (rec.plate and rec.plate ~= '') and tostring(rec.plate) or tostring(rec.model or 'vehicle')
    local warnMsg = ('Vehicle %s (%s) will respawn in %d seconds.'):format(label, plate, seconds)

    PendingRespawns[netId] = true
    notifyDeptMembers(deptId, warnMsg, 'inform')

    CreateThread(function()
        -- second warning halfway through the countdown
        Wait(math.floor(seconds * 1000 / 2))
        notifyDeptMembers(deptId, warnMsg, 'inform')

        Wait(seconds * 1000 - math.floor(seconds * 1000 / 2))
        PendingRespawns[netId] = nil

        local ent = NetworkGetEntityFromNetworkId(netId)
        if ent and ent ~= 0 then
            if isVehicleOccupied(ent) then
                Framework.Notify(src, 'Vehicle became occupied - respawn cancelled.', 'error')
            else
                DeleteEntity(ent)
                DeptVehicleRegistry[netId] = nil
                notifyDeptMembers(deptId, ('Vehicle %s (%s) respawned.'):format(label, plate), 'success')
            end
        else
            DeptVehicleRegistry[netId] = nil
        end
    end)
end)
