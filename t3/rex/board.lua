local Board = require("t3.board")
local json = require("t3.json")
local M = {}

local function read(result, err)
  if err then error(Board.error_message(err), 0) end
  return result
end

-- Rex 1.0 can browse the same snapshots in the palette, without a block plugin.
local function palette(environments, ctx, mode)
  local interactive = ctx.origin == "key" or ctx.origin == "palette"
  local index = 1
  if interactive and #environments > 1 then
    local choices = {}
    for i, entry in ipairs(environments) do
      choices[i] = { id = tostring(i), title = entry.name }
    end
    local choice = rex.ui.pick { title = "T3 Environment", items = choices }
    index = tonumber(choice)
    if not index then return end
  end
  local client = environments[index].client
  local snapshot = read(Board.snapshot(client))
  local category
  if mode == "status" then
    if not interactive then return snapshot.counts end
    local choices = {}
    for _, name in ipairs(Board.filters) do
      local total = name == "All" and #snapshot.rows or snapshot.counts[name]
      choices[#choices + 1] = { id = name, title = name, detail = tostring(total) }
    end
    category = rex.ui.pick { title = "T3 Thread Status", items = choices }
    if not category then return end
  end
  local attention = mode == "attention"
  local items = {}
  local matches = Board.filter(snapshot, nil, "", false, nil, category, attention)
  for _, row in ipairs(matches) do
    local counts = Board.indicators(row)
    local info = row.status .. (counts ~= "" and " · " .. counts or "")
    items[#items + 1] = { id = row.id, title = row.title, subtitle = row.project, detail = info }
  end
  if not interactive then return { count = #items, threads = items } end
  local title = attention and "T3 Needs Attention" or "T3 Threads"
  if #items == 0 then
    rex.ui.pick { title = title, items = { attention and "No blocking requests" or "No matching threads" } }
    return
  end
  local selected = rex.ui.pick { title = title, items = items }
  if not selected then return end
  local detail = read(Board.conversation(client, selected))
  local messages = {}
  for i = #detail.messages, 1, -1 do
    local m = detail.messages[i]
    messages[#messages + 1] = {
      id = tostring(i), title = m.text:gsub("%s+", " "), subtitle = m.role, detail = m.at:sub(12, 16),
    }
  end
  if #messages == 0 then messages[1] = "No messages yet" end
  rex.ui.pick { title = "Recent T3 Messages", items = messages }
end

function M.setup(client, options)
  -- The separate process only knows how to construct the default Bearer
  -- transport. Custom clients stay in the palette that owns their options.
  local native = rex.plugin ~= nil and rex.text ~= nil and not options.transport
    and not options.headers and (not options.auth_scheme or options.auth_scheme == "Bearer")
  local environments, config, names = {}, {}, {}
  local function add(name, http, token)
    assert(type(name) == "string" and name:match("^[%w_.%- ]+$") and name:find("%S")
      and #name <= 48 and not names[name], "expected a unique, short T3 environment name")
    names[name] = true
    environments[#environments + 1] = { name = name, client = http }
    config[#config + 1] = { name = name, base_url = http.base_url, token = token,
      timeout = http.timeout, max_body_bytes = http.max_body_bytes }
  end
  add(options.name or "Default", client, options.token)
  for _, entry in ipairs(options.environments or {}) do
    -- Never inherit credentials, headers or a custom transport across origins.
    assert(type(entry) == "table" and entry.base_url, "missing T3 environment base_url")
    if entry.transport or entry.headers or (entry.auth_scheme and entry.auth_scheme ~= "Bearer") then
      native = false
    end
    add(entry.name, read(require("t3.rex").new(entry)), entry.token)
  end
  if native then
    -- The plugin is a separate Lua process. Never put credentials into
    -- block options, keybindings, action results or persisted block state.
    rex.plugin {
      name = "io.github.dl-alexandre.t3", module = "t3.rex.block",
      env = { T3_BOARD_CONFIG = assert(json.encode(config)), T3_ENVIRONMENT_TOKEN = "" },
    }
  end
  rex.action {
    name = "t3_attention", title = "Show T3 Threads Needing Input", category = "T3",
    run = function(ctx) return palette(environments, ctx, "attention") end,
  }
  rex.action {
    name = "t3_status", title = "Filter T3 Threads by Status", category = "T3",
    run = function(ctx) return palette(environments, ctx, "status") end,
  }
  rex.action {
    name = "t3_board", title = "Open T3 Thread Board", category = "T3",
    run = function(ctx)
      if not native then return palette(environments, ctx) end
      local window, err = rex.session.new_window {
        window_label = "T3",
        layout = rex.layout.block { flavor = "io.github.dl-alexandre.t3.board" },
      }
      if not window then error(err, 0) end
      return { window_id = window.window_id, block_id = window.block_ids[1] }
    end,
  }
end

return M
