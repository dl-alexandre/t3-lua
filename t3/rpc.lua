-- Unary T3 Effect RPC. A transport owns framing, connection and authentication.
-- The client supplies a single Request and expects the matching Exit.
local json = require("t3.json")
local RPC = { Thread = {} }
RPC.__index = RPC

local function invalid(message)
  return nil, { kind = "configuration", message = message, code = "not_sent" }
end

-- T3 trims entity IDs with JS String.trim(). Reject edge whitespace before
-- transport so decoding cannot silently select a different target.
local spaces = {
  "%s", "\194\160", "\225\154\128", "\226\128[\128-\138\168\169\175]",
  "\226\129\159", "\227\128\128", "\239\187\191",
}

local function id(value)
  if type(value) ~= "string" or value == "" or value:find("%c") then return false end
  for _, space in ipairs(spaces) do
    if value:find("^" .. space) or value:find(space .. "$") then return false end
  end
  return true
end

---@param opts {transport:function,transport_yields?:boolean}
function RPC.new(opts)
  if type(opts) ~= "table" or type(opts.transport) ~= "function" then
    return invalid("expected an RPC transport")
  end
  return setmetatable({ transport = opts.transport, transport_yields = opts.transport_yields == true,
    next_id = 0 }, RPC)
end

local function unknown(kind, command_id)
  return nil, { kind = kind, code = "outcome_unknown", command_id = command_id,
    message = "Outcome unknown. Check the thread before retrying." }
end

local function finish(req, reply, err)
  local command = req.payload
  if not reply then
    if type(err) == "table" and (err.code == "not_sent" or err.code == 401 or err.code == 403) then
      return nil, err
    end
    return unknown("transport", command.commandId)
  end
  if type(reply) ~= "table" or reply._tag ~= "Exit" or reply.requestId ~= req.id
      or type(reply.exit) ~= "table" then return unknown("protocol", command.commandId) end
  local exit = reply.exit
  if exit._tag == "Failure" then
    local cause = exit.cause
    local failure = type(cause) == "table" and #cause == 1 and cause[1]
    if type(failure) == "table" and failure._tag == "Fail" and type(failure.error) == "table"
        and id(failure.error._tag) then
      if failure.error._tag == "EnvironmentAuthorizationError" then
        return nil, { kind = "rpc", code = 403, message = "T3 denied this command",
          command_id = command.commandId, details = cause }
      end
      return nil, { kind = "rpc", message = "T3 rejected this command", command_id = command.commandId,
        details = cause }
    end
    return unknown("rpc", command.commandId)
  end
  local value = exit.value
  if exit._tag ~= "Success" or type(value) ~= "table" or type(value.sequence) ~= "number"
      or value.sequence < 0 or value.sequence % 1 ~= 0
      or (value.threadId ~= nil and value.threadId ~= command.threadId) then
    return unknown("protocol", command.commandId)
  end
  return value
end

local function send(client, command)
  if not id(command.threadId) or not id(command.commandId) then
    return invalid("expected thread_id and command_id")
  end
  if not json.encode(command) then return invalid("invalid command encoding") end
  client.next_id = client.next_id + 1
  local req = { _tag = "Request", id = tostring(client.next_id), tag = "orchestration.dispatchCommand",
    headers = json.array(), payload = command }
  -- Lua 5.1 forbids yielding across pcall. Host transports return explicit errors.
  if client.transport_yields then return finish(req, client.transport(req)) end
  local ok, reply, err = pcall(client.transport, req)
  if not ok then return unknown("transport", command.commandId) end
  return finish(req, reply, err)
end

local modes = { start_immediately = true, queue_after_active = true, defer_start = true,
  restart_active = true, steer_active = true }
local sources = { web = true, mobile = true, mcp = true, provider = true, server = true }
local actors = { user = true, agent = true, system = true }

---@param opts {command_id:string,message_id:string,mode:string,target_run_id?:string,created_by:string,creation_source:string}
function RPC.Thread.dispatch(client, thread_id, text, opts)
  if type(opts) ~= "table" or not id(opts.message_id) or type(text) ~= "string" or not text:find("%S")
      or not actors[opts.created_by] or not sources[opts.creation_source] or not modes[opts.mode] then
    return invalid("expected message text, message_id, created_by, creation_source and mode")
  end
  local targeted = opts.mode == "steer_active" or opts.mode == "restart_active"
  if (targeted and not id(opts.target_run_id)) or (not targeted and opts.target_run_id ~= nil) then
    return invalid("target_run_id is required only for steering and restarting")
  end
  return send(client, {
    type = "message.dispatch", threadId = thread_id, commandId = opts.command_id,
    messageId = opts.message_id, text = text, attachments = json.array(),
    createdBy = opts.created_by, creationSource = opts.creation_source,
    dispatchMode = { type = opts.mode, targetRunId = opts.target_run_id },
  })
end

---@param opts {command_id:string,reason?:string}
function RPC.Thread.interrupt(client, thread_id, run_id, opts)
  if type(opts) ~= "table" or not id(run_id) or (opts.reason ~= nil and type(opts.reason) ~= "string") then
    return invalid("expected run_id and an optional text reason")
  end
  return send(client, { type = "run.interrupt", threadId = thread_id, commandId = opts.command_id,
    runId = run_id, reason = opts.reason })
end

---@param decision "accept"|"decline"
---@param opts {command_id:string}
function RPC.Thread.respond(client, thread_id, request_id, decision, opts)
  if type(opts) ~= "table" or not id(request_id) or (decision ~= "accept" and decision ~= "decline") then
    return invalid("expected request_id and a one-time accept or decline decision")
  end
  return send(client, { type = "runtime-request.respond", threadId = thread_id,
    commandId = opts.command_id, requestId = request_id, decision = decision })
end

return RPC
