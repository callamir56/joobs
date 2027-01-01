-- ============================================================
-- Server Jobs manager (JOBS tab in /managedepts)
--
-- Reads and manages the framework jobs that already exist on the
-- server:
--   ESX: the `jobs` + `job_grades` database tables (full CRUD).
--   QB:  jobs are read from the framework shared jobs table
--        (read-only here - edit shared/jobs.lua), department
--        binding still works the same way.
--
-- Every action is restricted to the same admins that can open
-- /managedepts (IsPlayerAuthorized: gamemaster group / ACE /
-- AuthorizedLicenses from shared/config.lua).
--
-- "Binding" a job as a department creates a plt department node
-- (frameworkJob = job name) plus a linked rank node built from the
-- job grades, saves it and re-syncs online players - so members of
-- that job immediately become department members (F6 menu, boss
-- menu, armory...). Unbinding an auto-created department removes
-- those auto-created nodes again.
-- ============================================================

local function isAuthorized(src)
    if IsPlayerAuthorized then
        return IsPlayerAuthorized(src) == true
    end
    return false
end

local function err(code, message, extra)
    local result = { ok = false, error = code, message = message }
    if extra then
        for k, v in pairs(extra) do result[k] = v end
    end
    return result
end

local function noPermission()
    return err("no_permission", "You do not have permission to manage server jobs (gamemaster only).")
end

local function trim(value)
    local s = tostring(value or "")
    s = s:gsub("^%s+", ""):gsub("%s+$", "")
    return s
end

local function lowerTrim(value)
    return trim(value):lower()
end

local function protectedJobs()
    local list = { unemployed = true }
    local cfg = Config and Config.ServerJobs and Config.ServerJobs.ProtectedJobs
    if cfg then
        for _, name in ipairs(cfg) do
            list[tostring(name):lower()] = true
        end
    end
    return list
end

local function isProtectedJob(name)
    return protectedJobs()[lowerTrim(name)] == true
end

local function allowDeleteWithPlayers()
    return Config and Config.ServerJobs and Config.ServerJobs.allowDeleteWithPlayers == true
end

-- ---------- validation ----------
local function validateJobName(value)
    local name = lowerTrim(value)
    if name == "" or #name > 50 then return nil end
    if not name:match("^[a-z][a-z0-9_]*$") then return nil end
    return name
end

local function validateJobType(value)
    local t = lowerTrim(value)
    if t == "" then t = "civ" end
    if #t > 20 or not t:match("^[a-z][a-z0-9_]*$") then return nil end
    return t
end

local function validateLabel(value, maxLen)
    local s = trim(value)
    if s == "" or #s > (maxLen or 50) then return nil end
    return s
end

local function validateGradeInput(g)
    if type(g) ~= "table" then return nil end
    local grade = tonumber(g.grade)
    if not grade or grade ~= math.floor(grade) or grade < 0 or grade > 100 then return nil end

    local name = lowerTrim(g.name)
    if name == "" or #name > 50 or not name:match("^[a-z][a-z0-9_]*$") then return nil end

    local label = validateLabel(g.label, 50)
    if not label then return nil end

    local salary = tonumber(g.salary) or 0
    salary = math.floor(salary)
    if salary < 0 or salary > 100000000 then return nil end

    local skinMale = g.skin_male
    if skinMale == nil then skinMale = g.skinMale end
    local skinFemale = g.skin_female
    if skinFemale == nil then skinFemale = g.skinFemale end
    if type(skinMale) == "table" then skinMale = json.encode(skinMale) end
    if type(skinFemale) == "table" then skinFemale = json.encode(skinFemale) end
    if type(skinMale) ~= "string" or skinMale == "" then skinMale = "{}" end
    if type(skinFemale) ~= "string" or skinFemale == "" then skinFemale = "{}" end

    return {
        grade       = grade,
        name        = name,
        label       = label,
        salary      = salary,
        skin_male   = skinMale,
        skin_female = skinFemale,
    }
end

local function validateGrades(list)
    if type(list) ~= "table" then return nil end
    local grades = {}
    local seenLevels = {}
    local seenNames = {}
    for _, g in ipairs(list) do
        local clean = validateGradeInput(g)
        if not clean then return nil end
        if seenLevels[clean.grade] or seenNames[clean.name] then return nil end
        seenLevels[clean.grade] = true
        seenNames[clean.name] = true
        table.insert(grades, clean)
    end
    if #grades == 0 then return nil end
    table.sort(grades, function(a, b) return a.grade < b.grade end)
    return grades
end

-- ---------- low level DB helpers ----------

local function fetchAllSafe(query, params)
    local ok, rows = pcall(function()
        return MySQL.Sync.fetchAll(query, params or {})
    end)
    if ok then return rows end
    return nil
end

local function executeSafe(query, params)
    local ok, res = pcall(function()
        return MySQL.Sync.execute(query, params or {})
    end)
    return ok, res
end

local function decodeSkin(value)
    if type(value) == "table" then return value end
    if type(value) == "string" and value ~= "" then
        local ok, decoded = pcall(json.decode, value)
        if ok and type(decoded) == "table" then return decoded end
    end
    return {}
end

-- ---------- ESX fetch ----------

local function fetchESXGradesRaw()
    local rows = fetchAllSafe(
        "SELECT job_name, grade, name, label, salary, skin_male, skin_female FROM job_grades ORDER BY job_name ASC, grade ASC",
        {})
    if rows == nil then
        -- Older/newer schema without skin columns.
        rows = fetchAllSafe(
            "SELECT job_name, grade, name, label, salary FROM job_grades ORDER BY job_name ASC, grade ASC",
            {}) or {}
        for _, row in ipairs(rows) do
            row.skin_male = "{}"
            row.skin_female = "{}"
        end
    end
    return rows
end

local function fetchESXCounts()
    local counts = {}
    local rows = fetchAllSafe("SELECT job, COUNT(*) AS c FROM users GROUP BY job", {})
    if rows then
        for _, row in ipairs(rows) do
            if row.job then
                counts[tostring(row.job):lower()] = tonumber(row.c) or 0
            end
        end
    end
    return counts
end

local function countUsersWithJob(jobName, grade)
    local rows = nil
    if grade ~= nil then
        rows = fetchAllSafe(
            "SELECT COUNT(*) AS c FROM users WHERE LOWER(job) = LOWER(?) AND job_grade = ?",
            { jobName, grade })
    else
        rows = fetchAllSafe(
            "SELECT COUNT(*) AS c FROM users WHERE LOWER(job) = LOWER(?)",
            { jobName })
    end
    if rows and rows[1] then
        return tonumber(rows[1].c) or 0
    end
    return 0
end

local function deptIdForJob(jobName)
    if PLTServerNodes and PLTServerNodes.GetNodeIdFromFrameworkJob then
        return PLTServerNodes.GetNodeIdFromFrameworkJob(jobName, DepartmentData)
    end
    return nil
end

local function memberCountForJob(jobName, esxCounts)
    if esxCounts and esxCounts[jobName:lower()] ~= nil then
        return esxCounts[jobName:lower()]
    end
    local count = 0
    for _, member in pairs(MemberData or {}) do
        if member.dept and member.dept ~= "none" then
            local resolved = deptIdForJob(tostring(member.dept)) or member.dept
            if tostring(resolved):lower() == jobName:lower() then
                count = count + 1
            end
        end
    end
    return count
end

local function fetchESXJobs()
    local jobRows = fetchAllSafe(
        "SELECT name, label, type, whitelisted FROM jobs ORDER BY name ASC", {}) or {}
    local gradeRows = fetchESXGradesRaw()
    local counts = fetchESXCounts()

    local gradesByJob = {}
    for _, row in ipairs(gradeRows) do
        local jobName = tostring(row.job_name or ""):lower()
        if jobName ~= "" then
            gradesByJob[jobName] = gradesByJob[jobName] or {}
            table.insert(gradesByJob[jobName], {
                grade       = tonumber(row.grade) or 0,
                name        = tostring(row.name or ""),
                label       = tostring(row.label or ""),
                salary      = tonumber(row.salary) or 0,
                skin_male   = tostring(row.skin_male or "{}"),
                skin_female = tostring(row.skin_female or "{}"),
            })
        end
    end

    local jobs = {}
    for _, row in ipairs(jobRows) do
        local name = tostring(row.name or ""):lower()
        if name ~= "" then
            local deptId = deptIdForJob(name)
            table.insert(jobs, {
                name         = name,
                label        = tostring(row.label or name),
                type         = tostring(row.type or "civ"),
                whitelisted  = (tonumber(row.whitelisted) or 0) == 1,
                memberCount  = memberCountForJob(name, counts),
                isDepartment = deptId ~= nil,
                deptId       = deptId,
                grades       = gradesByJob[name] or {},
            })
        end
    end

    table.sort(jobs, function(a, b) return a.name < b.name end)
    return jobs
end

-- ---------- QB fetch (read-only) ----------

local function fetchQBJobs()
    local jobsTable = nil
    if Framework and Framework.Core and Framework.Core.Shared and Framework.Core.Shared.Jobs then
        jobsTable = Framework.Core.Shared.Jobs
    end
    if not jobsTable and GetResourceState("qbx_core") == "started" then
        pcall(function() jobsTable = exports.qbx_core:GetJobs() end)
    end
    if not jobsTable and GetResourceState("qb-core") == "started" then
        pcall(function()
            local core = exports["qb-core"]:GetCoreObject()
            if core and core.Shared and core.Shared.Jobs then jobsTable = core.Shared.Jobs end
        end)
    end

    local jobs = {}
    if type(jobsTable) == "table" then
        for jobName, entry in pairs(jobsTable) do
            if type(entry) == "table" then
                local name = tostring(jobName):lower()
                local grades = {}
                local rawGrades = entry.grades
                if type(rawGrades) == "table" then
                    for key, grade in pairs(rawGrades) do
                        if type(grade) == "table" then
                            local level = tonumber(grade.level) or tonumber(key) or 0
                            table.insert(grades, {
                                grade       = level,
                                name        = tostring(grade.name or ("grade" .. level)),
                                label       = tostring(grade.label or grade.name or ("Grade " .. level)),
                                salary      = tonumber(grade.payment or grade.salary) or 0,
                                skin_male   = "{}",
                                skin_female = "{}",
                            })
                        end
                    end
                end
                table.sort(grades, function(a, b) return a.grade < b.grade end)

                local deptId = deptIdForJob(name)
                table.insert(jobs, {
                    name         = name,
                    label        = tostring(entry.label or name),
                    type         = tostring(entry.type or "civ"),
                    whitelisted  = entry.whitelisted == true,
                    memberCount  = memberCountForJob(name, nil),
                    isDepartment = deptId ~= nil,
                    deptId       = deptId,
                    grades       = grades,
                })
            end
        end
    end

    table.sort(jobs, function(a, b) return a.name < b.name end)
    return jobs
end

local function fetchAllJobs()
    if Framework.Type == "qb" then
        return fetchQBJobs()
    end
    return fetchESXJobs()
end

local function findJobInList(jobs, jobName)
    if not jobName then return nil end
    local wanted = jobName:lower()
    for _, job in ipairs(jobs or {}) do
        if job.name == wanted then return job end
    end
    return nil
end

-- ---------- ESX in-memory cache refresh (best effort) ----------
-- ESX loads jobs from the DB at startup. Updating the shared Jobs
-- table here makes most changes go live immediately; a restart of
-- es_extended / the server always works and is hinted in the UI.

local function esxCacheUpsert(job)
    if Framework.Type ~= "esx" then return end
    pcall(function()
        if not (Framework.Core and type(Framework.Core.Jobs) == "table") then return end
        local jobsTable = Framework.Core.Jobs
        local existing = jobsTable[job.name] or {}

        local existingFirstKey = type(existing.grades) == "table" and next(existing.grades) or nil
        local grades = {}
        for _, g in ipairs(job.grades or {}) do
            local entry = {
                label       = g.label,
                salary      = g.salary,
                skin_male   = decodeSkin(g.skin_male),
                skin_female = decodeSkin(g.skin_female),
            }
            if type(existingFirstKey) == "number" then
                grades[g.grade] = entry
            else
                grades[g.name] = entry
            end
        end

        local rebuilt = {}
        for k, v in pairs(existing) do rebuilt[k] = v end
        rebuilt.label = job.label
        rebuilt.grades = grades
        if existing.whitelisted ~= nil then rebuilt.whitelisted = job.whitelisted end
        if existing.type ~= nil then rebuilt.type = job.type end
        jobsTable[job.name] = rebuilt
    end)
end

local function esxCacheRemove(jobName)
    if Framework.Type ~= "esx" then return end
    pcall(function()
        if Framework.Core and type(Framework.Core.Jobs) == "table" then
            Framework.Core.Jobs[jobName] = nil
        end
    end)
end

local function refreshCacheForJob(jobName)
    local job = findJobInList(fetchAllJobs(), jobName)
    if job then
        esxCacheUpsert(job)
    else
        esxCacheRemove(jobName)
    end
    return job
end

-- ---------- department binding ----------

local function getNodeById(nodeId)
    if PLTServerNodes and PLTServerNodes.GetNodeById then
        return PLTServerNodes.GetNodeById(nodeId, DepartmentData)
    end
    return nil
end

local function uniqueNodeId(base)
    local candidate = tostring(base or "dept"):lower():gsub("[^%w_]", "_")
    candidate = candidate:gsub("^_+", ""):gsub("_+$", "")
    if candidate == "" then candidate = "dept" end
    local id = candidate
    local i = 2
    while getNodeById(id) do
        id = candidate .. "_" .. i
        i = i + 1
    end
    return id
end

local function syncOnlinePlayersWithJob(jobName)
    local wanted = jobName:lower()
    for _, playerId in ipairs(GetPlayers() or {}) do
        local src = tonumber(playerId)
        if src then
            local player = Framework.GetPlayer(src)
            local currentJob = (player and player.job and player.job.name)
                and tostring(player.job.name):lower() or ""
            if currentJob == wanted then
                SyncPlayerMemberData(src)
            end
        end
    end
end

local function bindJobAsDepartment(jobName, jobLabel, grades)
    local existingDeptId = deptIdForJob(jobName)
    if existingDeptId then
        if PLTLibServer and PLTLibServer.EnsureDepartmentRanks then
            PLTLibServer.EnsureDepartmentRanks(existingDeptId)
        end
        return existingDeptId, false
    end

    DepartmentData.nodes = DepartmentData.nodes or {}
    DepartmentData.links = DepartmentData.links or {}

    local maxX = 0
    for _, node in ipairs(DepartmentData.nodes) do
        if tonumber(node.x) and tonumber(node.x) > maxX then maxX = tonumber(node.x) end
    end

    local deptId = uniqueNodeId(jobName)
    local deptX = maxX + 250

    table.insert(DepartmentData.nodes, {
        id              = deptId,
        label           = jobLabel,
        type            = "department",
        frameworkJob    = jobName,
        autoBound       = true,
        officerBlipColor = 1,
        x               = deptX,
        y               = 150,
    })

    -- Linked rank node built from the job grades, so boss menu access,
    -- rank labels and salaries work out of the box.
    local rankId = uniqueNodeId(jobName .. "_ranks")
    local maxGrade = 0
    for _, g in ipairs(grades or {}) do
        if g.grade > maxGrade then maxGrade = g.grade end
    end
    local ranks = {}
    for _, g in ipairs(grades or {}) do
        table.insert(ranks, {
            level     = g.grade,
            name      = g.label,
            pay       = g.salary,
            bossMenu  = g.grade >= maxGrade,
        })
    end

    table.insert(DepartmentData.nodes, {
        id        = rankId,
        label     = jobLabel .. " Ranks",
        type      = "rank",
        autoBound = true,
        ranks     = ranks,
        x         = deptX,
        y         = 380,
    })
    table.insert(DepartmentData.links, { from = deptId, to = rankId })

    if SaveDepartments then SaveDepartments() end

    if PLTLibServer and PLTLibServer.EnsureDepartmentRanks then
        PLTLibServer.EnsureDepartmentRanks(deptId)
    end

    -- Players already online with this job become members right away.
    syncOnlinePlayersWithJob(jobName)

    return deptId, true
end

local function unbindJobDepartment(jobName)
    local deptId = deptIdForJob(jobName)
    if not deptId then return nil end

    DepartmentData.nodes = DepartmentData.nodes or {}
    DepartmentData.links = DepartmentData.links or {}

    local node = getNodeById(deptId)
    if node and node.autoBound then
        local removeIds = { [tostring(deptId)] = true }

        -- Remove auto-created rank nodes linked to this department too.
        for _, link in ipairs(DepartmentData.links) do
            local otherId = nil
            if tostring(link.from) == tostring(deptId) then otherId = link.to end
            if tostring(link.to) == tostring(deptId) then otherId = link.from end
            if otherId then
                local other = getNodeById(otherId)
                if other and other.type == "rank" and other.autoBound then
                    removeIds[tostring(otherId)] = true
                end
            end
        end

        local keptNodes = {}
        for _, n in ipairs(DepartmentData.nodes) do
            if not removeIds[tostring(n.id)] then
                table.insert(keptNodes, n)
            end
        end
        DepartmentData.nodes = keptNodes

        local keptLinks = {}
        for _, link in ipairs(DepartmentData.links) do
            if not removeIds[tostring(link.from)] and not removeIds[tostring(link.to)] then
                table.insert(keptLinks, link)
            end
        end
        DepartmentData.links = keptLinks
    elseif node then
        -- Manually configured department: only clear the job binding.
        node.frameworkJob = ""
    end

    if SaveDepartments then SaveDepartments() end

    -- Players with this job are no longer members: purge their records.
    syncOnlinePlayersWithJob(jobName)

    return deptId
end

-- ---------- ESX grade writes ----------

local function upsertGradeESX(jobName, g)
    local ok = executeSafe(
        "INSERT INTO job_grades (job_name, grade, name, label, salary, skin_male, skin_female) VALUES (?, ?, ?, ?, ?, ?, ?) "
        .. "ON DUPLICATE KEY UPDATE name = VALUES(name), label = VALUES(label), salary = VALUES(salary), skin_male = VALUES(skin_male), skin_female = VALUES(skin_female)",
        { jobName, g.grade, g.name, g.label, g.salary, g.skin_male, g.skin_female })

    if not ok then
        -- Schema without skin columns.
        ok = executeSafe(
            "INSERT INTO job_grades (job_name, grade, name, label, salary) VALUES (?, ?, ?, ?, ?) "
            .. "ON DUPLICATE KEY UPDATE name = VALUES(name), label = VALUES(label), salary = VALUES(salary)",
            { jobName, g.grade, g.name, g.label, g.salary })
    end

    return ok
end

-- ---------- action handling ----------

local function successWithJobs(extra)
    local result = { ok = true }
    result.framework = Framework.Type or "esx"
    result.jobs = fetchAllJobs()
    if Framework.Type == "esx" then
        result.restartRequired = true
    end
    if extra then
        for k, v in pairs(extra) do result[k] = v end
    end
    return result
end

local function handleCreate(payload)
    local jobInput = payload.job or {}
    local name = validateJobName(jobInput.name)
    if not name then
        return err("invalid_name", "Job name must start with a letter and only contain a-z, 0-9 and _ (max 50 chars).")
    end

    local existingRows = fetchAllSafe("SELECT name FROM jobs WHERE LOWER(name) = LOWER(?)", { name })
    if existingRows and existingRows[1] then
        return err("job_exists", "A job named '" .. name .. "' already exists.")
    end

    local label = validateLabel(jobInput.label, 50)
    if not label then
        return err("invalid_label", "Job label is required (max 50 chars).")
    end

    local jobType = validateJobType(jobInput.type)
    if not jobType then
        return err("invalid_type", "Job type is invalid (letters, numbers and _ only).")
    end

    local grades = validateGrades(jobInput.grades)
    if not grades then
        return err("invalid_grades", "Add at least one valid grade. Grade numbers and names must be unique, salary must be 0 or higher.")
    end

    local whitelisted = jobInput.whitelisted == true and 1 or 0

    local ok = executeSafe(
        "INSERT INTO jobs (name, label, type, whitelisted) VALUES (?, ?, ?, ?)",
        { name, label, jobType, whitelisted })
    if not ok then
        return err("db_error", "Could not create the job in the database. Check the server console.")
    end

    for _, g in ipairs(grades) do
        if not upsertGradeESX(name, g) then
            -- Roll back so a half-created job never remains.
            executeSafe("DELETE FROM job_grades WHERE LOWER(job_name) = LOWER(?)", { name })
            executeSafe("DELETE FROM jobs WHERE LOWER(name) = LOWER(?)", { name })
            return err("db_error", "Could not save grade " .. g.grade .. " - job creation was rolled back.")
        end
    end

    refreshCacheForJob(name)

    local deptId = nil
    if payload.bindDepartment == true then
        deptId = bindJobAsDepartment(name, label, grades)
    end

    return successWithJobs({ createdJob = name, deptId = deptId })
end

local function handleUpdate(payload)
    local jobInput = payload.job or {}
    local name = validateJobName(jobInput.name)
    if not name then
        return err("invalid_name", "Invalid job name.")
    end

    local rows = fetchAllSafe("SELECT name FROM jobs WHERE LOWER(name) = LOWER(?)", { name })
    if not (rows and rows[1]) then
        return err("job_not_found", "Job '" .. name .. "' no longer exists.")
    end

    local label = validateLabel(jobInput.label, 50)
    if not label then
        return err("invalid_label", "Job label is required (max 50 chars).")
    end

    local jobType = validateJobType(jobInput.type)
    if not jobType then
        return err("invalid_type", "Job type is invalid (letters, numbers and _ only).")
    end

    local whitelisted = jobInput.whitelisted == true and 1 or 0
    local ok = executeSafe(
        "UPDATE jobs SET label = ?, type = ?, whitelisted = ? WHERE LOWER(name) = LOWER(?)",
        { label, jobType, whitelisted, name })
    if not ok then
        return err("db_error", "Could not update the job. Check the server console.")
    end

    -- Keep a bound department label in sync when it was auto-created.
    local deptId = deptIdForJob(name)
    if deptId then
        local node = getNodeById(deptId)
        if node and node.autoBound then
            node.label = label
            if SaveDepartments then SaveDepartments() end
        end
    end

    refreshCacheForJob(name)
    return successWithJobs({ updatedJob = name })
end

local function handleDelete(payload)
    local name = validateJobName(payload.name or (payload.job and payload.job.name))
    if not name then
        return err("invalid_name", "Invalid job name.")
    end

    if isProtectedJob(name) then
        return err("protected_job", "The '" .. name .. "' job can never be deleted.")
    end

    local rows = fetchAllSafe("SELECT name FROM jobs WHERE LOWER(name) = LOWER(?)", { name })
    if not (rows and rows[1]) then
        return err("job_not_found", "Job '" .. name .. "' no longer exists.")
    end

    local playerCount = countUsersWithJob(name, nil)
    if playerCount > 0 and not allowDeleteWithPlayers() then
        return err("job_has_players",
            "Cannot delete '" .. name .. "': " .. playerCount .. " player(s) still have this job. "
            .. "Set their job to something else first (or enable Config.ServerJobs.allowDeleteWithPlayers).",
            { count = playerCount })
    end

    -- Unbind first so no department node points at a missing job.
    unbindJobDepartment(name)

    executeSafe("DELETE FROM job_grades WHERE LOWER(job_name) = LOWER(?)", { name })
    local ok = executeSafe("DELETE FROM jobs WHERE LOWER(name) = LOWER(?)", { name })
    if not ok then
        return err("db_error", "Could not delete the job. Check the server console.")
    end

    esxCacheRemove(name)
    syncOnlinePlayersWithJob(name)

    return successWithJobs({ deletedJob = name })
end

local function handleUpsertGrade(payload)
    local jobInput = payload.job or {}
    local name = validateJobName(jobInput.name)
    if not name then
        return err("invalid_name", "Invalid job name.")
    end

    local rows = fetchAllSafe("SELECT name FROM jobs WHERE LOWER(name) = LOWER(?)", { name })
    if not (rows and rows[1]) then
        return err("job_not_found", "Job '" .. name .. "' no longer exists.")
    end

    local grade = validateGradeInput(payload.grade or {})
    if not grade then
        return err("invalid_grade", "Invalid grade. Level 0-100 is required, label is required, salary must be 0 or higher.")
    end

    if not upsertGradeESX(name, grade) then
        return err("db_error", "Could not save the grade. Check the server console.")
    end

    refreshCacheForJob(name)
    return successWithJobs({ updatedJob = name, updatedGrade = grade.grade })
end

local function handleDeleteGrade(payload)
    local jobInput = payload.job or {}
    local name = validateJobName(payload.name or jobInput.name)
    if not name then
        return err("invalid_name", "Invalid job name.")
    end

    local gradeLevel = tonumber(payload.grade)
    if gradeLevel == nil then
        gradeLevel = tonumber(payload.grade and payload.grade.grade)
    end
    if not gradeLevel or gradeLevel ~= math.floor(gradeLevel) then
        return err("invalid_grade", "Invalid grade level.")
    end

    local jobs = fetchAllJobs()
    local job = findJobInList(jobs, name)
    if not job then
        return err("job_not_found", "Job '" .. name .. "' no longer exists.")
    end

    if #job.grades <= 1 then
        return err("last_grade", "Cannot delete the last grade of a job. Add another grade first.")
    end

    local exists = false
    for _, g in ipairs(job.grades) do
        if g.grade == gradeLevel then exists = true break end
    end
    if not exists then
        return err("grade_not_found", "Grade " .. gradeLevel .. " does not exist on '" .. name .. "'.")
    end

    local playerCount = countUsersWithJob(name, gradeLevel)
    if playerCount > 0 then
        return err("grade_has_players",
            "Cannot delete grade " .. gradeLevel .. ": " .. playerCount .. " player(s) still have it.",
            { count = playerCount })
    end

    local ok = executeSafe(
        "DELETE FROM job_grades WHERE LOWER(job_name) = LOWER(?) AND grade = ?",
        { name, gradeLevel })
    if not ok then
        return err("db_error", "Could not delete the grade. Check the server console.")
    end

    refreshCacheForJob(name)
    return successWithJobs({ updatedJob = name, deletedGrade = gradeLevel })
end

local function handleBind(payload)
    local jobInput = payload.job or {}
    local name = validateJobName(payload.name or jobInput.name)
    if not name then
        return err("invalid_name", "Invalid job name.")
    end

    local jobs = fetchAllJobs()
    local job = findJobInList(jobs, name)
    if not job then
        return err("job_not_found", "Job '" .. name .. "' no longer exists.")
    end

    local deptId, created = bindJobAsDepartment(name, job.label, job.grades)
    return successWithJobs({
        boundJob = name,
        deptId = deptId,
        deptCreated = created == true,
    })
end

local function handleUnbind(payload)
    local jobInput = payload.job or {}
    local name = validateJobName(payload.name or jobInput.name)
    if not name then
        return err("invalid_name", "Invalid job name.")
    end

    local deptId = unbindJobDepartment(name)
    if not deptId then
        return err("not_bound", "Job '" .. name .. "' is not bound as a department.")
    end

    return successWithJobs({ unboundJob = name, deptId = deptId })
end

local function handleAction(src, payload)
    if not (Config and Config.ServerJobs and Config.ServerJobs.enabled == false) then
        -- enabled by default
    else
        return err("disabled", "The Server Jobs manager is disabled in config.lua (Config.ServerJobs.enabled).")
    end

    if not isAuthorized(src) then
        return noPermission()
    end

    payload = payload or {}
    local action = tostring(payload.action or ""):lower()

    if action == "bindDepartment" or action == "unbindDepartment" then
        if action == "bindDepartment" then
            return handleBind(payload)
        end
        return handleUnbind(payload)
    end

    if Framework.Type == "qb" then
        return err("qb_readonly",
            "On QBCore jobs live in shared/jobs.lua and cannot be created or edited in the database here. "
            .. "Binding a job as a department still works. For full job CRUD use ESX (jobs / job_grades tables).")
    end

    if Framework.Type ~= "esx" then
        return err("unsupported_framework", "Server Jobs manager requires ESX (database jobs) or QBCore (read-only).")
    end

    if action == "createJob" then
        return handleCreate(payload)
    elseif action == "updateJob" then
        return handleUpdate(payload)
    elseif action == "deleteJob" then
        return handleDelete(payload)
    elseif action == "upsertGrade" then
        return handleUpsertGrade(payload)
    elseif action == "deleteGrade" then
        return handleDeleteGrade(payload)
    end

    return err("unknown_action", "Unknown job action: " .. action)
end

-- ---------- callbacks ----------

Framework.CreateCallback("plt_departments:server:getServerJobs", function(src, cb)
    if not isAuthorized(src) then
        cb(noPermission())
        return
    end

    if Config and Config.ServerJobs and Config.ServerJobs.enabled == false then
        cb(err("disabled", "The Server Jobs manager is disabled in config.lua (Config.ServerJobs.enabled)."))
        return
    end

    local ok, jobs = pcall(fetchAllJobs)
    if not ok then
        cb(err("fetch_failed", "Could not read jobs from the database. Check the server console for errors."))
        return
    end

    cb({
        ok = true,
        framework = Framework.Type or "esx",
        jobs = jobs or {},
    })
end)

Framework.CreateCallback("plt_departments:server:serverJobAction", function(src, cb, payload)
    local ok, result = pcall(handleAction, src, payload or {})
    if not ok then
        print("^1[plt_departments] serverJobAction failed:^7 " .. tostring(result))
        cb(err("server_error", "Something went wrong on the server. Check the server console."))
        return
    end
    cb(result)
end)
