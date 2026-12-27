"""One-command loopback WebSocket fixture for the Rex integration test."""
import base64
import hashlib
import json
from http.server import BaseHTTPRequestHandler
from urllib.parse import parse_qs, urlsplit


class RPCFixture(BaseHTTPRequestHandler):
    commands = []
    tickets = []
    drop_reply = False

    def do_POST(self):
        if self.path != "/api/auth/websocket-ticket/rpc" or self.headers.get("Authorization") != self.server.expected:
            return self.send_error(403)
        ticket = f"fixture+/{len(self.tickets)}="
        self.tickets.append(ticket)
        data = json.dumps({"ticket": ticket}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def websocket(self):
        assert urlsplit(self.path).path == "/ws"
        assert parse_qs(urlsplit(self.path).query) == {
            "wsTicket": [self.tickets[-1]], "orchestrationProtocol": ["2"],
        }
        assert "Authorization" not in self.headers
        nonce = self.headers["Sec-WebSocket-Key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        accept = base64.b64encode(hashlib.sha1(nonce.encode()).digest()).decode()
        self.wfile.write(("HTTP/1.1 101 Switching Protocols\r\nUpgrade: WebSocket\r\n"
                           f"Connection: Upgrade\r\nSec-WebSocket-Accept: {accept}\r\n\r\n").encode())
        self.connection.settimeout(5)
        self.close_connection = True
        opcode, size = self.rfile.read(2)
        assert opcode == 0x81 and size & 128
        size &= 127
        if size == 126:
            size = int.from_bytes(self.rfile.read(2), "big")
        assert 0 < size < 8192 and size != 127
        mask = self.rfile.read(4)
        frame = json.loads(bytes(b ^ mask[i % 4] for i, b in enumerate(self.rfile.read(size))))
        assert frame["_tag"] == "Request" and frame["tag"] == "orchestration.dispatchCommand"
        assert frame["headers"] == [] and isinstance(frame["id"], str)
        self.commands.append(frame["payload"])
        if self.drop_reply:
            return
        reply = [{"_tag": "Exit", "requestId": frame["id"], "exit": {
            "_tag": "Success", "value": {"sequence": len(self.commands)},
        }}]
        data = json.dumps(reply).encode()
        assert len(data) < 126
        self.wfile.write(bytes([0x81, len(data)]) + data)


def exercise_writes(fixture, screen, key, info):
    def type_line(value):
        for letter in value:
            key(letter)
        key("enter")

    def confirm(word, sequence):
        key("enter")
        type_line(word)
        screen(f"Command accepted · sequence {sequence}")
        assert not info()["reviewing"]
        assert len(fixture.commands) == sequence
        return fixture.commands[-1]

    assert info()["writable"]
    key("e")
    screen("Remote", "1 / 4")
    assert not info()["writable"]
    key("x")
    assert not info()["reviewing"]
    key("e")
    screen("Default", "1 / 4")
    key("end")
    key("m")
    type_line("hello")
    screen("Send message", "hello")
    assert "hello" not in json.dumps(info())
    key("esc")
    assert not fixture.commands and not fixture.tickets
    key("m")
    type_line("hello")
    screen("Send message", "hello")
    sent = confirm("send", 1)
    assert sent["threadId"] == "t4" and sent["type"] == "message.dispatch" and sent["text"] == "hello"
    assert sent["dispatchMode"] == {"type": "start_immediately"} and sent["attachments"] == []
    key("home")
    key("down")
    screen("2 / 4")
    key("m")
    type_line("next")
    screen("Queue message", "next")
    queued = confirm("queue", 2)
    assert queued["threadId"] == "t2" and queued["dispatchMode"] == {"type": "queue_after_active"}
    screen("2 / 4")
    key("enter")
    screen("Recent messages", "Package 29")
    key("x")
    screen("Interrupt run", "run-a", "Queued work may still start.")
    fixture.rows[1]["activeRunId"] = "run-b"
    key("enter")
    type_line("interrupt")
    screen("Thread changed")
    assert len(fixture.commands) == 2
    # The open conversation still has the original list row. A fresh review
    # must show the new run without requiring a trip back to the list.
    key("x")
    screen("Interrupt run", "run-b")
    stopped = confirm("interrupt", 3)
    assert stopped["type"] == "run.interrupt" and stopped["runId"] == "run-b"
    assert not stopped.get("holdQueue")
    screen("Recent messages", "Package 29")
    key("esc")
    screen("2 / 4")
    fixture.rows[1]["pendingRuntimeRequest"] = {"id": "req", "kind": "command", "blocking": True}
    key("r")
    screen("2 / 4", "Input needed")
    key("p")
    screen("Review approval", "Run fixture command?")
    accepted = confirm("accept", 4)
    assert accepted["type"] == "runtime-request.respond" and accepted["requestId"] == "req"
    assert accepted["decision"] == "accept"
    # Simulate a second pending request, then lose the response after dispatch.
    fixture.rows[1]["pendingRuntimeRequest"]["id"] = "req2"
    key("r")
    screen("2 / 4")
    key("p")
    screen("Review approval", "req2")
    fixture.drop_reply = True
    key("enter")
    type_line("decline")
    screen("Outcome unknown")
    assert fixture.commands[-1]["decision"] == "decline"
    assert fixture.commands[-1]["requestId"] == "req2"
    assert len(fixture.tickets) == len(fixture.commands) == len({c["commandId"] for c in fixture.commands}) == 5
    assert sent["messageId"] != queued["messageId"]
    del fixture.rows[1]["pendingRuntimeRequest"]
    key("home")
    key("r")
    screen("1 / 4")
