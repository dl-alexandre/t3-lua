local json = require("t3.json")

---@class T3Error
---@field kind "configuration"|"transport"|"protocol"|"http"|"rpc"
---@field message string
---@field code? integer|"not_sent"|"outcome_unknown"
---@field command_id? string
---@field details? any

---@class T3Response
---@field status integer
---@field headers table<string,string|string[]>
---@field body any

---@class T3Request
---@field method string
---@field url string
---@field headers table<string,string>
---@field body? string
---@field timeout integer Milliseconds
---@field max_body_bytes integer
---@field decode "auto"|"json"|"binary"

---@class T3RawResponse
---@field status? integer
---@field headers? table<string,string|string[]>
---@field body? string
---@field too_large? boolean

---@alias T3Transport fun(request:T3Request): T3RawResponse?, any?

---@class T3Options
---@field params? table<string,string>
---@field query? table<string,string|number|boolean>
---@field headers? table<string,string>
---@field json? any
---@field form? table<string,string|number|boolean>
---@field body? string
---@field content_type? string
---@field decode? "auto"|"json"|"binary"
---@field timeout? integer
---@field max_body_bytes? integer

---@alias T3Procedure fun(client:T3HTTP, opts?:T3Options): T3Response?, T3Error?

---@class T3HTTP
---@field Metadata T3Metadata
---@field Auth T3Auth
---@field OAuth T3OAuth
---@field Orchestration T3Orchestration
---@field Projects T3Projects
---@field PullRequests T3PullRequests
---@field Preview T3Preview
---@field Voice T3Voice
---@field Connect T3Connect
---@field PeerLink T3PeerLink
---@field Webhooks T3Webhooks
---@field base_url string
---@field headers table<string,string>
---@field timeout integer
---@field max_body_bytes integer
---@field transport T3Transport
---@field transport_yields boolean
local HTTP = {}
HTTP.__index = HTTP

local function failure(kind, message, details, code)
  return nil, { kind = kind, message = message, details = details, code = code }
end

-- Keep validation failures separate from exceptions raised by the transport.
local function checked(fn, ...)
  local ok, value = pcall(fn, ...)
  if not ok then return failure("configuration", value) end
  return value
end

local function check(condition, message)
  if not condition then error(message, 0) end
end

local function positive(n, name)
  check(type(n) == "number" and n > 0 and n % 1 == 0, name .. " must be a positive integer")
  return n
end

local function origin(url)
  local message = "base_url must be an HTTPS or loopback HTTP origin without credentials, path, query or fragment"
  check(type(url) == "string", message)
  local scheme, authority = url:match("^(https?)://([^/]+)/?$")
  check(authority, message)
  local host, port = authority:match("^([%w.%-]+)(.*)$")
  if not host then host, port = authority:match("^(%[[%x:%.]+%])(.*)$") end
  check(host, message)
  if port ~= "" then
    local number = tonumber(port:match("^:(%d+)$") or "")
    check(number and number > 0 and number <= 65535, message)
  end
  check(scheme == "https" or host == "localhost" or host == "127.0.0.1" or host == "[::1]", message)
  return scheme .. "://" .. authority
end

local managed = { authorization = true, host = true, ["content-length"] = true, ["transfer-encoding"] = true }

local function clean(s)
  return type(s) == "string" and not s:find("%c")
end

local function add_headers(out, headers)
  if headers == nil then return end
  check(type(headers) == "table", "headers must be a map")
  for name, value in pairs(headers) do
    check(type(name) == "string" and name:match("^[%w_%-]+$") and clean(value), "invalid HTTP header")
    name = name:lower()
    check(not managed[name], "use token for Authorization, routing and framing headers are managed by the client")
    out[name] = value
  end
end

local function new(options)
  check(type(options) == "table", "expected HTTP options")
  local base_url = origin(options.base_url)
  check(type(options.transport) == "function", "transport must be a function")
  local scheme = options.auth_scheme or "Bearer"
  check(scheme == "Bearer" or scheme == "DPoP", "auth_scheme must be Bearer or DPoP")
  local headers = {}
  add_headers(headers, options.headers)
  if options.token ~= nil then
    check(clean(options.token) and options.token ~= "", "invalid token")
    headers.authorization = scheme .. " " .. options.token
  end
  return setmetatable({
    base_url = base_url, headers = headers, transport = options.transport,
    transport_yields = options.transport_yields == true,
    timeout = positive(options.timeout or 30000, "timeout"),
    max_body_bytes = positive(options.max_body_bytes or 16777216, "max_body_bytes"),
  }, HTTP)
end

---@param options {base_url:string, transport:T3Transport, transport_yields?:boolean, token?:string, auth_scheme?:string, headers?:table, timeout?:integer, max_body_bytes?:integer}
---@return T3HTTP?, T3Error?
function HTTP.new(options)
  return checked(new, options)
end

local function escape(value)
  return (value:gsub("[^a-zA-Z0-9_.~%-]", function(byte)
    return string.format("%%%02X", byte:byte())
  end))
end

local function form(fields)
  check(type(fields) == "table", "expected a map of form or query parameters")
  local parts = {}
  for key, value in pairs(fields) do
    local t = type(value)
    check(type(key) == "string" and (t == "string" or t == "number" or t == "boolean"),
      "expected string keys and scalar values")
    parts[#parts + 1] = escape(key) .. "=" .. escape(tostring(value))
  end
  table.sort(parts)
  return (table.concat(parts, "&"):gsub("%%20", "+"))
end

local function encode(opts, encoding)
  local body, content_type
  local selected
  for _, key in ipairs({ "json", "form", "body" }) do
    if opts[key] ~= nil then
      check(not selected, "choose only one of json, form or body")
      selected = key
    end
  end
  if encoding == "raw" then encoding = "body" end
  if encoding and selected then
    check(selected == encoding, "unexpected payload for this endpoint")
  end
  encoding = selected or encoding
  if encoding == "json" then
    local value = opts.json
    if value == nil then value = {} end
    local reason
    body, reason = json.encode(value)
    check(body, reason)
    content_type = "application/json"
  elseif encoding == "form" then
    body = form(opts.form == nil and {} or opts.form)
    content_type = "application/x-www-form-urlencoded"
  elseif opts.body ~= nil then
    check(type(opts.body) == "string", "raw body must be a string")
    body, content_type = opts.body, opts.content_type or "application/octet-stream"
    check(clean(content_type), "invalid HTTP header")
  end
  return body, content_type
end

local methods = { GET=true, POST=true, PUT=true, PATCH=true, DELETE=true, HEAD=true, OPTIONS=true }
local function prepare(client, method, path, opts, spec)
  check(type(opts) == "table", "expected request options")
  check(type(method) == "string" and methods[method:upper()], "invalid HTTP method")
  check(clean(path) and path:sub(1, 1) == "/" and path:sub(1, 2) ~= "//" and
    not path:find("[#\\%s]"), "HTTP paths must be same-origin root paths without fragments")
  local query = form(opts.query or {})
  if query ~= "" then path = path .. (path:find("?", 1, true) and "&" or "?") .. query end

  local body, content_type = encode(opts, spec and spec.encoding)
  local headers = {}
  for name, value in pairs(client.headers) do headers[name] = value end
  add_headers(headers, opts.headers)
  if content_type then headers["content-type"] = content_type end
  if spec and spec.orchestration_protocol then headers["x-t3-orchestration-protocol"] = "2" end

  local decode = opts.decode or "auto"
  check(decode == "auto" or decode == "json" or decode == "binary", "invalid decode mode")
  return {
    method = method:upper(), url = client.base_url .. path, headers = headers, body = body,
    timeout = positive(opts.timeout or client.timeout, "timeout"),
    max_body_bytes = positive(opts.max_body_bytes or client.max_body_bytes, "max_body_bytes"),
    decode = decode,
  }
end

local function is_json(headers)
  for name, value in pairs(headers) do
    if type(name) == "string" and name:lower() == "content-type" then
      if type(value) == "table" then value = value[1] end
      if type(value) ~= "string" then return false end
      local mime = value:lower():match("^%s*([^;%s]+)") or ""
      return mime == "application/json" or mime:sub(-5) == "+json"
    end
  end
end

-- Also usable by event loops that complete a prepared request later.
---@param req T3Request
---@return T3Response?, T3Error?
function HTTP.finish(req, raw, reason)
  if not raw then return failure("transport", "T3 HTTP request failed", reason) end
  -- Preserve a known denial even when a proxy truncated the response. A board
  -- must discard cached data before a malformed error body can obscure it.
  local function invalid(message, details)
    if type(raw) == "table" and (raw.status == 401 or raw.status == 403) then
      return failure("http", "T3 HTTP " .. raw.status, { status = raw.status, headers = {} }, raw.status)
    end
    return failure("protocol", message, details)
  end
  if type(raw) == "table" and raw.too_large then
    return invalid("HTTP response exceeded max_body_bytes")
  end
  if type(raw) ~= "table" or type(raw.status) ~= "number" or raw.status % 1 ~= 0
      or raw.status < 100 or raw.status > 599
      or (raw.body ~= nil and type(raw.body) ~= "string")
      or (raw.headers ~= nil and type(raw.headers) ~= "table") then
    return invalid("invalid HTTP response")
  end
  local body, headers = raw.body, raw.headers or {}
  if body and req.method ~= "HEAD" and #body > req.max_body_bytes then
    return invalid("HTTP response exceeded max_body_bytes")
  end
  if body == "" or req.method == "HEAD" then body = nil end
  if body and (req.decode == "json" or (req.decode == "auto" and is_json(headers))) then
    local decoded, err = json.decode(body)
    if err then return invalid("invalid HTTP JSON response", err) end
    body = decoded
  end
  local response = { status = raw.status, headers = headers, body = body }
  if raw.status < 200 or raw.status >= 300 then
    return failure("http", "T3 HTTP " .. raw.status, response, raw.status)
  end
  return response
end

local function send(client, req, err)
  if not req then return nil, err end
  -- Lua 5.1 cannot yield across pcall. Coroutine transports must report
  -- failures as nil, reason so the host can suspend and resume the call.
  if client.transport_yields then return HTTP.finish(req, client.transport(req)) end
  local ok, raw, reason = pcall(client.transport, req)
  if not ok then return HTTP.finish(req, nil, raw) end
  return HTTP.finish(req, raw, reason)
end

---@param opts? T3Options
---@return T3Response?, T3Error?
function HTTP:request(method, path, opts)
  return send(self, checked(prepare, self, method, path, opts or {}))
end

local catalog, ordered = {}, {}
local function prepare_call(client, endpoint, opts)
  local spec = catalog[endpoint]
  check(spec, "unknown HTTP endpoint")
  check(type(opts) == "table", "expected request options")
  local params = opts.params or {}
  check(type(params) == "table", "path params must be a string-keyed map")
  local path = spec.path:gsub(":([%a][%w]*)", function(key)
    local value = params[key]
    check(type(value) == "string" and value ~= "", "missing path parameter " .. key)
    check(value ~= "." and value ~= "..", "invalid path parameter " .. key)
    return escape(value)
  end)
  return prepare(client, spec.method, path, opts, spec)
end

---@param endpoint string
---@param opts? T3Options
---@return T3Request?, T3Error?
function HTTP:prepare(endpoint, opts)
  return checked(prepare_call, self, endpoint, opts or {})
end

---@param endpoint string
---@param opts? T3Options
---@return T3Response?, T3Error?
function HTTP:call(endpoint, opts)
  return send(self, self:prepare(endpoint, opts))
end

function HTTP.endpoints()
  return ordered
end

local function named(spec)
  return function(client, ...)
    local n = #spec.path_params
    local opts = select(n + 1, ...) or {}
    if type(opts) ~= "table" or select("#", ...) > n + 1 then
      return failure("configuration", "expected path arguments followed by options")
    end
    if n == 0 then return client:call(spec.id, opts) end
    local copy = { params = {} }
    for k, v in pairs(opts) do if k ~= "params" then copy[k] = v end end
    for i, name in ipairs(spec.path_params) do copy.params[name] = select(i, ...) end
    return client:call(spec.id, copy)
  end
end

local namespaces = {
  metadata = "Metadata", auth = "Auth", oauth = "OAuth", orchestration = "Orchestration",
  projects = "Projects", pull_requests = "PullRequests", voice = "Voice", connect = "Connect",
  peer_link = "PeerLink", webhooks = "Webhooks", preview = "Preview",
}
for _, row in ipairs(require("t3.catalog")) do
  local group, name, method, path, encoding = unpack(row)
  local spec = {
    id = group .. "_" .. name, group = group, name = name, method = method, path = path,
    encoding = encoding, path_params = {}, orchestration_protocol = group == "orchestration",
  }
  for key in path:gmatch(":([%a][%w]*)") do
    spec.path_params[#spec.path_params + 1] = key
  end
  ordered[#ordered + 1], catalog[spec.id] = spec, spec
  local namespace = namespaces[group]
  HTTP[namespace] = HTTP[namespace] or {}
  HTTP[namespace][name] = named(spec)
end

---@param client T3HTTP
---@return string?, T3Error?
function HTTP.Metadata.environment_id(client)
  local response, err = HTTP.Metadata.descriptor(client)
  if not response then return nil, err end
  local id = type(response.body) == "table" and response.body.environmentId
  if type(id) ~= "string" or id == "" or id:find("^%s") or id:find("%s$") then
    return failure("protocol", "invalid T3 environment descriptor", response)
  end
  return id
end

return HTTP
