-- Keep all request/selection state on the block, never on the shared plugin.
local Board = require("t3.board")
local Write = require("t3.rex.write")
local Controller = {}

local function save(b)
  local c, state = b.cache, b.state
  if not state then return end
  -- Persist only preferences and opaque IDs, never a row, message or client.
  local row = c.rows[c.index]
  state.environment = c.name
  state.project = c.project
  state.selected = row and row.id or nil
  state.open = c.thread ~= nil
  state.category = c.category
  state.pending, state.attention = c.pending, c.attention
  state.query = c.editing and c.previous or c.query
end

local function filter(c, target)
  local selection = c.rows[c.index]
  c.rows, c.index = Board.filter(c.snapshot, c.project, c.query, c.pending,
    target or (selection and selection.id), c.category, c.attention)
end

local function cycle_project(c, step, target_id)
  local projects = c.snapshot.projects
  local index = 0
  for i, project in ipairs(projects) do
    if project.id == c.project then index = i end
  end
  local target = projects[(index + step) % (#projects + 1)]
  c.project = target and target.id
  filter(c, target_id)
end

local function reset(c)
  c.snapshot, c.rows, c.index = nil, {}, 1
  c.query, c.pending, c.attention, c.category = "", false, false, "All"
  c.editing, c.previous, c.help = false, nil, false
  c.thread, c.detail, c.lines, c.project = nil, nil, nil, nil
  c.top, c.last_page, c.restore, c.error = nil, nil, nil, nil
  c.denied, c.missing = false, false
  c.review, c.busy, c.notice = nil, nil, nil
end

local function restore(c, state)
  if not state or state.environment ~= c.name then return end
  if type(state.project) == "string" then c.project = state.project end
  if type(state.query) == "string" and #state.query <= 128 and not state.query:find("%c") then
    c.query = state.query
  end
  for _, name in ipairs(Board.filters) do
    if name == state.category then c.category = name end
  end
  c.pending, c.attention = state.pending == true, state.attention == true
  if type(state.selected) == "string" then
    c.restore = { id = state.selected, open = state.open == true }
  end
end

local function select_environment(b, index)
  local c = b.cache
  reset(c)
  c.environment = index
  c.name = c.environments[index].name
  c.writable = c.environments[index].writes == true
  -- Ignore any outstanding read from the old environment, even if the user
  -- switches away and back before it finishes.
  c.generation = (c.generation or 0) + 1
  c.loading = false
  b:set_title("T3 Threads")
end

local function open(b, row)
  local c = b.cache
  c.thread, c.top, c.last_page, c.error = row, nil, nil, nil
  c.missing = false
  b:set_title("T3 Messages")
end

local function denied(b, err)
  if not err or (err.code ~= 401 and err.code ~= 403) then return false end
  local c = b.cache
  reset(c)
  c.denied, c.error = true, Board.error_message(err)
  b:set_title("T3 Threads")
  save(b)
  b:redraw()
  return true
end

local function refresh(b)
  local c = b.cache
  if c.loading or c.review or c.busy then return end
  c.loading = true
  b:redraw()
  local generation = c.generation
  -- Yield inside a block-owned callback, outside draw/key. Changing view
  -- during a read schedules just one new read when the old one finishes.
  b:after(0.01, function(block)
    if generation ~= c.generation then return end
    local requested, client = c.thread, c.environments[c.environment].client
    local result, err
    if requested then result, err = Board.conversation(client, requested.id)
    else result, err = Board.snapshot(client) end
    if generation ~= c.generation then return end
    c.loading = false
    if denied(block, err) then return end
    if c.thread ~= requested then return refresh(block) end
    c.error = err and Board.error_message(err)
    if err then
      if err.code == 404 and c.thread then
        c.detail, c.lines, c.missing = nil, nil, true
      end
    elseif c.thread then
      c.detail, c.lines, c.missing = result, nil, false
    else
      c.snapshot, c.denied = result, false
      local saved = c.restore
      c.restore = nil
      if c.project then cycle_project(c, 0, saved and saved.id)
      else filter(c, saved and saved.id) end
      local current = c.rows[c.index]
      if saved and saved.open and current and current.id == saved.id then
        open(block, current)
        refresh(block)
      end
      if not c.editing then save(block) end
    end
    block:redraw()
  end)
end

function Controller.create(b, environments)
  local c, index = b.cache, 1
  c.environments = environments
  if b.state then
    for i, env in ipairs(environments) do
      if env.name == b.state.environment then index = i end
    end
  end
  select_environment(b, index)
  restore(c, b.state)
  refresh(b)
  b:every(15, function(block)
    if not c.thread and not c.editing and not c.denied then refresh(block) end
  end)
  b:every(5, function(block)
    -- Only follow the tail. A bounded history window can slide under a reader.
    if c.thread and not c.top and not c.missing and not c.help then refresh(block) end
  end)
end

local function search(c, e)
  if e.key == "esc" then
    c.query, c.editing = c.previous, false
  elseif e.key == "enter" then
    c.editing = false
  elseif e.key == "backspace" then
    c.query = c.query:gsub("[^\128-\191][\128-\191]*$", "")
  elseif e.key == "ctrl+u" then
    c.query = ""
  elseif e.text and not e.text:find("%c") and #c.query + #e.text <= 128 then
    c.query = c.query .. e.text
  end
  filter(c)
end

-- Native method keys take precedence over raw key callbacks. Use Rex's input
-- mode so letters like 'q' and 'r' remain text while entering a search.
function Controller.search(b, args)
  local c = b.cache
  if not c.snapshot or c.thread or c.editing or c.help or c.review or c.busy then return end
  local generation = c.generation
  c.previous, c.editing = c.query, true
  local query = args and args.query or b:input { title = "Search T3 threads" }
  if generation ~= c.generation or not c.snapshot then return end
  c.editing = false
  if query == nil then return end
  if type(query) ~= "string" or #query > 128 or query:find("%c") then
    error("Expected a single-line query of at most 128 bytes", 0)
  end
  c.query = query
  filter(c)
  save(b)
end

local commands = { m = "send", x = "interrupt", p = "approval" }

local function prepare(b, action)
  local c = b.cache
  local row = c.thread or c.rows[c.index]
  if not c.writable or not row or c.loading or c.denied or c.error then return end
  c.busy = "Preparing…"
  local env = c.environments[c.environment]
  -- Message polling doesn't refresh the shell. Refresh its run and request
  -- before showing a review in an open conversation.
  if c.thread then
    local current, err = Write.current(env, row)
    if not current then
      c.busy = nil
      if not denied(b, err) then c.notice = Board.error_message(err) end
      return
    end
    row = current
  end
  local message
  if action == "send" then
    message = b:input { title = "Message · " .. row.title }
    if not message then c.busy = nil return end
  end
  local op, err = Write.prepare(env, row, action, message)
  c.busy = nil
  if denied(b, err) then return end
  if err then c.notice = Board.error_message(err) return end
  c.review = { op = op, first = 1 }
end

local function review_key(b, k)
  local c, review = b.cache, b.cache.review
  if k == "esc" or k == "left" or k == "q" then c.review = nil return end
  local step = review.page or 1
  local moves = { up = -1, k = -1, down = 1, j = 1, pageup = -step, pagedown = step }
  if moves[k] then review.first = review.first + moves[k] end
  if k == "home" then review.first = 1 end
  if k == "end" then review.first = review.last or 1 end
  if k ~= "enter" or not review.last or review.first < review.last then return end
  local op = review.op
  c.busy = "Confirming…"
  local answer = b:input { title = "Type " .. op.word .. " to confirm" }
  c.review, c.busy = nil, nil
  if not Write.confirmed(op, answer) then c.notice = "Cancelled" return end
  c.busy = "Checking target…"
  b:redraw()
  local receipt, err = Write.submit(op, answer)
  c.busy = nil
  if denied(b, err) then return end
  if err then
    c.notice = Board.error_message(err)
    return
  end
  c.notice = "Command accepted · sequence " .. receipt.sequence
  refresh(b)
end

local function dispatch(b, k)
  local c = b.cache
  if k == "?" then c.help = not c.help return end
  if c.help then
    if k == "esc" then c.help = false end
    return
  end
  c.notice = nil
  if commands[k] then return prepare(b, commands[k]) end
  if k == "r" then return refresh(b) end
  if k == "e" and #c.environments > 1 then
    select_environment(b, c.environment % #c.environments + 1)
    save(b)
    return refresh(b)
  end
  local page = c.page or 1
  local moves = { up = -1, k = -1, down = 1, j = 1, pageup = -page, pagedown = page }
  if c.thread then
    if k == "esc" or k == "left" then
      c.thread, c.detail, c.lines, c.error = nil, nil, nil, nil
      b:set_title("T3 Threads")
      refresh(b)
    elseif k == "home" then c.top = 1
    elseif k == "end" then c.top = nil
    elseif moves[k] then c.top = (c.top or c.last_page or 1) + moves[k] end
  elseif c.snapshot then
    if k == "tab" or k == "shift+tab" then
      cycle_project(c, k == "tab" and 1 or -1)
    elseif k == "a" or k == "i" then
      c.pending, c.attention = k == "a" and not c.pending, k == "i" and not c.attention
      if c.attention then c.category = "All" end
      filter(c)
    elseif k == "s" then
      for i, name in ipairs(Board.filters) do
        if name == c.category then c.category = Board.filters[i % #Board.filters + 1] break end
      end
      c.attention = false
      filter(c)
    elseif k == "/" then
      c.previous, c.editing = c.query, true
    elseif k == "esc" then
      c.query, c.project, c.pending, c.attention, c.category = "", nil, false, false, "All"
      filter(c)
    elseif (k == "enter" or k == "right") and c.rows[c.index] then
      open(b, c.rows[c.index])
      refresh(b)
    elseif k == "home" then c.index = 1
    elseif k == "end" then c.index = math.max(1, #c.rows)
    elseif moves[k] then c.index = math.max(1, math.min(#c.rows, c.index + moves[k])) end
  end
end

function Controller.key(b, e)
  local c, k = b.cache, e.key
  if c.busy then return end
  if c.review then return review_key(b, k) end
  if c.editing then
    search(c, e)
  else
    if k == "shift+/" or e.text == "?" then k = "?" end
    if k == "q" then return b:close() end
    dispatch(b, k)
  end
  if not c.editing and c.snapshot then save(b) end
end

function Controller.info(b)
  local c = b.cache
  local current = c.rows[c.index]
  return {
    environment = c.name, count = #c.rows, selected = current and current.id,
    category = c.category, attention = c.attention, pending = c.pending,
    totals = c.snapshot and c.snapshot.counts,
    open = c.thread ~= nil, loading = c.loading, denied = c.denied,
    native_keys = c.native_keys == true,
    writable = c.writable, reviewing = c.review ~= nil, busy = c.busy ~= nil,
  }
end

return Controller
