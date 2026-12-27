local Board = require("t3.board")
local view = {}
local text, style = rex.text, rex.tui.style
local badge = style { fg = "#14263A", bg = "#8ED7F7", bold = true }
local bold, dim = style { bold = true }, style { dim = true }
local blue = style { fg = "#62B4EB", bold = true }
local amber = style { fg = "#E6AD50", bold = true }
local red = style { fg = "#E77778", bold = true }
local green = style { fg = "#4FBDA0" }
local selected = style { fg = "#E3F1FF", bg = "#243D55", bold = true }
local colors = { Request = amber, Waiting = amber, Running = blue, Starting = blue,
  Failed = red, Done = green, Background = blue, ["Run ended"] = green }

local function clip(value, width)
  return text.truncate(value, math.max(1, width), "…")
end

local function column(value, width)
  return text.pad(clip(value, width - 1), width)
end

local function heading(f, title, right)
  local w = f.width
  local n = text.width(right)
  if n > w - 20 then right, n = "", 0 end
  f:print(2, 1, badge(" T3 "), bold("  " .. clip(title, w - n - 10)))
  if n > 0 then f:print(w - n, 1, dim(right)) end
end

local function hints(f, items)
  local result = {}
  for _, item in ipairs(items) do
    result[#result + 1] = { key = item[1], label = item[2] }
  end
  f:row(f.height):hints(result)
end

local function list(c, f)
  local w, h = f.width, f.height
  local current = c.rows[c.index]
  local project = "All projects"
  if c.snapshot then
    for _, p in ipairs(c.snapshot.projects) do
      if p.id == c.project then project = p.title end
    end
  end
  local count = current and (c.index .. " / " .. #c.rows) or "0 threads"
  heading(f, "Threads · " .. c.name, c.loading and "Updating…" or count)
  local filter = project .. (c.pending and "  ·  Requests" or "")
  if c.attention then filter = "Needs input  ·  " .. filter end
  if c.category ~= "All" then filter = c.category .. "  ·  " .. filter end
  if c.editing then
    f:print(2, 2, blue(clip("/ " .. c.query .. "▏", w - 2)))
  else
    if c.query ~= "" then filter = filter .. "  ·  /" .. c.query end
    f:print(2, 2, dim(clip(filter, w - 2)))
  end
  if c.snapshot and w >= 60 then
    local n = c.snapshot.counts
    local summary = string.format("Input %d   Running %d   Waiting %d   Failed %d   Completed %d",
      n.attention, n.Running, n.Waiting, n.Failed, n.Completed)
    f:print(2, 3, dim(clip(summary, w - 2)))
  end
  if c.editing then
    hints(f, {{"enter","apply"}, {"esc","cancel"}, {"ctrl+u","clear"}})
  elseif c.error and not current then
    hints(f, {{"r","retry"}, {"q","close"}, {"?","help"}})
  elseif c.writable then
    hints(f, {{"m","message"}, {"x","interrupt"}, {"p","approval"}, {"↵","open"},
      {"s","status"}, {"i","input"}, {"?","help"}})
  elseif w < 76 then
    hints(f, {{"↵","open"}, {"?","help"}, {"/","search"}, {"r","refresh"}, {"q","close"}})
  else
    hints(f, {{"↵","open"}, {"s","status"}, {"i","input"}, {"/","search"},
      {"tab","project"}, {"e","env"}, {"?","help"}, {"q","close"}})
  end
  if not current then
    if not c.error then
      local empty = not c.snapshot and "Loading threads…" or
        (#c.snapshot.rows == 0 and "No active threads" or "No matches. Esc clears filters")
      f:print(2, 4, dim(clip(empty, w - 2)))
    end
    return
  end

  local wide = w >= 60
  local project_width = wide and math.min(24, math.floor(w * 0.24)) or 0
  local time_width = w >= 76 and 11 or 0
  local title_width = w - 16 - project_width - time_width
  local function line(y, status, project_name, title, time, active, color)
    local marker = active and "› " or "  "
    local prefix = marker .. column(status, 12)
    local rest = (wide and column(project_name, project_width) or "") .. column(title, title_width)
      .. (time_width > 0 and time or "")
    if active then
      f:print(2, y, selected(text.pad(prefix .. rest, w - 2)))
    else
      f:print(2, y, color(prefix), rest)
    end
  end

  local preview = h >= 13
  c.page = h - (preview and 9 or 6)
  local offset = math.floor((c.index - 1) / c.page) * c.page
  line(4, "STATUS", "PROJECT", "THREAD", "UPDATED UTC", false, dim)
  for i = 1, c.page do
    local row = c.rows[offset + i]
    if not row then break end
    local when = row.updated ~= "" and (row.updated:sub(6,10) .. " " .. row.updated:sub(12,16)) or ""
    local indicators = Board.indicators(row)
    local title = indicators ~= "" and (indicators .. "  ·  " .. row.title) or row.title
    line(4 + i, row.status, row.project, title, when, row == current, colors[row.status] or dim)
  end
  if preview then
    f:print(2, h - 4, dim(string.rep("─", w - 2)))
    f:print(2, h - 3, bold(clip(current.project .. "  /  " .. current.title, w - 2)))
    f:print(2, h - 2, dim(clip(current.preview ~= "" and current.preview or "No message preview", w - 2)))
  end
end

local function messages(c, f)
  local w, h = f.width, f.height
  heading(f, c.thread.title, c.loading and "Updating…" or "Recent messages")
  local follow = c.top and "Paused · End to follow" or "Following"
  f:print(2, 2, dim(clip(c.name .. "  /  " .. c.thread.project .. "  ·  " .. follow, w - 2)))
  if c.writable then
    hints(f, {{"esc","back"}, {"m","message"}, {"x","interrupt"}, {"p","approval"},
      {"end","latest"}, {"?","help"}})
  else
    hints(f, {{"esc","back"}, {"↑↓","scroll"}, {"pgup/dn","page"}, {"end","latest"}, {"r","refresh"}})
  end
  if not c.detail then return end
  if not c.lines or c.wrap_width ~= w then
    local lines = {}
    if c.detail.has_older then lines[1] = dim("Earlier history omitted") end
    for _, m in ipairs(c.detail.messages) do
      local user = m.role == "user"
      local heading = (user and "YOU" or "ASSISTANT") .. "  " .. m.at:sub(12,16)
      lines[#lines + 1] = (user and blue or green)(heading)
      for _, line in ipairs(text.wrap(m.text, w - 4)) do
        lines[#lines + 1] = "  " .. line
      end
      lines[#lines + 1] = ""
    end
    if #c.detail.messages == 0 then lines[#lines + 1] = dim("No recent messages") end
    c.lines, c.wrap_width = lines, w
  end
  c.page = h - 5
  c.last_page = math.max(1, #c.lines - c.page + 1)
  local first = math.max(1, math.min(c.top or c.last_page, c.last_page))
  c.top = first
  if first == c.last_page then c.top = nil end
  for i = first, math.min(first + c.page - 1, #c.lines) do
    f:print(2, 4 + i - first, c.lines[i])
  end
end

local function review(r, f)
  local w, h = f.width, f.height
  heading(f, r.op.title, "Review")
  if r.width ~= w then
    r.width, r.lines = w, text.wrap(r.op.details, w - 4)
  end
  r.page = h - 4
  r.last = math.max(1, #r.lines - r.page + 1)
  r.first = math.max(1, math.min(r.first, r.last))
  for i = r.first, math.min(#r.lines, r.first + r.page - 1) do
    f:print(3, 3 + i - r.first, r.lines[i])
  end
  if r.first < r.last then
    hints(f, {{"↓","scroll to review"}, {"esc","cancel"}})
  else
    hints(f, {{"↵","confirm…"}, {"esc","cancel"}, {"↑","scroll"}})
  end
end

function view.draw(c, f)
  if f.width < 30 or f.height < 7 then
    if c.review then c.review.last = nil end
    f:print(1, 1, dim("T3 · enlarge pane"))
    return
  end
  if c.review then return review(c.review, f) end
  if c.help then
    heading(f, "Default keys", "esc back")
    local keys = c.thread and {
      "↑↓ or j/k   Scroll", "PgUp/PgDn   Scroll a page", "Home/End    First/latest",
      "End         Follow new messages", "e           Next environment",
      "r           Refresh", "Esc         Threads", "q           Close",
    } or {
      "↑↓ or j/k   Move", "Enter       Read messages", "/           Search",
      "Tab         Next project", "Shift+Tab   Previous project", "a           Requests only",
      "s           All / Running / Waiting / Failed / Completed",
      "i           Needs input only", "e           Next environment",
      "Esc         Clear filters", "r           Refresh", "q           Close",
    }
    if c.writable then
      table.insert(keys, 1, "m           Compose message")
      table.insert(keys, 2, "x           Interrupt current run")
      table.insert(keys, 3, "p           Review approval")
    end
    for i, line in ipairs(keys) do
      if i + 1 < f.height then f:print(2, i + 1, line) end
    end
    hints(f, {{"esc","back"}, {"?","toggle help"}})
    return
  end
  if c.thread then messages(c, f) else list(c, f) end
  if c.error then
    local stale = ((c.thread and c.detail) or (not c.thread and c.snapshot)) and "Stale · " or ""
    f:print(2, f.height - 1, red(clip(stale .. c.error .. "  ·  r retry", f.width - 2)))
  elseif c.busy or c.notice then
    f:print(2, f.height - 1, amber(clip(c.busy or c.notice, f.width - 2)))
  end
end

return view
