"""Exercise the installed Rex CLI against an ephemeral T3 fixture. No config reload."""
import json
import os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from subprocess import run
from threading import Thread


class Fixture(BaseHTTPRequestHandler):
    def reply(self, data, status=200):
        payload = json.dumps(data).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def do_GET(self):
        if self.path == "/.well-known/t3/environment":
            self.reply({"environmentId": "env-1"})
        elif self.path == "/api/orchestration/shell":
            if self.headers.get("x-t3-orchestration-protocol") != "2":
                return self.reply({}, 400)
            self.reply({"projects": [{"id": "p1", "title": "Notes"}], "threads": [
                {"id": "t1", "projectId": "p1", "title": "Outline", "status": "running"}]})
        elif self.path == "/api/projects":
            if self.headers.get("Authorization") != "Bearer fixture":
                return self.reply({"error": "private error"}, 401)
            self.reply({"projects": [{"id": "p1", "title": "Notes", "scripts": ["private"]}]})
        elif self.path == "/redirect":
            self.send_response(302)
            self.send_header("Location", "/.well-known/t3/environment")
            self.end_headers()
        else:
            self.reply({}, 404)

    def do_POST(self):
        body = self.rfile.read(int(self.headers["Content-Length"]))
        self.reply({"path": self.path, "body": json.loads(body)})


def main():
    root = Path(__file__).resolve().parents[1]
    with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
        Thread(target=server.serve_forever, daemon=True).start()
        url = f"http://127.0.0.1:{server.server_port}"
        env = dict(os.environ, T3_HTTP_URL=url, T3_ENVIRONMENT_TOKEN="fixture")

        def rex(*args, success=True):
            p = run(["rex", *args], cwd=root, env=env, text=True, capture_output=True, timeout=10)
            assert (p.returncode == 0) == success, (p.stdout, p.stderr)
            return p.stdout if success else p.stderr

        report = json.loads(rex("config", "check", "./init.lua", "--json"))
        assert report["bindings"] == 3 and not report["diagnostics"]
        assert "t3_board" in {action["name"] for action in report["actions"]}
        assert json.loads(rex("do", "./smoke.lua")) == {"ok": True, "environmentId": "env-1"}
        action = ("do", "./init.lua", "--action")
        assert json.loads(rex(*action, "t3_environment_id")) == "env-1"
        assert json.loads(rex(*action, "t3_projects")) == {
            "count": 1, "projects": [{"id": "p1", "title": "Notes"}]
        }
        assert json.loads(rex(*action, "t3_status"))["Running"] == 1
        assert json.loads(rex(*action, "t3_attention"))["count"] == 0
        if not report.get("plugins"):
            assert json.loads(rex(*action, "t3_board")) == {
                "count": 1, "threads": [{"id": "t1", "title": "Outline", "subtitle": "Notes", "detail": "Running"}]
            }
        del env["T3_ENVIRONMENT_TOKEN"]
        message = rex(*action, "t3_projects", success=False)
        assert "T3 HTTP 401" in message and "private error" not in message

        script = "package.path = " + json.dumps(str(root / "?.lua")) + "\n" + r'''
          local adapter = require("t3.rex")
          local http = assert(adapter.new { base_url = os.getenv("T3_HTTP_URL") })
          local _, redirect = http:request("GET", "/redirect")
          assert(redirect.kind == "http" and redirect.code == 302)
          local _, limit = http:call("metadata_descriptor", { max_body_bytes = 5 })
          assert(limit.kind == "protocol")
          local title = 'quoted "title" \n \\ @file 🌍'
          local request = assert(http:prepare("projects_mutate", { json = { title = title } }))
          adapter.start(request, function(result, err)
            assert(result, err and err.message)
            assert(result.body.path == "/api/projects/mutate" and result.body.body.title == title)
            print("async ok")
          end)
        '''
        assert "async ok" in rex("do", "-e", script, "--for", "5s", "--fail-fast")
        if os.getenv("LUA"):
            result = run([env["LUA"], "examples/standalone.lua"], check=True, cwd=root,
                         env=env, capture_output=True, text=True, timeout=10)
            assert result.stdout.strip() == "env-1"
        server.shutdown()
    print("Integration tests passed")


if __name__ == "__main__":
    main()
