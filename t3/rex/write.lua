-- Shared review and submission for interactive Rex actions and native blocks.
local Board = require("t3.board")
local RPC = require("t3.rpc")
local socket = require("t3.rex.rpc")
local M = {}

local function refused(message)
  return nil, { kind = "configuration", code = "not_sent", message = message }
end

function M.available(row, action)
  if action == "interrupt" then return row.run_id ~= nil end
  if action == "approval" then return Board.can_review(row) end
  return action == "send"
end

function M.current(env, target)
  local snapshot, err = Board.snapshot(env.client)
  if not snapshot then return nil, err end
  for _, item in ipairs(snapshot.rows) do
    if item.id == target.id and item.project_id == target.project_id then return item end
  end
  return refused("Thread unavailable. Refresh the list.")
end

local function subject(env, row)
  return env.name .. " / " .. row.project .. " / " .. row.title .. "\nThread " .. row.id
end

function M.prepare(env, row, action, text)
  if env.writes ~= true then return refused("Writes are disabled for this environment") end
  if not M.available(row, action) then
    return refused(action == "interrupt" and "No active run" or "No eligible approval. Review in T3")
  end
  local op = { env = env, row = row, action = action, details = subject(env, row) }
  if action == "send" then
    if type(text) ~= "string" or not text:find("%S") or text:find("%c") then
      return refused("Enter a nonempty, single-line message")
    end
    op.mode = row.run_id and "queue_after_active" or "start_immediately"
    op.title = row.run_id and "Queue message" or "Send message"
    op.word = row.run_id and "queue" or "send"
    op.text = text
    if row.run_id then op.details = op.details .. "\nAfter run " .. row.run_id end
    op.details = op.details .. "\n\n" .. text
  elseif action == "interrupt" then
    op.title, op.word = "Interrupt run", "interrupt"
    op.details = op.details .. "\nRun " .. row.run_id .. "\nQueued work may still start."
  else
    local card, err = Board.approval(env.client, row)
    if not card then return nil, err end
    op.title, op.card = "Review approval", card
    op.details = op.details .. "\nRequest " .. row.request_id .. "\n\n" .. card.text
    op.word = card.choices.accept and (card.choices.decline and "accept or decline" or "accept") or "decline"
  end
  return op
end

function M.confirmed(op, answer)
  if op.card then return op.card.choices[answer] == true end
  return answer == op.word
end

-- A confirmation is single-use. Bind it to the displayed environment, thread,
-- run and request. Never guess a new target if a prompt outlived its snapshot.
function M.submit(op, answer)
  if op.used or op.env.writes ~= true or not M.confirmed(op, answer) then
    return refused("Cancelled")
  end
  op.used = true
  local env, row = op.env, op.row
  local current, err = M.current(env, row)
  if not current then return nil, err end
  if current.run_id ~= row.run_id or current.latest_run_id ~= row.latest_run_id
      or current.title ~= row.title or current.project ~= row.project then
    return refused("Thread changed. Refresh and review again.")
  end
  if op.card then
    if current.request_id ~= row.request_id or current.request_kind ~= row.request_kind then
      return refused("Request changed. Refresh and review again.")
    end
    local card, failure = Board.approval(env.client, current)
    if not card then return nil, failure end
    if card.text ~= op.card.text or not card.choices[answer] then
      return refused("Approval changed. Refresh and review again.")
    end
  end
  local ids, failure = socket.ids()
  if not ids then return nil, failure end
  local rpc = socket.new(env.client)
  local opts = { command_id = ids[1] }
  if op.action == "send" then
    opts.message_id, opts.mode = ids[2], op.mode
    opts.created_by, opts.creation_source = "user", "server"
    return RPC.Thread.dispatch(rpc, row.id, op.text, opts)
  elseif op.action == "interrupt" then
    return RPC.Thread.interrupt(rpc, row.id, row.run_id, opts)
  else
    return RPC.Thread.respond(rpc, row.id, row.request_id, answer, opts)
  end
end

return M
