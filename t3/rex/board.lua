local Board = require("t3.board")
local M = {}

local function read(result, err)
  if err then error(Board.error_message(err), 0) end
  return result
end

-- Rex 1.0 can browse the same snapshots in the palette, without a block plugin.
local function palette(client, ctx)
  local snapshot = read(Board.snapshot(client))
  local items = {}
  for i, row in ipairs(snapshot.rows) do
    items[i] = { id = row.id, title = row.title, subtitle = row.project, detail = row.status }
  end
  if ctx.origin ~= "key" and ctx.origin ~= "palette" then return { count = #items, threads = items } end
  if #items == 0 then
    rex.ui.pick { title = "T3 Threads", items = { "No active threads" } }
    return
  end
  local selected = rex.ui.pick { title = "T3 Threads", items = items }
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
  if native then
    -- The plugin is a separate Lua process. Never put credentials into
    -- block options, keybindings, action results or persisted block state.
    rex.plugin {
      name = "io.github.dl-alexandre.t3", module = "t3.rex.block",
      env = { T3_HTTP_URL = client.base_url, T3_ENVIRONMENT_TOKEN = options.token or "" },
    }
  end
  rex.action {
    name = "t3_board", title = "Open T3 Thread Board", category = "T3",
    run = function(ctx)
      if not native then return palette(client, ctx) end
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
