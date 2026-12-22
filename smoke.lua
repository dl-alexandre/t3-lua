-- rex do ./smoke.lua [base_url=http://127.0.0.1:3773]
-- No token, action installation, or event loop required.
local HTTP = require("t3.http")
local client, err = require("t3.rex").new {
  base_url = rex.args.base_url or os.getenv("T3_HTTP_URL"),
  timeout = 3000,
}
if not client then error(err.message, 0) end
local id, failure = HTTP.Metadata.environment_id(client)
if not id then error(failure.kind .. ": " .. failure.message, 0) end
return { ok = true, environmentId = id }
