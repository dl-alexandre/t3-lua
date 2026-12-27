-- Read-only projections for the Rex block and the Command Palette.
local HTTP = require("t3.http")
local json = require("t3.json")
local Thread = require("t3.thread")
local Board = {}

local function invalid(what)
  return nil, { kind = "protocol", message = "Invalid T3 " .. what }
end

local function object(v)
  return type(v) == "table" and v ~= json.null and not json.is_array(v)
end

local function identifier(v)
  return type(v) == "string" and v ~= "" and not v:find("%c")
end

-- Treat all server-supplied text as data, including ANSI/OSC and bidi controls.
local function clean(value)
  if type(value) ~= "string" then return "" end
  return (value:gsub("\r\n", "\n"):gsub("\t", "  "):gsub("[%z\1-\9\11-\31\127]", "")
    :gsub("\194[\128-\159]", ""):gsub("\226\128[\170-\174]", ""):gsub("\226\129[\166-\169]", ""))
end

local function label(value)
  return (clean(value):gsub("%s+", " "):match("^%s*(.-)%s*$"))
end

local function timestamp(value)
  return type(value) == "string" and value:match("^%d%d%d%d%-%d%d%-%d%dT%d%d:%d%d:%d%d") or ""
end

local function present(value)
  return value ~= nil and value ~= json.null
end

Board.filters = { "All", "Running", "Waiting", "Failed", "Completed" }
local starting = { preparing = "Starting", queued = "Queued", starting = "Starting", running = "Running" }
local other = { interrupted = "Stopped", cancelled = "Cancelled", rolled_back = "Reverted", idle = "Idle" }

local function classify(f)
  local run = f.activity_run_status
  if not starting[run] and run ~= "waiting" then run = f.run_status end
  if f.waiting_for_user then return "Request", "Waiting" end
  if f.blocking_request or run == "waiting" then return "Waiting", "Waiting" end
  if starting[run] then return starting[run], "Running" end
  if run == "failed" then return "Failed", "Failed" end
  if f.completion_held or (f.running_subagent_count or 0) > 0 then return "Background", "Running" end
  if run == "completed" then
    if f.settled and f.completion_held == false then return "Done", "Completed" end
    return "Run ended", "Completed"
  end
  return other[run] or "Unknown"
end

function Board.indicators(row)
  local items = {}
  local agents, tasks = row.agents or 0, row.tasks or 0
  if agents > 0 then items[#items + 1] = agents .. (agents == 1 and " agent" or " agents") end
  if tasks > 0 then items[#items + 1] = tasks .. (tasks == 1 and " task" or " tasks") end
  if row.attention then
    items[#items + 1] = row.request_kind == "user_input" and "Question" or "Input needed"
  elseif row.pending then
    items[#items + 1] = "Request"
  end
  return table.concat(items, " · ")
end

local function summarize(thread, project)
  local facts = Thread.status(thread)
  local status, category = classify(facts)
  local latest = thread.latestVisibleMessage
  local title = label(thread.title)
  return {
    id = thread.id, project_id = thread.projectId, project = project or "Other",
    title = title ~= "" and title or "Untitled thread",
    status = status, category = category, pending = facts.request.pending == true,
    attention = facts.waiting_for_user == true, request_kind = facts.request.kind,
    request_id = identifier(facts.request.id) and facts.request.id or nil,
    user_only = facts.request.user_only,
    run_id = identifier(thread.activeRunId) and thread.activeRunId or nil,
    latest_run_id = identifier(thread.latestRunId) and thread.latestRunId or nil,
    agents = facts.running_subagent_count, tasks = facts.pending_background_tasks,
    settled = facts.settled, completion_held = facts.completion_held,
    preview = object(latest) and label(latest.text) or "",
    updated = facts.updated,
  }
end

function Board.snapshot(client)
  local response, err = HTTP.Orchestration.shell_snapshot(client)
  if not response then return nil, err end
  local body = response.body
  if not object(body) or not json.is_array(body.projects) or not json.is_array(body.threads) then
    return invalid("shell snapshot")
  end
  local names, projects, rows, seen = {}, {}, {}, {}
  for _, p in ipairs(body.projects) do
    if not object(p) or not identifier(p.id) or names[p.id] then return invalid("project") end
    local name = label(p.title)
    names[p.id] = name ~= "" and name or "Untitled project"
    projects[#projects + 1] = { id = p.id, title = names[p.id] }
  end
  for _, t in ipairs(body.threads) do
    if not object(t) or not identifier(t.id) or seen[t.id] then return invalid("thread") end
    seen[t.id] = true
    if t.location ~= "archive" and not present(t.archivedAt) and not present(t.deletedAt) then
      rows[#rows + 1] = summarize(t, names[t.projectId])
    end
  end
  table.sort(projects, function(a, b)
    if a.title == b.title then return a.id < b.id end
    return a.title < b.title
  end)
  table.sort(rows, function(a, b)
    if a.updated == b.updated then return a.id < b.id end
    return a.updated > b.updated
  end)
  local counts = { Running = 0, Waiting = 0, Failed = 0, Completed = 0, attention = 0 }
  for _, row in ipairs(rows) do
    if row.category then counts[row.category] = counts[row.category] + 1 end
    if row.attention then counts.attention = counts.attention + 1 end
  end
  return { projects = projects, rows = rows, counts = counts }
end

function Board.filter(snapshot, project, search, pending, selected, category, attention)
  local matches, index = {}, 1
  local needle = search:lower()
  for _, row in ipairs(snapshot.rows) do
    if (not project or row.project_id == project) and (not pending or row.pending)
        and (not category or category == "All" or row.category == category)
        and (not attention or row.attention)
        and (needle == "" or row.title:lower():find(needle, 1, true)
          or row.project:lower():find(needle, 1, true)) then
      matches[#matches + 1] = row
      if row.id == selected then index = #matches end
    end
  end
  return matches, index
end

local function projection(client, id)
  local response, err = HTTP.Orchestration.thread_bounded_snapshot(client, id)
  if not response then return nil, err end
  local body = response.body
  local p = object(body) and body.projection
  if not object(p) or not object(p.thread) or p.thread.id ~= id or not json.is_array(p.messages) then
    return invalid("thread snapshot")
  end
  return p, nil, body.hasMoreHistory == true
end

function Board.conversation(client, id)
  local p, err, has_older = projection(client, id)
  if not p then return nil, err end
  local messages = {}
  for _, m in ipairs(p.messages) do
    if not object(m) or (present(m.threadId) and m.threadId ~= id) then return invalid("message") end
    if (m.role == "user" or m.role == "assistant") and not m.workflowScript then
      local text = clean(m.text)
      if text == "" and json.is_array(m.attachments) and #m.attachments > 0 then text = "[attachment]" end
      if text ~= "" then
        messages[#messages + 1] = { role = m.role, text = text, at = timestamp(m.createdAt) }
      end
    end
  end
  return { messages = messages, has_older = has_older }
end

-- Shell summaries identify a pending request but don't say what it permits.
-- Require both a live request and its matching, reviewable approval card.
local approvals = { command=true, permission=true, ["file-read"]=true,
  ["file-change"]=true, ["mcp-elicitation"]=true }

function Board.can_review(row)
  return row.attention and not row.user_only and row.request_id ~= nil and approvals[row.request_kind]
end

local function matching(items, key, value, kind)
  if not json.is_array(items) then return end
  local found
  for _, item in ipairs(items) do
    if object(item) and item[key] == value and (not kind or item.type == kind) then
      if found then return end
      found = item
    end
  end
  return found
end

function Board.approval(client, row)
  if not Board.can_review(row) then return invalid("approval target") end
  local p, err = projection(client, row.id)
  if not p then return nil, err end
  local req = matching(p.runtimeRequests, "id", row.request_id)
  local card = matching(p.turnItems, "requestId", row.request_id, "approval_request")
  if not req or req.status ~= "pending" or req.kind ~= row.request_kind
      or not object(req.responseCapability) or req.responseCapability.type ~= "live"
      or not card or card.requestKind ~= req.kind or (present(card.threadId) and card.threadId ~= row.id)
      or (present(card.runId) and card.runId ~= row.run_id)
      or present(card.pushHooks) or present(card.fullAccessOverride) then
    return invalid("approval. Refresh or review in T3")
  end
  local parts = { "Permission: " .. req.kind }
  if not label(card.prompt):find("%S") and not label(card.reason):find("%S") then
    return invalid("approval prompt. Review in T3")
  end
  for _, key in ipairs({ "appName", "prompt", "reason" }) do
    if present(card[key]) then
      if type(card[key]) ~= "string" then return invalid("approval text") end
      parts[#parts + 1] = card[key]
    end
  end
  local choices = {}
  if card.options == nil then
    choices = { accept = true, decline = true }
  elseif json.is_array(card.options) then
    for _, option in ipairs(card.options) do
      if object(option) and (option.decision == "accept" or option.decision == "decline")
          and not present(option.scope) then
        if type(option.label) ~= "string" or (option.warning ~= nil and type(option.warning) ~= "string") then
          return invalid("approval option")
        end
        choices[option.decision] = true
        parts[#parts + 1] = option.decision .. ": " .. option.label
        if option.warning then parts[#parts + 1] = option.warning end
      end
    end
  end
  local text = table.concat(parts, "\n"):gsub("\r\n", "\n"):gsub("\t", "  ")
  if not next(choices) or clean(text) ~= text then return invalid("approval. Review in T3") end
  return { text = text, choices = choices }
end

function Board.error_message(err)
  if err.code == 401 then return "401  Check T3_ENVIRONMENT_TOKEN and reload Rex" end
  if err.code == 403 then return "403  Check T3 token permissions" end
  if err.code == "outcome_unknown" or err.code == "not_sent" then return err.message end
  if err.code == 404 then return "404  T3 resource unavailable" end
  if err.kind == "transport" then return "Can't reach T3. Check T3_HTTP_URL and curl" end
  return err.message
end

return Board
