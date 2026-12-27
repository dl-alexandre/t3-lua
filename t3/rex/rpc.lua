-- An optional one-command WebSocket transport. Only the static program is
-- passed on argv. Tickets, origins, prompts and commands travel over stdin.
local HTTP = require("t3.http")
local RPC = require("t3.rpc")
local json = require("t3.json")
local M = {}

local function run(program, input, seconds)
  return rex.exec({ "node", "--no-warnings", "-e", program }, {
    stdin = input, text = false, timeout = seconds, stderr = false,
    env = { T3_BOARD_CONFIG = false, T3_ENVIRONMENT_TOKEN = false, NODE_OPTIONS = false },
  })
end

local function unsent(message)
  return nil, { kind = "transport", code = "not_sent", message = message }
end

function M.ids()
  local result = run([[
    const {randomUUID} = require("node:crypto");
    if (typeof WebSocket !== "function") process.exit(1);
    process.stdout.write(JSON.stringify([randomUUID(), randomUUID()]));
  ]], "", 3)
  local ids = result and result.ok and json.decode(result.stdout)
  if not json.is_array(ids) or #ids ~= 2 then
    return unsent("Not sent. Rex writes require Node.js 22.4+ on PATH.")
  end
  return ids
end

-- T3's unary Effect RPC may arrive alone or in a batch with other messages.
-- A dropped connection after send() is ambiguous. Never reconnect or resubmit.
local exchange = [=[
const {readFileSync} = require("node:fs");
let attempted = false, finished = false;
function finish(reply) {
  if (finished) return;
  finished = true;
  const output = JSON.stringify({reply, attempted});
  process.stdout.write(output, () => process.exit(0));
}
try {
  const {url, request, timeout, limit} = JSON.parse(readFileSync(0, "utf8"));
  const ws = new WebSocket(url);
  ws.binaryType = "arraybuffer";
  setTimeout(() => finish(), timeout);
  ws.onclose = ws.onerror = () => finish();
  ws.onopen = () => {
    if (finished) return;
    attempted = true;
    ws.send(JSON.stringify(request));
  };
  ws.onmessage = ({data}) => {
    try {
      if (Buffer.byteLength(data) > limit) return finish();
      const frame = JSON.parse(typeof data === "string" ? data : new TextDecoder("utf-8", {fatal:true}).decode(data));
      for (const m of Array.isArray(frame) ? frame : [frame]) {
        if (m._tag === "Ping") ws.send('{"_tag":"Pong"}');
        else if (m._tag === "Exit" && m.requestId === request.id) return finish(m);
        else if (m._tag === "ClientProtocolError" || m._tag === "Defect") return finish();
      }
    } catch { finish(); }
  };
} catch { finish(); }
]=]

local function transport(http, request)
  local res, err = HTTP.Auth.web_socket_ticket_for(http, "rpc")
  if not res then
    if err.code == 401 or err.code == 403 then return nil, err end
    return unsent("Not sent. Could not obtain a T3 RPC ticket.")
  end
  local ticket = type(res.body) == "table" and res.body.ticket
  if type(ticket) ~= "string" or not ticket:find("%S") then return unsent("Not sent. Invalid RPC ticket.") end
  local url = http.base_url:gsub("^http", "ws") .. "/ws?orchestrationProtocol=2&wsTicket="
    .. ticket:gsub("[^%w_.~%-]", function(c) return string.format("%%%02X", c:byte()) end)
  local input = json.encode({ url = url, request = request, timeout = http.timeout, limit = http.max_body_bytes })
  if not input then return unsent("Not sent. Invalid RPC request.") end
  local result = run(exchange, input, http.timeout / 1000 + 1)
  if not result or not result.ok then return nil end
  local response = json.decode(result.stdout)
  if type(response) ~= "table" then return nil end
  if response.attempted == false then return unsent("Not sent. T3 WebSocket unavailable.") end
  return response.reply
end

function M.new(http)
  return RPC.new { transport_yields = true, transport = function(req) return transport(http, req) end }
end

return M
