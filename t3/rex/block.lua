-- Entry point loaded by Rex in its own Lua plugin process.
local adapter = require("t3.rex")
local Controller = require("t3.rex.controller")
local view = require("t3.rex.view")
local json = require("t3.json")

local environments, writable = {}, false
local config = assert(json.decode(os.getenv("T3_BOARD_CONFIG") or "[]"))
for i, entry in ipairs(config) do
  environments[i] = { name = entry.name, client = assert(adapter.new(entry)), writes = entry.writes == true }
  writable = writable or entry.writes == true
end
assert(#environments > 0, "missing T3 board configuration")

local creator = "io.github.dl-alexandre.t3"
local function action(title, keys)
  local key = type(keys) == "table" and keys[1] or keys
  return { title = title, keys = keys, run = function(b) Controller.key(b, { key = key }) end }
end

local function create(b)
  -- Preview.2/.3 use raw keys. On .4 the creator advertises the method keys.
  -- Avoid handling unbound defaults a second time through the legacy handler.
  local list = rex.call("block_creator.list", {})
  for _, entry in ipairs(list and list.creators or {}) do
    if entry.name == creator then
      b.cache.native_keys = entry.api and type(entry.api.keys) == "table" and #entry.api.keys > 0
    end
  end
  Controller.create(b, environments)
end

rex.block_type {
  name = creator .. ".board",
  title = "T3 Thread Board",
  create = create,
  key = function(b, ev)
    if not b.cache.native_keys then Controller.key(b, ev) end
  end,
  methods = {
    refresh = action("Refresh T3", "r"),
    next_environment = action("Next T3 environment", "e"),
    next_project = action("Next project", "tab"),
    previous_project = action("Previous project", "shift+tab"),
    next_status = action("Next status filter", "s"),
    toggle_requests = action("Toggle pending requests", "a"),
    toggle_attention = action("Toggle needs input", "i"),
    select_next = action("Move down", { "down", "j" }),
    select_previous = action("Move up", { "up", "k" }),
    page_up = action("Page up", "pageup"),
    page_down = action("Page down", "pagedown"),
    first = action("Go to first", "home"),
    latest = action("Go to last or follow messages", "end"),
    open_thread = action("Open recent messages", { "enter", "right" }),
    send_message = writable and action("Compose T3 message", "m") or nil,
    interrupt_run = writable and action("Review T3 run interruption", "x") or nil,
    review_approval = writable and action("Review T3 approval", "p") or nil,
    back = action("Go back or clear filters", { "esc", "left" }),
    help = action("Show T3 keys", "?"),
    quit = action("Close T3 board", "q"),
    search = {
      title = "Search T3 threads", keys = "/",
      args = { type = "object", properties = { query = { type = "string" } } },
      run = Controller.search,
    },
    info = Controller.info,
  },
  draw = function(block, frame) view.draw(block.cache, frame) end,
}
