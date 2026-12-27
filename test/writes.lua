local t3 = require("t3")
local json, RPC = t3.json, t3.RPC
local Board = require("t3.board")
local Write = require("t3.rex.write")

local function success(req, value)
  return { _tag = "Exit", requestId = req.id, exit = { _tag = "Success", value = value or { sequence = 42 } } }
end

local function dispatch(rpc, mode, target)
  return RPC.Thread.dispatch(rpc, "thread-1", "hello 🌍", {
    command_id = "cmd", message_id = "msg", mode = mode, target_run_id = target,
    created_by = "user", creation_source = "server",
  })
end

local function fixture()
  local row = {
    id = "t", projectId = "p", title = "Demo", activeRunId = "run", status = "waiting",
    pendingRuntimeRequest = { id = "ask", kind = "command", blocking = true },
  }
  local card = { type = "approval_request", requestId = "ask", requestKind = "command",
    prompt = "Read a file?", reason = "Inspect the build", options = {
      { decision = "accept", label = "Allow once", warning = "Read access" },
      { decision = "acceptForSession", label = "Always" },
      { decision = "decline", label = "Deny" },
    } }
  local runtime = { id = "ask", status = "pending", kind = "command", responseCapability = { type = "live" } }
  local env = { name = "Local", writes = true, tickets = 0 }
  function env.transport(req)
    local body
    if req.url:match("/shell$") then
      body = { projects = json.array(), threads = {row} }
    elseif req.url:match("/t/bounded$") then
      body = { projection = { thread = { id = "t" }, messages = json.array(),
        runtimeRequests = {runtime}, turnItems = {card} } }
    elseif req.url:match("/websocket%-ticket/rpc$") and req.method == "POST" then
      env.tickets = env.tickets + 1
      body = { ticket = "fake+ticket/=" }
    else
      error("wrong route")
    end
    return { status = 200, headers = { ["content-type"] = "application/json" }, body = assert(json.encode(body)) }
  end
  env.client = assert(t3.HTTP.new { base_url = "https://example.test", transport = env.transport })
  return env, row, runtime, card
end

local function selected(env)
  return assert(Board.snapshot(env.client)).rows[1]
end

return function(test)
  test("RPC wraps typed commands with stable caller IDs and correlates receipts", function()
    local request
    local rpc = assert(RPC.new { transport = function(req)
      request = req
      return success(req)
    end })
    assert(dispatch(rpc, "steer_active", "run").sequence == 42)
    assert(request.tag == "orchestration.dispatchCommand" and request._tag == "Request")
    local payload, id = request.payload, request.id
    assert(payload.type == "message.dispatch" and payload.text == "hello 🌍" and payload.messageId == "msg")
    assert(json.is_array(payload.attachments) and payload.dispatchMode.targetRunId == "run")
    assert(RPC.Thread.interrupt(rpc, "t", "old", {command_id = "stop"}))
    assert(request.id ~= id and request.payload.runId == "old" and request.payload.type == "run.interrupt")
    assert(RPC.Thread.respond(rpc, "t", "ask", "decline", {command_id = "deny"}))
    assert(request.payload.requestId == "ask" and request.payload.decision == "decline")
  end)

  test("invalid writes and persistent grants never reach the transport", function()
    local called = false
    local rpc = assert(RPC.new {transport = function() called = true end})
    assert(not RPC.Thread.interrupt(rpc, "\194\160t", "run", { command_id = "cmd" }))
    assert(not RPC.Thread.respond(rpc, "t", "req\227\128\128", "accept", { command_id = "cmd" }))
    assert(not dispatch(rpc, "steer_active", "\239\187\191"))
    assert(not dispatch(rpc, "steer_active"))
    assert(not dispatch(rpc, "start_immediately", "other"))
    assert(not RPC.Thread.dispatch(rpc, "t", " ", {}))
    assert(not RPC.Thread.interrupt(rpc, "t", nil, { command_id = "cmd" }))
    assert(not RPC.Thread.respond(rpc, "t", "req", "acceptAlways", { command_id = "cmd" }))
    assert(not RPC.Thread.respond(rpc, "t", "req", "accept", {}))
    assert(not called)
  end)

  test("lost, malformed and mismatched replies are ambiguous and never retried", function()
    for _, transport in ipairs({
      function() error("internal failure") end,
      function() return nil, "closed" end,
      function(req) return success(req, {sequence = -1}) end,
      function(req) return success(req, {sequence = 9, threadId = "other"}) end,
      function() return success({id = "other"}) end,
      function(req) return { _tag = "Exit", requestId = req.id, exit = { _tag = "Failure", cause = {} } } end,
    }) do
      local attempts = 0
      local rpc = assert(RPC.new {transport = function(req) attempts = attempts + 1 return transport(req) end})
      local res, err = dispatch(rpc, "start_immediately")
      assert(not res and err.code == "outcome_unknown" and err.command_id == "cmd" and attempts == 1)
    end
  end)

  test("yielding RPC transport preserves typed failures and masks sensitive details", function()
    local rpc = assert(RPC.new {transport_yields = true, transport = function(req) return coroutine.yield(req) end})
    local co = coroutine.create(function() return dispatch(rpc, "queue_after_active") end)
    local ok, req = coroutine.resume(co)
    assert(ok and req.payload.dispatchMode.type == "queue_after_active")
    local cause = { { _tag = "Fail", error = { _tag = "EnvironmentAuthorizationError", message = "private" } } }
    local done, result, err = coroutine.resume(co,
      { _tag = "Exit", requestId = req.id, exit = { _tag = "Failure", cause = cause } })
    assert(done and not result and err.kind == "rpc" and err.code == 403 and err.details == cause)
    assert(not Board.error_message(err):find("private"))
  end)

  test("only live matching approvals show scoped decisions and warnings", function()
    local env, row, runtime, card = fixture()
    local current = selected(env)
    local op = assert(Write.prepare(env, current, "approval"))
    assert(op.details:find("Read access") and not op.details:find("Always"))
    assert(not Write.confirmed(op, "acceptForSession") and Write.confirmed(op, "decline"))
    card.options[1].scope = "project"
    assert(not Write.confirmed(assert(Write.prepare(env, current, "approval")), "accept"))
    runtime.status = "resolved"
    assert(not Write.prepare(env, current, "approval"))
    runtime.status, runtime.responseCapability.type = "pending", "not_resumable"
    assert(not Write.prepare(env, current, "approval"))
    runtime.responseCapability.type, card.prompt = "live", "line\27[2J"
    assert(not Write.prepare(env, current, "approval"))
    row.pendingRuntimeRequest.kind = "user_input"
    assert(not Write.available(selected(env), "approval"))
    row.pendingRuntimeRequest.kind, row.pendingRuntimeRequest.userOnly = "permission", true
    assert(not Write.available(selected(env), "approval"))
  end)

  test("stale runs, changed prompts and disabled environments cannot submit", function()
    local env, row, _, card = fixture()
    local current = selected(env)
    local stop = assert(Write.prepare(env, current, "interrupt"))
    row.activeRunId = "replacement"
    assert(not Write.submit(stop, "interrupt"))
    row.activeRunId = "run"
    assert(not Write.submit(stop, "interrupt"))
    local approval = assert(Write.prepare(env, current, "approval"))
    card.prompt = "Changed"
    assert(not Write.submit(approval, "accept"))
    local batch = assert(Write.prepare(env, current, "send", "follow up"))
    assert(batch.word == "queue" and not Write.submit(batch, "send"))
    env.writes = false
    assert(not Write.submit(batch, "queue") and not Write.prepare(env, current, "interrupt"))
    assert(env.tickets == 0)
  end)

  test("open conversation reviews current run, cancels without writing and clears on denial", function()
    local Controller = require("t3.rex.controller")
    local env, row = fixture()
    local b = { cache = {}, state = {} }
    function b:redraw() end
    function b:set_title() end
    function b:every() end
    function b:after(_, callback) callback(self) end
    function b:input() return "interrupt" end
    local function press(k) Controller.key(b, {key = k}) end
    Controller.create(b, {env})
    press("enter")
    assert(b.cache.detail and b.cache.thread.run_id == "run")
    row.activeRunId = "new-run"
    press("x")
    assert(b.cache.review.op.row.run_id == "new-run" and not json.encode(b.state):find("new%-run"))
    press("esc")
    assert(not b.cache.review and env.tickets == 0)
    press("x")
    b.cache.review.last = 1
    env.client.transport = function() return { status = 401 } end
    press("enter")
    assert(b.cache.denied and not b.cache.snapshot and not b.cache.detail and not b.state.selected)
    assert(not b.cache.review and not b.cache.busy and env.tickets == 0)
  end)

  test("Rex palette gates writes and keeps ticket and text out of command arguments", function()
    local env = fixture()
    local actions, choice, writes = {}, "cancel", 0
    rex = {
      action = function(spec) actions[spec.name] = spec.run end,
      ui = {
        pick = function(opts)
          if opts.title == "Queue message" then return choice end
          return opts.items[1].id
        end,
        input = function(opts)
          if opts.title:find("Message") then return "personal text" end
          return "queue"
        end,
      },
      exec = function(argv, opts)
        assert(opts.env.T3_BOARD_CONFIG == false and opts.env.T3_ENVIRONMENT_TOKEN == false)
        if opts.stdin == "" then return {ok = true, stdout = '["cmd","msg"]'} end
        local args = table.concat(argv, " ")
        assert(not args:find("personal text") and not args:find("fake") and not args:find("example.test"))
        local data = assert(json.decode(opts.stdin))
        assert(data.url == "wss://example.test/ws?orchestrationProtocol=2&wsTicket=fake%2Bticket%2F%3D")
        assert(data.request.payload.text == "personal text" and data.request.payload.dispatchMode.type == "queue_after_active")
        writes = writes + 1
        return {ok = true, stdout = json.encode({attempted = true, reply = success(data.request)})}
      end,
    }
    local adapter = require("t3.rex")
    local opts = {board = true, base_url = env.client.base_url, transport = env.transport}
    adapter.setup(opts)
    assert(not actions.t3_send)
    opts.writes = true
    adapter.setup(opts)
    assert(not pcall(actions.t3_interrupt, { origin = "cli" }))
    actions.t3_send({ origin = "key" })
    assert(writes == 0 and env.tickets == 0)
    choice = "continue"
    assert(actions.t3_send({ origin = "palette" }).sequence == 42 and writes == 1 and env.tickets == 1)
    rex = nil
  end)
end
