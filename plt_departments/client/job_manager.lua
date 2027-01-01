-- ============================================================
-- Server Jobs manager (JOBS tab in /managedepts)
-- Client bridge: NUI (web/job_manager.js) <-> server callbacks
-- in server/job_manager.lua. Authorization is enforced on the
-- server, these callbacks only forward the requests.
-- ============================================================

RegisterNUICallback("getServerJobs", function(data, cb)
    Framework.TriggerCallback("plt_departments:server:getServerJobs", function(result)
        cb(result or { ok = false, error = "no_response", message = "No response from the server." })
    end)
end)

RegisterNUICallback("serverJobAction", function(data, cb)
    Framework.TriggerCallback("plt_departments:server:serverJobAction", function(result)
        cb(result or { ok = false, error = "no_response", message = "No response from the server." })
    end, data)
end)
