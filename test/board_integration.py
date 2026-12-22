"""Native block test. Requires a Rex CLI with Lua block support, no active app."""
import json
import os
from pathlib import Path
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import subprocess
import sys
from tempfile import TemporaryDirectory
from threading import Thread
import time


ROOT = Path(__file__).resolve().parents[1]
FLAVOR = "io.github.dl-alexandre.t3.board"


def thread(n, project_id, title, status, preview):
    return {
        "id": f"t{n}", "projectId": project_id, "title": title, "status": status,
        "updatedAt": f"2026-12-21T18:{50 - n:02}:10Z", "latestVisibleMessage": {"text": preview},
    }


class T3(BaseHTTPRequestHandler):
    code = 200
    paths = []
    rows = [
        thread(1, "a", "Review the release plan", "waiting", "Which build should we ship?"),
        thread(2, "b", "Index new packages", "running", "Reading package manifests…"),
        thread(3, "a", "Check the build", "failed", "One assertion failed."),
        thread(4, "b", "Write migration notes", "completed", "The migration guide is ready."),
    ]
    rows[0]["pendingRuntimeRequest"] = {"kind": "user_input", "blocking": True}

    def log_message(self, *_):
        pass

    def do_GET(self):
        self.paths.append(self.path)
        if self.headers.get("Authorization") != "Bearer local-test":
            return self.send_error(401)
        if self.headers.get("x-t3-orchestration-protocol") != "2":
            return self.send_error(400)
        if self.code != 200:
            body = {"error": "private failure data"}
        elif self.path == "/api/orchestration/shell":
            body = {"projects": [{"id": "a", "title": "App"}, {"id": "b", "title": "Tools"}],
                    "threads": self.rows}
        elif self.path == "/api/orchestration/threads/t2/bounded":
            body = {"hasMoreHistory": True, "projection": {
                "thread": {"id": "t2"},
                "messages": [
                    {"role": "user", "text": "Index the workspace."},
                    {"role": "assistant", "text": "\n".join(f"Package {i}" for i in range(30))},
                ],
            }}
        else:
            return self.send_error(404)
        data = json.dumps(body).encode()
        self.send_response(self.code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def wait_for(fetch, accept):
    until = time.monotonic() + 5
    while True:
        value = fetch()
        if accept(value):
            return value
        if time.monotonic() > until:
            raise AssertionError(value)
        time.sleep(0.06)


def exercise(rex):
    rex("new", "test", "--shell=none", "--", "/bin/sleep", "90")
    wait_for(lambda: rex("block", "types", "--json"), lambda s: FLAVOR in s)
    opened = json.loads(rex("do", "-s", "test", "t3_board", "--json"))
    block = opened["block_id"]
    assert json.loads(rex("block", "inspect", block, "--json"))["block"]["flavor"] == FLAVOR

    def key(k):
        rex("send-key", "-b", block, k)

    def screen(*words):
        result = wait_for(lambda: rex("capture", "-b", block, "--trim"),
                          lambda s: all(word in s for word in words))
        assert "local-test" not in result and "private failure data" not in result
        if "--show" in sys.argv:
            print(result)
        return result

    def resize(width, height):
        rex("block", "call", "-b", block, "resize", json.dumps({"columns": width, "rows": height}))

    resize(82, 20)
    screen("1 / 4", "Review the release plan", "Which build", "Request")
    key("shift+/")
    screen("Next project", "Requests only")
    key("esc")
    key("a")
    assert "Index new packages" not in screen("1 / 1", "Requests")
    key("esc")
    key("tab")
    assert "Index new packages" not in screen("1 / 2", "App")
    key("esc")
    key("/")
    for k in "index":
        key(k)
    key("enter")
    screen("1 / 1", "Index new packages")
    key("enter")
    screen("Package 29", "Recent messages")
    key("home")
    screen("Index the workspace.", "Earlier history")
    key("esc")
    key("esc")
    screen("2 / 4", "Reading package manifests")
    T3.rows.insert(0, thread(0, "b", "Another thread", "queued", "Ready"))
    if "--poll" in sys.argv:
        time.sleep(15)
    else:
        key("r")
    screen("3 / 5", "Reading package manifests")
    resize(44, 11)
    screen("3 / 5", "Index new packages")
    resize(82, 20)
    T3.code = 503
    key("r")
    screen("Stale", "503", "Index new packages")
    T3.code = 401
    key("r")
    assert "Index new packages" not in screen("401")
    T3.code = 200
    key("r")
    screen("Another thread")
    key("q")
    wait_for(lambda: rex("block", "ls", "-s", "test", "--json"), lambda s: block not in s)
    assert T3.paths.count("/api/orchestration/threads/t2/bounded") == 1


def main():
    with TemporaryDirectory(prefix="t3board-", dir="/tmp") as tmp, ThreadingHTTPServer(("127.0.0.1", 0), T3) as http:
        Thread(target=http.serve_forever, daemon=True).start()
        endpoint = f"unix://{tmp}/rex.sock"
        env = dict(os.environ, T3_HTTP_URL=f"http://127.0.0.1:{http.server_port}",
                   T3_ENVIRONMENT_TOKEN="local-test")
        env.pop("REX_BLOCK", None)
        env.pop("REX_CLIENT", None)

        def rex(*args):
            return subprocess.check_output(["rex", "-S", endpoint, "--autostart=false", *args],
                                           env=env, text=True, timeout=8)

        log = Path(tmp) / "rex.log"
        with log.open("w") as out:
            server = subprocess.Popen(["rex", "server", "run", "--listen", endpoint,
                "--state-dir", tmp, "--restore=false", "--config", str(ROOT / "init.lua")],
                stdout=out, stderr=out, env=env)
            try:
                wait_for(lambda: (Path(tmp) / "rex.sock").exists(), bool)
                exercise(rex)
            finally:
                server.terminate()
                server.wait(timeout=8)
                http.shutdown()
        assert "local-test" not in log.read_text()
    print("Native Rex block tests passed")


if __name__ == "__main__":
    main()
