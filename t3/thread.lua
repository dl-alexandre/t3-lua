-- Lifecycle facts from a shell row, following T3.Thread.Status and
-- T3.Thread.Request. nil means the server didn't supply enough information.
local json = require("t3.json")
local Thread = {}

local ended = { idle=true, completed=true, interrupted=true, failed=true, cancelled=true, rolled_back=true }
local active = { preparing=true, starting=true, running=true, waiting=true }
local input = {
  user_input=true, permission=true, command=true, ["file-read"]=true,
  ["file-change"]=true, ["mcp-elicitation"]=true,
}

local function flag(v)
  if type(v) == "boolean" then return v end
end

-- T3 DateTimeUtc values have a UTC suffix and optional fractional seconds.
-- Normalize fractions before sorting or comparing a reopened thread.
local function instant(v)
  if type(v) ~= "string" then return end
  local date, tail = v:match("^(%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%d)(.*)$")
  if not date then return end
  tail = tail:gsub("%+00:00$", "Z")
  if tail == "Z" then return date end
  local fraction = tail:match("^%.(%d+)Z$")
  if fraction then
    fraction = fraction:gsub("0+$", "")
    return fraction == "" and date or (date .. "." .. fraction)
  end
end

local function settled(row)
  local override = row.settledOverride
  if override == "settled" then return true end
  if override == "active" then return false end
  if override ~= nil and override ~= json.null then return end
  if row.settledAt == json.null then return false end
  local at = instant(row.settledAt)
  if at then
    if row.unsettledAt == nil or row.unsettledAt == json.null then return true end
    local reopened = instant(row.unsettledAt)
    if reopened then return at >= reopened end
  end
end

local function stale(row, req)
  local finished = ended[row.status] and not active[row.activityRunStatus]
    and type(row.activeRunId) ~= "string"
  if finished and req.userOnly == true then
    local card = instant(req.createdAt) or instant(req.requestedAt)
    local last = instant(row.latestUserAuthoredMessageAt)
    return card and last and last > card
  end
  return finished or (type(req.runId) == "string" and type(row.latestRunId) == "string"
    and req.runId ~= row.latestRunId and req.runId ~= row.activeRunId)
end

local function request(row)
  local req, count = row.pendingRuntimeRequest, row.pendingRequestCount
  if req == json.null or count == 0 then return { pending=false, blocking=false, user_only=false } end
  if type(req) ~= "table" or json.is_array(req) then
    if type(count) == "number" and count > 0 then return { pending=true } end
    return {}
  end
  if stale(row, req) then return { pending=false, blocking=false, user_only=false } end
  return {
    pending = true, blocking = flag(req.blocking), user_only = flag(req.userOnly),
    id = type(req.id) == "string" and req.id or nil,
    created_at = type(req.createdAt) == "string" and req.createdAt
      or type(req.requestedAt) == "string" and req.requestedAt or nil,
    kind = type(req.kind) == "string" and req.kind or nil,
  }
end

local function needs_input(req)
  if req.blocking == false or req.kind == "auth_refresh" then return false end
  if req.blocking and (req.user_only or input[req.kind]) then return true end
end

local function holds(task, wake)
  if type(task) ~= "table" then return end
  if task.awaited == true or task.kind == "subagent" or task.kind == "background_task" then return true end
  if task.kind == "command" then return false end
  if task.kind == "monitor" then
    if wake == false then return false end
    if type(task.taskId) == "string" then
      if task.taskId:match("^pull%-request%-watch:") then return false end
      return flag(wake)
    end
  end
end

function Thread.status(row)
  local req = request(row)
  local facts = {
    run_status = type(row.status) == "string" and row.status or nil,
    activity_run_status = type(row.activityRunStatus) == "string" and row.activityRunStatus or nil,
    request = req, blocking_request = req.blocking, waiting_for_user = needs_input(req),
    settled = settled(row), updated = instant(row.updatedAt) or "",
  }
  if row.location == "archive" or (row.archivedAt ~= nil and row.archivedAt ~= json.null) then
    facts.archived = true
  elseif row.archivedAt == json.null or row.location == "active" then
    facts.archived = false
  end
  local tasks = row.pendingBackgroundTasks
  if json.is_array(tasks) then
    facts.pending_background_tasks, facts.completion_held = #tasks, false
    local agents = 0
    for _, task in ipairs(tasks) do
      if type(task) == "table" and task.kind == "subagent" then agents = agents + 1 end
      local hold = holds(task, row.latestRunBackgroundWake)
      if hold == true then facts.completion_held = true
      elseif hold == nil and not facts.completion_held then facts.completion_held = nil end
    end
    facts.running_subagent_count = agents
  end
  local running = row.runningSubagentCount
  if type(running) == "number" and running >= 0 and running % 1 == 0 then
    facts.running_subagent_count = running
  end
  return facts
end

return Thread
