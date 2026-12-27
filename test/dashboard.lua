local t3 = require("t3")
local Board = require("t3.board")
local Controller = require("t3.rex.controller")
local json = t3.json

local function response(body)
  return { status = 200, body = assert(json.encode(body)), headers = { ["content-type"] = "application/json" } }
end

local function client(transport)
  return assert(t3.HTTP.new { base_url = "https://example.test", transport = transport, transport_yields = true })
end

local function shell(threads)
  return response({ projects = json.array({ { id = "p", title = "App" } }), threads = json.array(threads) })
end

local function block(environments, state)
  local b = { state = state or {}, cache = {}, timers = {}, queue = {} }
  function b:after(_, f) self.queue[#self.queue + 1] = f end
  function b:every(n, f) self.timers[n] = f end
  function b:set_title(title) self.title = title end
  function b:redraw() end
  function b:fetch() table.remove(self.queue, 1)(self) end
  function b:press(k) Controller.key(self, { key = k, text = #k == 1 and k or nil }) end
  Controller.create(b, environments)
  return b
end

return function(test)
test("settlement, completion holds and progress wakes are independent", function()
  local row = { status = "completed", settledAt = "2026-12-20T12:01:00.9Z",
    unsettledAt = "2026-12-20T12:01:00.98Z" }
  local facts = t3.Thread.status(row)
  assert(facts.settled == false and facts.completion_held == nil)
  row.settledOverride = "settled"
  row.pendingBackgroundTasks = json.array({ { kind = "command" }, { kind = "monitor", taskId = "watch" } })
  assert(t3.Thread.status(row).settled and t3.Thread.status(row).completion_held == nil)
  row.latestRunBackgroundWake = true
  assert(t3.Thread.status(row).completion_held)
  row.pendingBackgroundTasks[2].taskId = "pull-request-watch:42"
  assert(t3.Thread.status(row).completion_held == false)
  row.pendingBackgroundTasks[2].awaited = true
  assert(t3.Thread.status(row).completion_held)
  row.pendingBackgroundTasks[2] = { kind = "background_task" }
  row.settledOverride = "active"
  assert(t3.Thread.status(row).completion_held and not t3.Thread.status(row).settled)
end)

test("attention ignores async, cleared, stale and superseded requests", function()
  local req = { runId = "old", blocking = true, kind = "permission" }
  local row = { status = "running", pendingRuntimeRequest = req, latestRunId = "new" }
  assert(not t3.Thread.status(row).request.pending)
  row.activeRunId = "old"
  assert(t3.Thread.status(row).waiting_for_user)
  row.pendingRequestCount = 0
  assert(not t3.Thread.status(row).waiting_for_user)
  row.pendingRequestCount, req.blocking = 1, false
  assert(t3.Thread.status(row).request.pending and t3.Thread.status(row).waiting_for_user == false)
  req.blocking, req.kind = true, "auth_refresh"
  assert(t3.Thread.status(row).waiting_for_user == false)
  row.status, row.activeRunId, req.kind = "completed", nil, "user_input"
  assert(not t3.Thread.status(row).request.pending)
  req.userOnly, req.createdAt = true, "2026-12-20T12:00:00Z"
  assert(t3.Thread.status(row).waiting_for_user)
  row.latestUserAuthoredMessageAt = "2026-12-20T12:00:01Z"
  assert(not t3.Thread.status(row).request.pending)
  row.pendingRuntimeRequest = json.null
  assert(not t3.Thread.status(row).request.pending)
  row.pendingRuntimeRequest = nil
  assert(t3.Thread.status(row).request.pending and t3.Thread.status(row).waiting_for_user == nil)
end)

test("filters use active work and distinguish pending from attention", function()
  local http = client(function() return shell({
    { id = "a", status = "completed", pendingBackgroundTasks = json.array({{kind = "subagent"}}) },
    { id = "b", status = "completed", pendingBackgroundTasks = json.array(), settledOverride = "settled" },
    { id = "c", status = "running", pendingRuntimeRequest = { blocking = false } },
    { id = "d", status = "running", pendingRuntimeRequest = { kind = "user_input", blocking = true } },
    { id = "e", status = "failed" },
    { id = "f", status = "completed", activityRunStatus = "running", runningSubagentCount = 3 },
  }) end)
  local s = assert(Board.snapshot(http))
  assert(s.rows[1].status == "Background" and Board.indicators(s.rows[1]) == "1 agent · 1 task")
  assert(s.rows[6].agents == 3 and #Board.filter(s, nil, "", true) == 2)
  assert(#Board.filter(s, nil, "", false, nil, "Running") == 3)
  assert(Board.filter(s, nil, "", false, nil, "Completed")[1].status == "Done")
  assert(Board.filter(s, nil, "", false, nil, "Failed")[1].id == "e")
  local waiting = Board.filter(s, nil, "", false, nil, "Waiting", true)
  assert(#waiting == 1 and waiting[1].id == "d")
end)

test("live tail pauses, persists selection and clears both views on malformed denial", function()
  local calls, denied = 0, false
  local http = client(function(req)
    assert(req.method == "GET")
    if denied then return { status = 403, body = "{", headers = { ["content-type"] = "application/json" } } end
    if req.url:match("/shell$") then return shell({
      { id = "1", projectId = "p", status = "failed" },
      { id = "2", projectId = "p", title = "Index", status = "running" },
    }) end
    assert(req.url:match("/2/bounded$"))
    calls = calls + 1
    return response({ projection = { thread = { id = "2" },
      messages = json.array({ { role = "assistant", text = "Update " .. calls } }) } })
  end)
  local env = { { name = "Local", client = http } }
  local b = block(env)
  b:fetch()
  b:press("tab")
  b:press("s")
  b:press("/")
  b:press("i")
  b:press("enter")
  b:press("enter")
  b:fetch()
  assert(b.state.selected == "2" and b.state.open and b.state.project == "p")
  assert(not json.encode(b.state):find("Update"))
  b = block(env, b.state)
  b:fetch()
  b:fetch()
  assert(b.cache.query == "i" and b.cache.category == "Running" and b.cache.thread.id == "2")
  b:press("home")
  b.timers[5](b)
  assert(#b.queue == 0)
  b:press("end")
  b.timers[5](b)
  b.timers[5](b)
  assert(#b.queue == 1)
  b:fetch()
  assert(b.cache.detail.messages[1].text == "Update 3")
  denied = true
  b.timers[5](b)
  b:fetch()
  b.timers[15](b)
  assert(not b.cache.detail and not b.cache.snapshot and #b.queue == 0 and b.cache.denied)
  assert(not b.state.selected and not b.state.open and b.state.query == "")
  denied = false
  b:press("r")
  b:fetch()
  assert(#b.cache.rows == 2 and not b.cache.denied)
end)

test("switching environment drops a yielded response and cannot reopen a different row", function()
  local b = block({
    { name = "First", client = client(function() return coroutine.yield() end) },
    { name = "Second", client = client(function() return shell({ { id = "b" } }) end) },
  })
  local old = coroutine.create(function() b:fetch() end)
  assert(coroutine.resume(old))
  b:press("e")
  b:fetch()
  assert(coroutine.resume(old, shell({ { id = "a" } })))
  assert(b.cache.rows[1].id == "b" and not b.cache.denied)
  b.state.open, b.state.selected = true, "missing"
  local restored = block(b.cache.environments, b.state)
  restored:fetch()
  assert(restored.cache.name == "Second" and not restored.cache.thread)
end)

test("palette environment selection never forwards the default bearer", function()
  local actions, picks = {}, 0
  rex = { action = function(spec) actions[spec.name] = spec.run end, ui = {
    pick = function(spec)
      picks = picks + 1
      if picks == 1 then return spec.items[2].id end
      assert(#spec.items == 1 and spec.items[1].id == "a")
    end,
  } }
  local seen
  require("t3.rex").setup {
    board = true, token = "fixture", transport = function() error("wrong host") end,
    environments = { { name = "Remote", base_url = "https://example.test", transport = function(req)
      seen = req
      return shell({
        { id = "a", status = "waiting", pendingRuntimeRequest = { kind = "permission", blocking = true } },
        { id = "b", status = "running", pendingRuntimeRequest = { blocking = false } },
      })
    end } },
  }
  actions.t3_attention({ origin = "key" })
  assert(picks == 2 and not seen.headers.authorization and seen.url == "https://example.test/api/orchestration/shell")
  rex = nil
end)

test("status palette filters the snapshot and CLI totals use the same lifecycle", function()
  local actions, picks = {}, 0
  rex = { action = function(spec) actions[spec.name] = spec.run end, ui = {
    pick = function(spec)
      picks = picks + 1
      if picks == 1 then return "Running" end
      assert(#spec.items == 1 and spec.items[1].id == "work")
    end,
  } }
  require("t3.rex").setup { board = true, transport = function()
    return shell({ { id = "work", status = "completed", runningSubagentCount = 2 },
      { id = "done", status = "completed" }, { id = "fail", status = "failed" } })
  end }
  local totals = actions.t3_status({ origin = "cli" })
  assert(totals.Running == 1 and totals.Completed == 1 and totals.Failed == 1)
  actions.t3_status({ origin = "palette" })
  assert(picks == 2)
  rex = nil
end)
end
