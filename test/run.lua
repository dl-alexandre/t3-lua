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
    connect = HTTP.Connect, peer_link = HTTP.PeerLink, webhooks = HTTP.Webhooks,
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

print(passed .. " tests passed")
