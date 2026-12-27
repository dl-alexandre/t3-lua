# t3-lua 0.3.0

Pure Lua 5.1 for all 74 [T3 Code 0.1.18 environment HTTP routes](https://github.com/pingdotgg/t3code/blob/v0.1.18/packages/contracts/src/environmentHttp.ts).
The [Rex thread board](#rex-thread-board) is read-only by default. Enable
[thread commands](#thread-commands) per environment to send a message,
interrupt a run or review an approval. The Lua client also works without Rex.

- `t3.lua` exports `VERSION`, `HTTP`, `RPC`, `Thread` and `json`. `t3/board.lua` projects threads, messages and approval details.
- `t3/rpc.lua` implements [native T3 commands](https://github.com/pingdotgg/t3code/blob/v0.1.18/packages/contracts/src/orchestrationV2.ts) with a pluggable transport.
- `t3/thread.lua` exposes `Thread.status(shell_row)`. Missing lifecycle flags are `nil`. Compare explicitly with `true` and `false`.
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
rex do ./init.lua --action t3_status
rex do ./init.lua --action t3_attention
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

- **Native block** · Use [Rex Server 1.1.0-preview.4](https://www.superlogical.com/rex/changelog?platform=server)
  for rebindable actions and saved preferences.
  The action opens a window. For a split, run
  `rex block new io.github.dl-alexandre.t3.board`. Check `rex block types` for this
  flavor on the running server. The Lua plugin API is experimental.
- **Rex 1.0.1** · The shortcut and palette open a thread picker followed by
  recent messages. The CLI returns thread summaries. This mode also handles
  custom transports, headers and DPoP. Try it before installing with
  `rex do ./init.lua --action t3_board` on 1.0.1.
- **Opt out** · Omit `board = true` and its keybinding to keep only the original actions.

On either version, **Filter T3 Threads by Status** opens a picker and
**Show T3 Threads Needing Input** lists blocking questions and approvals.
From the CLI, `rex do t3_status` returns counts and `rex do t3_attention` returns
matching summaries for the default environment.

The block refreshes the thread list every 15 seconds, excludes archived and
deleted threads, and keeps the selected ID. The totals cover the whole environment
even when you filter the list. A completed run held open by a subagent or awaited
task appears as **Background**. **Done** requires confirmed settlement and no
completion hold. **Run ended** means the run completed without that confirmation.
Agent and task counts can overlap. The attention queue excludes nonblocking questions.

Enter opens recent user and assistant messages. The block refreshes this bounded
snapshot every five seconds at the bottom. Scroll up to pause and press End to
follow again. Browsing, searching and polling only read from T3.

| Keys | Action |
| --- | --- |
| ↑ ↓ or j k | Move or scroll |
| Tab / Shift+Tab | Cycle projects |
| e | Switch to the next configured environment |
| s | Cycle All, Running, Waiting, Failed and Completed |
| i | Toggle the attention queue |
| / | Search project and thread titles, then Enter to apply |
| a | Toggle threads with pending requests |
| Enter | Open recent messages |
| PgUp / PgDn, Home / End | Page through the view, jump to first or last |
| Esc | Go back, cancel search or clear filters |
| r | Refresh the current view |
| ? / q | Show key help or close the block |

Rex saves the active environment name, project and thread IDs, open view,
filters and applied search text per block. It restores a conversation only if
the same thread still matches. Keep sensitive text out of searches. Messages,
rows and credentials stay out of saved state. Transient failures mark cached
data stale. A 401 or 403 clears both views and pauses polling even if the error
body is malformed. Update the server's credentials and reload the configuration.

### Thread commands

To enable writes for the default environment, add `writes = true` alongside
`board = true` in `setup`. Set `writes = true` separately on each additional
environment that should allow writes. Existing configurations stay read-only.
The Rex adapter needs a native Bearer token with `orchestration:read` and
`orchestration:operate`, plus [Node.js 22.4+](https://nodejs.org/api/globals.html#class-websocket)
on the Rex server's PATH for the WebSocket connection. No npm packages are required.
HTTP reads still need only curl.

| Block key | Palette action | What happens |
| --- | --- | --- |
| `m` | Send T3 Message (`t3_send`) | Compose one line. Type `send` to start a turn or `queue` to follow the active run. |
| `x` | Interrupt T3 Run (`t3_interrupt`) | Review the active run ID and type `interrupt` to request cancellation of that run. |
| `p` | Review T3 Approval (`t3_approval`) | Read the pending permission request and type an offered one-time decision, `accept` or `decline`. |

Interrupting a run leaves queued work eligible to start. Rex sends messages
with the server source and respects an existing queue hold. Use T3 to stop
the entire thread or resume a held queue.

In the native block, scroll through the review, press Enter at the bottom and
type the confirmation. Esc cancels. In the palette, choose **Continue to
confirmation** after reviewing the details. Bind an action with
`rex.bind("cmd+shift+m", "t3_send")`. The palette actions require interactive
input. Use the Lua RPC client for programmatic commands.

The board checks the selected thread, run and approval again before submitting.
If they changed, refresh the list and review the new target. Questions,
user-only cards, project or session grants, special overrides, push hooks and
requests without a matching live approval card must be handled in T3.
Drafts, approvals and tickets stay out of saved preferences. The adapter
obtains a fresh RPC ticket for each command and passes it and the payload
through stdin. A sequence receipt confirms acceptance. Follow the thread to
see the result. If the outcome is unknown, inspect the thread before any retry.

### Environments and automation

For more than one server, add the following fields inside `setup { ... }`.
Each additional environment requires its own name and origin. Supply credentials
separately for each. The picker asks which environment to open. The native
block clears the old view before switching and ignores late replies.

```lua
name = "Local",
environments = {
  { name = "Lab", base_url = os.getenv("T3_LAB_URL"), token = os.getenv("T3_LAB_TOKEN") },
},
```

The plugin receives this configuration through its process environment.
Keep tokens out of source files, block options and action arguments.
The help panel lists default keys. To replace a default in preview.4, add
these lines after setup in `init.lua`.

```lua
rex.unbind("i", "io.github.dl-alexandre.t3.toggle_attention")
rex.bind("z", "io.github.dl-alexandre.t3.toggle_attention")
```

Use `rex block inspect "$BLOCK" --json` to see the available methods and keys.

```sh
rex block call -b "$BLOCK" info
rex block call -b "$BLOCK" search '{"query":"release"}'
rex block call -b "$BLOCK" next_status
rex block call -b "$BLOCK" open_thread
rex block call -b "$BLOCK" refresh
```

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

### Native RPC transport

The helpers mirror [T3.RPC.Thread](https://github.com/dl-alexandre/t3-elixir/blob/v0.6.4/lib/t3/rpc/thread.ex).
Supply an authenticated `transport(request)` that sends one Effect RPC
`Request` table and returns its decoded `Exit` table with matching `requestId`.
Use `transport_yields = true` for a yielding transport. The Rex implementation
in `t3/rex/rpc.lua` connects to `/ws` with protocol 2 and an RPC-bound ticket.

```lua
local RPC = require("t3.rpc")
local rpc = assert(RPC.new { transport = rpc_transport })
local receipt, err = RPC.Thread.dispatch(rpc, thread_id, text, {
  command_id = command_id, message_id = message_id,
  mode = "start_immediately", created_by = "user", creation_source = "server",
})
-- Other operations, each with a distinct command ID
-- RPC.Thread.interrupt(rpc, thread_id, run_id, { command_id = stop_id })
-- RPC.Thread.respond(rpc, thread_id, request_id, "decline", { command_id = decision_id })
```

Choose stable, unique IDs before a write. Other dispatch modes include
`queue_after_active`, `defer_start`, `steer_active` and `restart_active`. The last
two require `target_run_id`. The low-level helpers act on the supplied IDs
without interactive prompts. Verify the request and decision in your own UI.
Return `nil, { kind = "transport", code = "not_sent", message = ... }` only when
the command definitely did not leave the client. A lost or malformed receipt
returns `nil, err` with `err.code == "outcome_unknown"`. No automatic retries.

### HTTP transport contract

`transport(request)` receives `method`, absolute `url`, lowercase `headers`,
optional encoded `body`, `timeout` in milliseconds and `max_body_bytes`.
Honor both limits, verify TLS and disable redirects and retries. Use HTTPS or
loopback HTTP. Auth defaults to Bearer. DPoP requires `auth_scheme = "DPoP"`
and a per-request `dpop` proof header.

Return `{ status = 200, headers = { ["content-type"] = "application/json" }, body = bytes }`
for any HTTP status, `nil, reason` for transport failures or `{ too_large = true }`
on early cutoff. Include `status` on cutoff when known so the board can handle
denials. If your transport yields to its host, pass `transport_yields = true`
to `HTTP.new` and return errors explicitly. Lua 5.1 cannot yield inside `pcall`.
For async I/O use `client:prepare(id, opts)` and
`HTTP.finish(request, raw, reason)`. Custom event transports pass a sixth
argument to `adapter.on`, a function `start(request, done)` calling `done(response, err)` after normalization.

Success preserves status and headers and decodes JSON and +json bodies.
Use `decode = "binary"` or `"json"` to override. Binary responses, including
`HTTP.Voice.start_synthesis`, are buffered up to the byte limit. Failures return `nil, err` with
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

Run `lua5.1 test/run.lua` and `luajit test/run.lua` for offline tests.
`python3 test/contract.py` compares the catalog with the pinned upstream release.
Pass a local T3 Code source checkout as its first argument for offline use.
With a Rex server running, use `python3 test/integration.py` to exercise Rex and
curl against a temporary loopback fixture. Set `LUA=lua5.1` to include LuaSocket.
With the preview CLI on PATH, `python3 test/board_integration.py --show` starts
a temporary isolated Rex server and prints actual block captures. Add `--poll --native-keys`
to require preview.4 key support and exercise live refresh. Add `--writes` to
exercise the confirmation flows against a disposable loopback WebSocket server.
The tests use synthetic credentials and their own sessions and config.
