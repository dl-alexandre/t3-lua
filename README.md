# t3-lua

Pure Lua 5.1 for all 59 environment HTTP routes in
[t3-elixir 0.6.4](https://github.com/dl-alexandre/t3-elixir/tree/v0.6.4/lib/t3/http).
The optional [Rex thread board](#rex-thread-board) uses two read-only HTTP
procedures. The core requires neither Rex nor an MCP or WebSocket session.

- `t3.lua` exports `HTTP` and `json`. `t3/board.lua` projects T3 responses into threads and messages.
- `t3/rex.lua` and `t3/rex/` contain the Rex transport, actions and native block.
- `t3/http.lua` handles requests, auth and responses. `t3/catalog.lua` holds routes and LuaLS signatures.
- `t3/json.lua` preserves nulls and arrays. Use `json.null` and `json.array()` for null and an empty array.

## Try Rex

Run from the checkout with Rex and curl 7.83+ on PATH. On macOS the
bundled CLI lives in `/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/`.
Set `T3_HTTP_URL` to override `http://127.0.0.1:3773`. The smoke test is public.
Projects and the board use `T3_ENVIRONMENT_TOKEN`, a native T3 token with `orchestration:read`.

```sh
rex do ./smoke.lua
rex config check ./init.lua
rex do ./init.lua --action t3_environment_id
rex do ./init.lua --action t3_projects
```

For persistent actions, copy `t3/` and `t3.lua` beside `~/.config/rex/init.lua`.
Set variables in the Rex server's environment and add this to the file.

```lua
require("t3.rex").setup {
  board = true,
  base_url = os.getenv("T3_HTTP_URL"),
  token = os.getenv("T3_ENVIRONMENT_TOKEN"),
}
rex.bind("cmd+shift+e", "t3_environment_id")
rex.bind("cmd+shift+j", "t3_projects")
rex.bind("cmd+shift+b", "t3_board")
```

Run `rex config check` and `rex config reload`. Search the Command Palette for
**Show T3 Environment ID** or **List T3 Projects**, or run `rex do t3_environment_id`
and `rex do t3_projects`. Actions use [rex.exec](https://www.superlogical.com/rex/docs/reference/lua#rexexecargv-opts).
The adapter sends URLs, headers and bodies through curl's stdin. Use another transport for bodies containing NUL.

## Rex thread board

After reloading, press **Cmd+Shift+B**, choose **Open T3 Thread Board** in
the Command Palette, or run `rex do t3_board` in a Rex terminal.

- **Native block** · Tested on [Rex Server 1.1.0-preview.2](https://www.superlogical.com/rex/changelog?platform=server).
  The action opens a window. For a split, run
  `rex block new io.github.dl-alexandre.t3.board`. Check `rex block types` for this
  flavor on the running server. The Lua plugin API is experimental.
- **Rex 1.0.1** · The shortcut and palette open a thread picker followed by
  recent messages. The CLI returns thread summaries. This mode also handles
  custom transports, headers and DPoP. Try it before installing with
  `rex do ./init.lua --action t3_board` on 1.0.1.
- **Opt out** · Omit `board = true` and its keybinding to keep only the original actions.

The native block reads the shell on launch and every 15 seconds while browsing.
It keeps your selection by thread ID and excludes archived and deleted threads.
Enter fetches a bounded snapshot of the selected conversation. Only recent user
and assistant messages appear. No messages, approvals or commands are sent to T3.

| Keys | Action |
| --- | --- |
| ↑ ↓ or j k | Move or scroll |
| Tab / Shift+Tab | Cycle projects |
| / | Search project and thread titles, then Enter to apply |
| a | Toggle threads with pending requests |
| Enter | Open recent messages |
| PgUp / PgDn, Home / End | Page through the view, jump to first or last |
| Esc | Go back, cancel search or clear filters |
| r | Refresh the current view |
| ? / q | Show key help or close the block |

The plugin runs on the Rex server. Its process receives the origin and token
through its environment. Keep tokens out of block options and source files.
The block holds rows and messages in memory. Transient failures mark the last
snapshot stale. A 401 or 403 clears it and pauses polling. Update the token in
the server's environment and reload the configuration to resume.

## Rex event scripts

[Rex events](https://www.superlogical.com/rex/docs/automate/lua-events) require a
separate `rex do` script. This example uses `rex.exec.start` and one-shot timers
to read the descriptor without blocking the event loop. It skips overlapping reads.

```lua
local adapter = require("t3.rex")
local client = assert(adapter.new { base_url = os.getenv("T3_HTTP_URL") })
adapter.on("terminal.pwd_changed", client, "metadata_descriptor", {}, function(res, err)
  if err then print(err.message) else print(res.body.environmentId) end
end)
```

## Standalone

Run `lua5.1 examples/standalone.lua` with LuaSocket for a [loopback HTTP example](examples/standalone.lua).
With your own transport, call a named procedure or use the generic API.

```lua
local HTTP = require("t3.http")
local client, err = HTTP.new {
  base_url = "http://127.0.0.1:3773", transport = transport,
  token = os.getenv("T3_ENVIRONMENT_TOKEN"),
}
if not client then error(err.message) end
local page, failure = HTTP.Orchestration.thread_history_page(client, thread_id, {
  query = { cursor = cursor },
})
-- Equivalent to client:call("orchestration_thread_history_page",
--   { params = { threadId = thread_id }, query = { cursor = cursor } })
if not page then error(failure.message) end
return page.body
```

### Transport contract

`transport(request)` receives `method`, absolute `url`, lowercase `headers`,
optional encoded `body`, `timeout` in milliseconds and `max_body_bytes`.
Honor both limits, verify TLS and disable redirects and retries. Use HTTPS or
loopback HTTP. Auth defaults to Bearer. DPoP requires `auth_scheme = "DPoP"`
and a per-request `dpop` proof header.

Return `{ status = 200, headers = { ["content-type"] = "application/json" }, body = bytes }`
for any HTTP status, `nil, reason` for transport failures or `{ too_large = true }`
on early cutoff. If your transport yields to its host, pass `transport_yields = true`
to `HTTP.new` and return errors explicitly. Lua 5.1 cannot yield inside `pcall`.
For async I/O use `client:prepare(id, opts)` and
`HTTP.finish(request, raw, reason)`. Custom event transports pass a sixth
argument to `adapter.on`, a function `start(request, done)` calling `done(response, err)` after normalization.

Success preserves status and headers and decodes JSON and +json bodies.
Use `decode = "binary"` or `"json"` to override. Failures return `nil, err` with
`kind`, `message`, optional `code` and `details`. For HTTP errors, `code` is the status
and `details` is the response. Keep request data, headers and error details private.

### Add a procedure

Try `client:request("GET", path, opts)`. Add a row and LuaLS field to
`t3/catalog.lua`. For example, `{ "projects", "snapshot", "GET", "/api/projects", "none" }`
creates `HTTP.Projects.snapshot(client)` and `client:call("projects_snapshot")`.
Each `:name` adds a positional string before options. Use `json`, `form` or
`body` as declared. Keep wire keys unchanged. T3 validates payload fields.
Register new groups in `t3/http.lua`.

## Tests

Run `lua5.1 test/run.lua` for offline tests and `python3 test/integration.py` for
Rex and curl against a temporary loopback fixture. Set `LUA=lua5.1` to include LuaSocket.
With the preview CLI on PATH, `python3 test/board_integration.py --show` starts
a temporary isolated Rex server and prints actual block captures. Add `--poll`
to exercise automatic refresh. This test leaves your sessions and config untouched.
