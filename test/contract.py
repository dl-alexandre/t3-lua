"""Compare the Lua client's wire contract with a pinned T3 Code release."""
import os
from pathlib import Path
import re
import subprocess
import sys
from urllib.request import urlopen

VERSION = "v0.1.18"
ROOT = Path(__file__).resolve().parents[1]


def source(name):
    path = f"packages/contracts/src/{name}.ts"
    if len(sys.argv) > 1:
        return (Path(sys.argv[1]) / path).read_text()
    with urlopen(f"https://raw.githubusercontent.com/pingdotgg/t3code/{VERSION}/{path}",
                 timeout=30) as response:
        return response.read().decode()


def upstream():
    text = source("environmentHttp") + "\n" + source("environmentConnectHttp")
    version = re.search(r'ORCHESTRATION_PROTOCOL_VERSION_TEXT = "(\d+)"', source("environment"))[1]
    webhook = re.search(r'const WEBHOOK_PATH = "([^"]+)"', text)[1]
    # Isolate each endpoint's options before looking for a payload or protocol header.
    parts = text.split("HttpApiEndpoint.")[1:]
    for part in parts:
        match = re.match(r'(\w+)\(\s*"[^"]+",\s*("[^"]+"|WEBHOOK_PATH)', part)
        if not match:
            raise ValueError(f"unrecognized endpoint declaration: {part[:60]}")
        method, path = match.groups()
        path = path.strip('"')
        if path == "WEBHOOK_PATH":
            path, encoding = webhook, "raw"
        elif path in ("/oauth/token", "/oauth/mcp/token"):
            encoding = "form"
        elif "payload: Schema.Uint8Array" in part:
            encoding = "body"
        else:
            encoding = "json" if "payload:" in part else "none"
        protocol = version if "headers: OrchestrationProtocolHeaders" in part else "-"
        yield " ".join([method.upper(), path, encoding, protocol])


def local():
    script = """
      local http = require("t3.http")
      local client = assert(http.new { base_url = "https://example.test", transport = function() end })
      for _, route in ipairs(http.endpoints()) do
        local params = {}
        for _, key in ipairs(route.path_params) do params[key] = key end
        local req = assert(client:prepare(route.id, { params = params }))
        print(table.concat({req.method, route.path, route.encoding,
          req.headers["x-t3-orchestration-protocol"] or "-"}, " "))
      end
    """
    return subprocess.check_output([os.getenv("LUA", "lua5.1"), "-e", script],
                                   text=True, cwd=ROOT).splitlines()


expected, actual = sorted(upstream()), sorted(local())
if not expected or actual != expected:
    sys.exit(f"Missing: {sorted(set(expected) - set(actual))}\n"
             f"Unexpected: {sorted(set(actual) - set(expected))}\n"
             f"Counts: {len(expected)} upstream, {len(actual)} local")
print(f"Matched {len(actual)} routes against T3 Code {VERSION}")
