-- Read-only projections for the Rex block and the Command Palette.
local HTTP = require("t3.http")
local json = require("t3.json")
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

local statuses = {
  preparing = "Starting", queued = "Queued", starting = "Starting", running = "Running",
  waiting = "Waiting", completed = "Done", interrupted = "Stopped", failed = "Failed",
  cancelled = "Cancelled", rolled_back = "Reverted", idle = "Idle",
}

local function summarize(thread, project)
  local request = thread.pendingRuntimeRequest
  local pending = object(request) or (type(thread.pendingRequestCount) == "number"
    and thread.pendingRequestCount > 0)
  local active = thread.activityRunStatus
  local status = statuses[active] or statuses[thread.status] or "Unknown"
  local latest = thread.latestVisibleMessage
  local title = label(thread.title)
  return {
    id = thread.id, project_id = thread.projectId, project = project or "Other",
    title = title ~= "" and title or "Untitled thread",
    status = pending and "Request" or status, pending = pending,
    preview = object(latest) and label(latest.text) or "",
    updated = timestamp(thread.updatedAt),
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
    if not present(t.archivedAt) and not present(t.deletedAt) then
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
  return { projects = projects, rows = rows }
end

function Board.filter(snapshot, project, search, pending, selected)
  local matches, index = {}, 1
  local needle = search:lower()
  for _, row in ipairs(snapshot.rows) do
    if (not project or row.project_id == project) and (not pending or row.pending)
        and (needle == "" or row.title:lower():find(needle, 1, true)
          or row.project:lower():find(needle, 1, true)) then
      matches[#matches + 1] = row
      if row.id == selected then index = #matches end
    end
  end
  return matches, index
end

function Board.conversation(client, id)
  local response, err = HTTP.Orchestration.thread_bounded_snapshot(client, id)
  if not response then return nil, err end
  local body = response.body
  local p = object(body) and body.projection
  if not object(p) or not object(p.thread) or p.thread.id ~= id or not json.is_array(p.messages) then
    return invalid("thread snapshot")
  end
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
  return { messages = messages, has_older = body.hasMoreHistory == true }
end

function Board.error_message(err)
  if err.code == 401 then return "401  Check T3_ENVIRONMENT_TOKEN and reload Rex" end
  if err.code == 403 then return "403  Token needs orchestration:read" end
  if err.code == 404 then return "404  T3 resource unavailable" end
  if err.kind == "transport" then return "Can't reach T3. Check T3_HTTP_URL and curl" end
  return err.message
end

return Board
