-- Entry point loaded by Rex in its own Lua plugin process.
local Board = require("t3.board")
local view = require("t3.rex.view")
local token = os.getenv("T3_ENVIRONMENT_TOKEN")
local client, config_error = require("t3.rex").new {
  base_url = os.getenv("T3_HTTP_URL"),
  token = token ~= "" and token or nil,
  timeout = 3000,
}

local function filter(c)
  local selection = c.rows[c.index]
  c.rows, c.index = Board.filter(c.snapshot, c.project, c.query, c.pending, selection and selection.id)
end

local function cycle_project(c, step)
  local projects = c.snapshot.projects
  local index = 0
  for i, project in ipairs(projects) do
    if project.id == c.project then index = i end
  end
  local target = projects[(index + step) % (#projects + 1)]
  c.project = target and target.id
  filter(c)
end

local function reset(c)
  c.snapshot, c.rows, c.index = nil, {}, 1
  c.query, c.pending, c.editing, c.help = "", false, false, false
  c.thread, c.detail, c.lines, c.project = nil, nil, nil, nil
end

local function refresh(block)
  local c = block.cache
  if c.loading then return end
  c.loading = true
  block:redraw()
  -- Running the request inside a block-owned timer keeps it out of draw/key.
  -- Rex ends a plugin's subprocess when its callback returns, so use the
  -- bounded rex.exec transport here, never the detached rex do transport.
  block:after(0.01, function(b)
    local requested = c.thread
    local result, err
    if not client then
      err = config_error
    elseif c.thread then
      result, err = Board.conversation(client, c.thread.id)
    else
      result, err = Board.snapshot(client)
    end
    c.loading = false
    -- A yielded request may complete after navigation. Only apply it to
    -- the view that requested it. Authorization failures clear both views.
    c.denied = err and (err.code == 401 or err.code == 403)
    if c.denied then
      reset(c)
      b:set_title("T3 Threads")
    elseif c.thread ~= requested then
      return refresh(b)
    end
    c.error = err and Board.error_message(err)
    if err then
      if err.code == 404 and c.thread then c.detail, c.lines = nil, nil end
    elseif c.thread then
      c.detail, c.lines = result, nil
    else
      c.snapshot = result
      if c.project then cycle_project(c, 0) else filter(c) end
    end
    b:redraw()
  end)
end

local function create(b)
  local c = b.cache
  reset(c)
  b:set_title("T3 Threads")
  refresh(b)
  b:every(15, function(block)
    if not c.thread and not c.editing and not c.denied then refresh(block) end
  end)
end

local function back(b)
  local c = b.cache
  c.thread, c.detail, c.lines, c.error = nil, nil, nil, nil
  b:set_title("T3 Threads")
  refresh(b)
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
  elseif e.text and not e.text:find("%c") and #c.query < 128 then
    c.query = c.query .. e.text
  end
  filter(c)
end

local function key(b, e)
  local c, k = b.cache, e.key
  if c.editing then return search(c, e) end
  if k == "q" then return b:close() end
  if k == "?" or k == "shift+/" or e.text == "?" then
    c.help = not c.help
    return
  end
  if c.help then
    if k == "esc" then c.help = false end
    return
  end
  if k == "r" then return refresh(b) end

  local page = c.page or 1
  local moves = { up = -1, k = -1, down = 1, j = 1, pageup = -page, pagedown = page }
  if c.thread then
    if k == "esc" or k == "left" then return back(b) end
    if k == "home" then c.top = 1 end
    if k == "end" then c.top = nil end
    if moves[k] then c.top = (c.top or c.last_page or 1) + moves[k] end
  elseif c.snapshot then
    if k == "tab" or k == "shift+tab" then
      cycle_project(c, k == "tab" and 1 or -1)
    elseif k == "a" then
      c.pending = not c.pending
      filter(c)
    elseif k == "/" then
      c.previous, c.editing = c.query, true
    elseif k == "esc" then
      c.query, c.project, c.pending = "", nil, false
      filter(c)
    elseif (k == "enter" or k == "right") and c.rows[c.index] then
      c.thread, c.top, c.last_page, c.error = c.rows[c.index], nil, nil, nil
      b:set_title("T3 Messages")
      refresh(b)
    elseif k == "home" then
      c.index = 1
    elseif k == "end" then
      c.index = math.max(1, #c.rows)
    elseif moves[k] then
      c.index = math.max(1, math.min(#c.rows, c.index + moves[k]))
    end
  end
end

rex.block_type {
  name = "io.github.dl-alexandre.t3.board",
  title = "T3 Thread Board",
  create = create,
  key = key,
  draw = function(block, frame) view.draw(block.cache, frame) end,
}
