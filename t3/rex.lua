local HTTP = require("t3.http")
local json = require("t3.json")
local M = {}

-- Keep tokens, signed URLs and payloads off the command line. curl reads
-- quoted options from stdin and never interprets a payload as a filename.
local function quote(s)
  local escaped = s:gsub('[\\"\n\r\t]', {
    ['\\'] = '\\\\', ['"'] = '\\"', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t',
  })
  return '"' .. escaped .. '"'
end

local function command(req)
  if req.body and req.body:find("%z") then return nil, "curl config cannot carry NUL bytes" end
  local config = { "url = " .. quote(req.url) }
  for name, value in pairs(req.headers) do
    config[#config + 1] = "header = " .. quote(name .. ": " .. value)
  end
  if req.body then config[#config + 1] = "data-raw = " .. quote(req.body) end
  local seconds = req.timeout / 1000
  local argv = {
    "curl", "--disable", "--silent", "--globoff", "--path-as-is",
    "--max-time", string.format("%.3f", seconds), "--max-filesize", tostring(req.max_body_bytes),
    "--write-out", "\\n%{response_code}\\n%{header_json}", "--config", "-",
  }
  if req.method == "HEAD" then
    argv[#argv + 1] = "--head"
  else
    argv[#argv + 1] = "--request"
    argv[#argv + 1] = req.method
  end
  return argv, {
    stdin = table.concat(config, "\n") .. "\n", text = false,
    timeout = seconds + 1, env = { T3_ENVIRONMENT_TOKEN = false, T3_BOARD_CONFIG = false },
  }
end

local function response(result, reason)
  if not result then return nil, reason end
  -- curl writes its final status even on a size cutoff or partial transfer.
  local body, status, text = (result.stdout or ""):match("^(.*)\n(%d%d%d)\n(.*)$")
  status = tonumber(status)
  if result.code == 63 then return { too_large = true, status = status } end
  if not result.ok then
    if status == 401 or status == 403 then return { status = status } end
    return nil, { exit_code = result.code, timed_out = result.timed_out or result.code == 28 }
  end
  -- header_json keeps repeated headers and describes only the final response.
  local headers = text and json.decode(text)
  if type(headers) ~= "table" then
    if status == 401 or status == 403 then return { status = status } end
    return nil, "invalid curl output (need curl 7.83+)"
  end
  for key, values in pairs(headers) do
    if #values == 1 then headers[key] = values[1] end
  end
  return { status = status, body = body, headers = headers }
end

-- During an action Rex suspends this invocation while servicing other keys.
function M.transport(req)
  local argv, opts = command(req)
  if not argv then return nil, opts end
  return response(rex.exec(argv, opts))
end

---@return T3HTTP?, T3Error?
function M.new(options)
  local opts = {}
  for key, value in pairs(options or {}) do opts[key] = value end
  opts.base_url = opts.base_url or "http://127.0.0.1:3773"
  opts.timeout = opts.timeout or 8000
  opts.transport = opts.transport or M.transport
  if opts.transport == M.transport then opts.transport_yields = true end
  return HTTP.new(opts)
end

local function require_result(value, err)
  if err then error(err.kind .. ": " .. err.message, 0) end
  return value
end

local function interactive(ctx)
  return ctx.origin == "key" or ctx.origin == "palette"
end

function M.setup(options)
  local client = require_result(M.new(options))
  rex.action {
    name = "t3_environment_id", title = "Show T3 Environment ID", category = "T3",
    run = function(ctx)
      local id = require_result(HTTP.Metadata.environment_id(client))
      if interactive(ctx) then rex.ui.pick { title = "T3 Environment", items = { id } } end
      return id
    end,
  }
  rex.action {
    name = "t3_projects", title = "List T3 Projects", category = "T3",
    run = function(ctx)
      local snapshot = require_result(HTTP.Projects.snapshot(client))
      local projects = type(snapshot.body) == "table" and snapshot.body.projects
      if not json.is_array(projects) then error("protocol: invalid T3 project snapshot", 0) end
      local items = {}
      for i, project in ipairs(projects) do
        if type(project) ~= "table" or type(project.id) ~= "string" or type(project.title) ~= "string" then
          error("protocol: invalid T3 project", 0)
        end
        items[i] = { id = project.id, title = project.title }
      end
      if interactive(ctx) then
        if #items == 0 then
          rex.ui.pick { title = "T3 Projects", items = { "No projects" } }
          return
        end
        local id = rex.ui.pick { title = "T3 Projects", items = items }
        return id
      end
      return { count = #items, projects = items }
    end,
  }
  if options and options.board then require("t3.rex.board").setup(client, options) end
  return client
end

-- Scripts only. An event handler must return immediately. A detached process
-- survives that return, so curl also enforces its own deadline.
---@param req T3Request
---@param done fun(result:T3Response?, err:T3Error?)
function M.start(req, done)
  if not rex.after then error("use start in a rex do script", 0) end
  local argv, opts = command(req)
  if not argv then return done(HTTP.finish(req, nil, opts)) end
  opts.detach = true
  local handle, err = rex.exec.start(argv, opts)
  if not handle then return done(HTTP.finish(req, nil, err)) end
  local function poll()
    if handle:running() then
      rex.after(0.05, poll)
    else
      done(HTTP.finish(req, response(handle:wait())))
    end
  end
  rex.after(0.05, poll)
end

-- Coalesce overlapping reads. Never register a listener from init.lua.
function M.on(event, client, endpoint, options, callback, start)
  if not rex.after then error("register events in a rex do script", 0) end
  if not start and client.transport ~= M.transport then
    error("provide an async start function for this custom transport", 0)
  end
  start = start or M.start
  local busy = false
  rex.on(event, function(ctx, ev)
    if busy then return end
    local req, err = client:prepare(endpoint, options)
    if not req then return callback(nil, err, ctx, ev) end
    if req.method ~= "GET" then error("T3 event handlers require a GET endpoint", 0) end
    busy = true
    start(req, function(result, failure)
      busy = false
      callback(result, failure, ctx, ev)
    end)
  end)
end

return M
