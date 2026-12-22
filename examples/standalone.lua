-- Run from the repo root with LuaSocket installed. This short-lived process
-- uses LuaSocket's per-I/O timeout and only accepts loopback HTTP.
local HTTP = require("t3.http")
local http = require("socket.http")
local ltn12 = require("ltn12")

local function transport(req)
  if not req.url:match("^http://") then return nil, "example requires loopback HTTP" end
  local chunks, bytes = {}, 0
  http.TIMEOUT = req.timeout / 1000
  if req.body then req.headers["content-length"] = tostring(#req.body) end
  local ok, status, headers = http.request {
    method = req.method, url = req.url, headers = req.headers, redirect = false,
    source = req.body and ltn12.source.string(req.body),
    sink = function(chunk)
      if chunk then
        bytes = bytes + #chunk
        if bytes > req.max_body_bytes then return nil, "response too large" end
        chunks[#chunks + 1] = chunk
      end
      return 1
    end,
  }
  if bytes > req.max_body_bytes then return { too_large = true } end
  if not ok then return nil, status end
  return { status = status, headers = headers, body = table.concat(chunks) }
end

local client, config_error = HTTP.new {
  base_url = os.getenv("T3_HTTP_URL") or "http://127.0.0.1:3773",
  transport = transport,
}
if not client then error(config_error.message, 0) end
local id, err = HTTP.Metadata.environment_id(client)
if not id then error(err.message, 0) end
print(id)
