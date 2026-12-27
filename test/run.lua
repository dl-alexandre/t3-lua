-- Run from the repository root with Lua 5.1 or LuaJIT.
local t3 = require("t3")
local HTTP, json = t3.HTTP, t3.json
local passed = 0

local function test(name, fn)
  local ok, reason = pcall(fn)
  if not ok then error(name .. ": " .. tostring(reason), 0) end
  passed = passed + 1
end

local function failed(kind, value, err)
  assert(value == nil and err.kind == kind and type(err.message) == "string", "expected " .. kind)
  return err
end

local origin = "http://127.0.0.1:3773"
local request, raw
local function record(req)
  request = req
  return raw or { status = 204 }
end

local client = assert(HTTP.new { base_url = origin .. "/", token = "private", transport = record })

test("round trips JSON nulls, arrays, objects and Unicode", function()
  local obj = assert(json.decode([[{"x":[null,false,{},[],"\ud83c\udf0d\u0000",1.2e-2]}]]))
  assert(obj.x[1] == json.null and obj.x[2] == false and obj.x[5] == "🌍\0" and obj.x[6] == 0.012)
  assert(json.encode(obj.x[3]) == "{}" and json.encode(obj.x[4]) == "[]")
  assert(json.encode({ x = json.array(), y = json.null }) == '{"x":[],"y":null}')
  assert(json.decode(json.encode(obj)).x[5] == obj.x[5])
  assert(json.decode('false') == false)
end)

test("rejects malformed or ambiguous JSON", function()
  for _, s in ipairs({ "", '"\255"', '"\237\160\128"', "[1,]", "[1 2]", '"a\nb"', "null false", "+3", "01", "3.", "2e",
      "1e9999", '"\\q"', '"\\ud800"', '"\\udc00"', '{"a":1,}', string.rep("[", 200) }) do
    local value, err = json.decode(s)
    assert(value == nil and err, s)
  end
  local cyclic = {}
  cyclic.self = cyclic
  for _, x in ipairs({ cyclic, "\192\128", math.huge, { [2] = 1 }, { 1, a = 1 }, function() end }) do
    local value, err = json.encode(x)
    assert(value == nil and err)
  end
end)

test("all named procedures match generic dispatch and encode positional segments", function()
  local groups = {
    metadata = HTTP.Metadata, auth = HTTP.Auth, oauth = HTTP.OAuth, projects = HTTP.Projects,
    orchestration = HTTP.Orchestration, pull_requests = HTTP.PullRequests, voice = HTTP.Voice,
    connect = HTTP.Connect, peer_link = HTTP.PeerLink, webhooks = HTTP.Webhooks, preview = HTTP.Preview,
  }
  local seen = {}
  for _, spec in ipairs(HTTP.endpoints()) do
    local params, args = {}, { client }
    for i, key in ipairs(spec.path_params) do
      params[key] = "param/" .. i
      args[#args + 1] = params[key]
    end
    assert(groups[spec.group][spec.name](unpack(args)))
    local named = request
    assert(not seen[spec.id] and client:call(spec.id, { params = params }))
    seen[spec.id] = true
    assert(named.url == request.url and named.method == request.method and named.body == request.body)
    assert(not named.url:find(":", #origin + 1, true))
    if spec.encoding == "json" then assert(named.body == "{}") end
    if spec.encoding == "form" then assert(named.body == "") end
  end
end)

test("preview and speech endpoints encode payloads and preserve stream bytes", function()
  assert(HTTP.Preview.open(client, { json = { threadId = "a", url = "https://example.test" } }))
  assert(request.url == origin .. "/api/preview/open" and json.decode(request.body).threadId == "a")
  raw = { status = 200, body = "\0audio", headers = { ["Content-Type"] = "audio/mpeg" } }
  local response = assert(HTTP.Voice.start_synthesis(client, "a/b", { json = { text = "hello" } }))
  assert(request.url == origin .. "/api/voice/synthesis/a%2Fb/stream" and response.body == "\0audio")
  assert(HTTP.Voice.open_router_callback(client, { query = { code = "a+b" } }))
  assert(request.url == origin .. "/api/voice/cloud/openrouter/callback?code=a%2Bb")
  assert(HTTP.Voice.unload_model(client))
  assert(request.method == "POST" and not request.body)
  raw = nil
end)

test("escapes path and query and signs only the request to this origin", function()
  local opts = { query = { cursor = "a & b+", limit = 2 }, headers = { ["X-Test"] = "override" } }
  assert(HTTP.Orchestration.thread_history_page(client, "thread /&", opts))
  assert(request.url == origin .. "/api/orchestration/threads/thread%20%2F%26/history?cursor=a+%26+b%2B&limit=2")
  assert(request.headers.authorization == "Bearer private")
  assert(request.headers["x-t3-orchestration-protocol"] == "2" and request.headers["x-test"] == "override")
  assert(opts.params == nil)
  assert(HTTP.Auth.session(client))
  assert(not request.headers["x-t3-orchestration-protocol"] and not request.headers["x-test"])
  assert(HTTP.Webhooks.put(client, "a/b", "a?b", { body = "\0bytes" }))
  assert(request.url == origin .. "/api/hooks/a%2Fb/a%3Fb" and request.method == "PUT" and request.body == "\0bytes")
end)

test("JSON, OAuth form, raw signed URL and DPoP", function()
  local proof = assert(HTTP.new {
    base_url = "https://example.test", token = "t", auth_scheme = "DPoP", transport = record,
  })
  assert(HTTP.Projects.mutate(proof, { json = { _tag = "create" }, headers = { DPoP = "proof" } }))
  assert(request.headers.authorization == "DPoP t" and request.headers.dpop == "proof")
  assert(request.headers["content-type"] == "application/json" and request.body == '{"_tag":"create"}')
  assert(HTTP.OAuth.token(client, { form = { code = "a+b & c" } }))
  assert(request.url == origin .. "/oauth/mcp/token" and request.body == "code=a%2Bb+%26+c")
  assert(request.headers["content-type"] == "application/x-www-form-urlencoded")
  assert(client:request("post", "/upload?cap=a%2Bb", { query = { done = true }, body = "x" }))
  assert(request.url == origin .. "/upload?cap=a%2Bb&done=true" and request.body == "x")
end)

test("rejects unsafe routing, headers and malformed calls before transport", function()
  request = nil
  for _, url in ipairs({ "http://remote", "http://localhost:80@remote", "https://x/mcp",
      "https://x?token", "https://x#fragment", "https://x:99999", "https://x\\evil" }) do
    failed("configuration", HTTP.new { base_url = url, transport = record })
  end
  failed("configuration", HTTP.new { base_url = origin, transport = record, token = "hi\r\nHost: x" })
  for _, path in ipairs({ "https://remote", "//remote", "/\\remote", "/path#frag", "/bad\n" }) do
    failed("configuration", client:request("GET", path))
  end
  for _, h in ipairs({ "Host", "Authorization", "Content-Length", "Transfer-Encoding", "bad:" }) do
    failed("configuration", HTTP.Auth.session(client, { headers = { [h] = "value" } }))
  end
  failed("configuration", client:request("PUT", "/", { body = "x", json = {} }))
  failed("configuration", HTTP.Projects.mutate(client, { form = {} }))
  failed("configuration", HTTP.Auth.token(client, { json = {} }))
  failed("configuration", HTTP.Orchestration.thread_transcript(client, ".."))
  failed("configuration", HTTP.Orchestration.thread_snapshot(client, 42))
  failed("configuration", client:call("orchestration_thread_snapshot"))
  failed("configuration", client:call("unknown"))
  assert(request == nil)
end)

test("preserves HTTP error details and validates environment IDs", function()
  local public = assert(HTTP.new { base_url = "http://[::1]:3773", transport = record })
  raw = { status = 401, headers = { ["Content-Type"] = "application/problem+json" }, body = '{"error":"denied"}' }
  local err = failed("http", HTTP.Metadata.environment_id(public))
  assert(not request.headers.authorization and err.code == 401 and err.message == "T3 HTTP 401")
  assert(err.details.status == 401 and err.details.body.error == "denied")
  raw.status = 200
  failed("protocol", HTTP.Metadata.environment_id(public))
  raw.body = '{"environmentId":" invalid"}'
  failed("protocol", HTTP.Metadata.environment_id(public))
  raw.body = '{"environmentId":"env-1"}'
  assert(HTTP.Metadata.environment_id(public) == "env-1")
  raw = nil
end)

test("authorization failures survive bad JSON and early size cutoffs", function()
  local req = assert(client:prepare("projects_snapshot", { max_body_bytes = 2 }))
  for _, status in ipairs({401, 403}) do
    for _, body in ipairs({"[", "large"}) do
      local err = failed("http", HTTP.finish(req, {
        status = status, body = body, headers = { ["content-type"] = "application/json" },
      }))
      assert(err.code == status and err.details.status == status and not err.details.body)
    end
    rex = { exec = function()
      return { code = 63, ok = false, stdout = "\n" .. status .. "\n{}" }
    end }
    local denied = failed("http", HTTP.finish(req, require("t3.rex").transport(req)))
    assert(denied.code == status)
    rex = nil
  end
end)

test("honors decode mode, empty bodies, deadlines and byte limits", function()
  raw = { status = 200, body = "false" }
  assert(HTTP.Auth.session(client, { decode = "json", timeout = 45 }).body == false)
  assert(request.timeout == 45)
  failed("protocol", HTTP.Auth.session(client, { max_body_bytes = 4 }))
  raw = { status = 200, headers = { ["content-type"] = "application/json" }, body = "{" }
  failed("protocol", HTTP.Auth.session(client))
  assert(HTTP.Auth.session(client, { decode = "binary" }).body == "{")
  raw = { status = 204, body = "" }
  assert(HTTP.Auth.session(client).body == nil)
  raw = { status = "bad" }
  failed("protocol", HTTP.Auth.session(client))
  raw = nil
end)

test("normalizes transport failures returned or raised", function()
  for _, send in ipairs({ function() return nil, "offline" end, function() error("offline", 0) end }) do
    local http = assert(HTTP.new { base_url = origin, transport = send })
    local err = failed("transport", HTTP.Projects.snapshot(http))
    assert(err.details == "offline" and err.message == "T3 HTTP request failed")
  end
end)

test("Rex palette and key invoke read-only actions, errors omit details", function()
  local actions = {}
  rex = {
    action = function(spec) actions[spec.name] = spec.run end,
    ui = { pick = function(opts) return opts.items[1].id end },
  }
  require("t3.rex").setup { transport = record }
  raw = { status = 200, headers = { ["content-type"] = "application/json" },
          body = '{"projects":[{"id":"p","title":"demo","other":"secret"}]}' }
  assert(actions.t3_projects({ origin = "palette" }) == "p")
  assert(actions.t3_projects({ origin = "key" }) == "p")
  assert(actions.t3_projects({ origin = "cli" }).projects[1].other == nil)
  raw.status = 403
  local ok, msg = pcall(actions.t3_projects, { origin = "cli" })
  assert(not ok and msg == "http: T3 HTTP 403")
  raw, rex = nil, nil
end)

test("event reads return immediately, coalesce and keep secrets off argv", function()
  local handler, timer, started, completed = nil, nil, 0, 0
  rex = {
    on = function(_, fn) handler = fn end,
    after = function(_, fn) timer = fn end,
    exec = { start = function(argv, opts)
      started = started + 1
      assert(not table.concat(argv, " "):find("private") and opts.stdin:find("Bearer private"))
      assert(opts.detach and opts.timeout > 0)
      local running = true
      return {
        running = function()
          local prev = running
          running = false
          return prev
        end,
        wait = function()
          assert(not running)
          return { ok = true, stdout = '{}\n200\n{"content-type":["application/json"]}' }
        end,
      }
    end },
  }
  local adapter = require("t3.rex")
  local http = assert(adapter.new { token = "private" })
  adapter.on("terminal.pwd_changed", http, "projects_snapshot", {}, function(result, err, ctx)
    assert(not err and result.status == 200 and ctx.block_id == "test")
    completed = completed + 1
  end)
  handler({ block_id = "test" }, {})
  handler({}, {})
  timer()
  assert(started == 1 and completed == 0)
  timer()
  assert(completed == 1)
  handler({ block_id = "test" }, {})
  assert(started == 2)
  -- A custom synchronous transport must never silently fall back to curl.
  assert(not pcall(adapter.on, "terminal.pwd_changed", client, "projects_snapshot", {}, function() end))
  rex = nil
end)

test("a yielding transport resumes and still normalizes errors", function()
  local http = assert(HTTP.new {
    base_url = origin, transport_yields = true, transport = function(req) return coroutine.yield(req) end,
  })
  local thread = coroutine.create(function() return HTTP.Orchestration.shell_snapshot(http) end)
  local started, req = coroutine.resume(thread)
  assert(started and req.headers["x-t3-orchestration-protocol"] == "2")
  local finished, result, err = coroutine.resume(thread, nil, "timeout")
  assert(finished and not result and err.kind == "transport" and err.details == "timeout")
end)

local Board = require("t3.board")
local function respond(body)
  raw = { status = 200, headers = { ["content-type"] = "application/json" }, body = body }
end

test("board filters by project, request and literal search and preserves selection by id", function()
  respond([=[{
    "projects":[{"id":"a","title":"Tools"},{"id":"b","title":"App"}],
    "threads":[
      {"id":"1","projectId":"a","title":"Test [a]","status":"running","updatedAt":"2026-12-20T18:00:00Z"},
      {"id":"2","projectId":"b","title":"Archived","archivedAt":"2026-12-01"},
      {"id":"3","projectId":"a","title":"Deleted","deletedAt":"2026-12-20"},
      {"id":"4","projectId":"a","title":"New","pendingRuntimeRequest":{"blocking":false},
       "updatedAt":"2026-12-21T20:00:00Z","archivedAt":null,"latestVisibleMessage":{"text":"a\nb"}},
      {"id":"5","projectId":"b","title":"Note","status":"completed","pendingRuntimeRequest":null}
    ]}]=])
  local snapshot = assert(Board.snapshot(client))
  local rows, position = Board.filter(snapshot, nil, "", false, "1")
  assert(#rows == 3 and rows[1].id == "4" and position == 2)
  assert(rows[1].preview == "a b" and rows[1].pending and not rows[3].pending)
  assert(#Board.filter(snapshot, "b", "", true) == 0)
  assert(Board.filter(snapshot, nil, "[A]", false)[1].id == "1")
  assert(#Board.filter(snapshot, "a", "tools", false) == 2)
  raw = nil
end)

test("conversation reads only visible roles, removes terminal escapes and verifies thread identity", function()
  respond([=[{"projection":{"thread":{"id":"a/b"},"messages":[
    {"role":"assistant","text":"\u001b]52;c;secret\u0007large\ntext"},
    {"role":"system","text":"internal"},
    {"role":"user","text":"hidden","workflowScript":true},
    {"role":"user","text":"","attachments":[{}]}
  ]},"hasMoreHistory":true}]=])
  local detail = assert(Board.conversation(client, "a/b"))
  assert(request.url == origin .. "/api/orchestration/threads/a%2Fb/bounded")
  assert(detail.has_older and #detail.messages == 2 and detail.messages[2].text == "[attachment]")
  assert(not detail.messages[1].text:find("\27") and detail.messages[1].text:find("large\ntext"))
  failed("protocol", Board.conversation(client, "other"))
  respond('{"projection":{"thread":{"id":"a"},"messages":[{"threadId":"b","text":"other"}]}}')
  failed("protocol", Board.conversation(client, "a"))
  respond('{"projects":[],"threads":null}')
  failed("protocol", Board.snapshot(client))
  raw = nil
end)

test("1.0 palette opens recent messages only for the chosen thread", function()
  local actions, picks = {}, 0
  rex = {
    action = function(spec) actions[spec.name] = spec.run end,
    ui = { pick = function(opts)
      picks = picks + 1
      if picks == 1 then return opts.items[2].id end
      assert(opts.items[1].title == "Selected reply")
    end },
  }
  local function transport(req)
    if req.url == origin .. "/api/orchestration/shell" then
      respond('{"projects":[],"threads":[{"id":"a","title":"A"},{"id":"b","title":"B"}]}')
    elseif req.url == origin .. "/api/orchestration/threads/b/bounded" then
      respond('{"projection":{"thread":{"id":"b"},"messages":[{"role":"assistant","text":"Selected reply"}]}}')
    else
      error("unexpected request")
    end
    return raw
  end
  require("t3.rex").setup { board = true, transport = transport }
  actions.t3_board({ origin = "palette" })
  assert(picks == 2)
  raw, rex = nil, nil
end)

require("test.dashboard")(test)
require("test.writes")(test)
print(passed .. " tests passed")
