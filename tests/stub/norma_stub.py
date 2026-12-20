#!/usr/bin/env python3
"""A stub of the Norma hook endpoint (technical spec section 5) and of the Keycloak device and token endpoints.

Only the Python 3 standard library is used. Start it with: norma_stub.py [port]  (0 = a free port).
The first line on stdout is the port. /_stub/* paths control and read the stub.
"""
import base64
import json
import os
import socketserver
import sys
import threading
import time
import urllib.parse
from email.parser import BytesParser
from email.policy import HTTP
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MARKER = b"NORMA_TEST_SECRET"
SAMPLES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "contract", "status-response-samples")
LOCK = threading.RLock()
STATE = {}


def reset():
    STATE.clear()
    STATE.update(
        log=[], approved=False, counter=0, valid_refresh=None, valid_access=set(), device_polls=0,
        config={"mode": "ok", "when_unchecked": "allow", "expires_in": 300, "delay": 50},
    )


def status_sample(remote_url):
    """The status answer recorded from the server (QSA-2918), byte for byte: linked for acme/demo, else not in Norma."""
    name = "no-remote" if not remote_url else "linked" if remote_url.rstrip("/").endswith(("acme/demo", "acme/demo.git")) else "not-in-norma"
    with open(os.path.join(SAMPLES, name + ".json"), "rb") as handle:
        return handle.read()


def parse_multipart(content_type, body):
    message = BytesParser(policy=HTTP).parsebytes(b"Content-Type: " + content_type.encode() + b"\r\n\r\n" + body)
    parts = []
    for part in message.iter_parts():
        parts.append({"name": part.get_param("name", header="content-disposition"), "filename": part.get_filename(), "bytes": part.get_payload(decode=True) or b""})
    return parts


def group_files(parts):
    files, current = [], None
    for part in parts:
        if part["name"] == "index":
            current = {}
            files.append(current)
        elif current is not None and part["name"] in ("path", "new", "base"):
            current[part["name"]] = part["bytes"]
    return files


def decide(event, files):
    for item in files:
        new, base = item.get("new", b""), item.get("base", b"")
        if MARKER in new and MARKER not in base:
            path = item.get("path", b"").decode("utf-8", "replace")
            if event == "before-commit":
                return {"permissionDecision": "deny", "permissionDecisionReason": "Norma found a hardcoded secret in " + path + "."}
            return {"decision": "block", "reason": "Norma found a hardcoded secret in " + path + ". Remove it."}
    return {}


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def send(self, status, body, content_type="application/json", headers=None):
        data = body if isinstance(body, bytes) else body.encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        for key, value in (headers or {}).items():
            self.send_header(key, value)
        self.end_headers()
        self.wfile.write(data)

    def read_body(self):
        return self.rfile.read(int(self.headers.get("Content-Length") or 0))

    def do_GET(self):
        if self.path == "/_stub/log":
            with LOCK:
                self.send(200, json.dumps(STATE["log"]))
        elif self.path.split("?")[0] == "/api/v1/plugin/copilot/status":
            self.status()
        else:
            self.send(404, "{}")

    def accepts(self, token):
        """A token the stub issued, or any non-empty token when the config has accept_any_token (a real Keycloak issued it)."""
        with LOCK:
            return token in STATE["valid_access"] or bool(token and STATE["config"].get("accept_any_token"))

    def status(self):
        token = (self.headers.get("Authorization") or "").replace("Bearer ", "")
        valid = self.accepts(token)
        remote_url = urllib.parse.parse_qs(urllib.parse.urlparse(self.path).query).get("remote_url", [""])[0]
        self.record("status", token=token, remote_url=remote_url)
        if self.status_failure():
            return
        if not valid:
            return self.send(401, '{"detail":"unauthorized"}')
        self.send(200, status_sample(remote_url))

    def status_failure(self):
        """Answers the failure of the config status_mode (500, 503, 429, 403html, slow) and says whether it did."""
        mode = STATE["config"].get("status_mode")
        if mode == "500":
            self.send(500, "boom")
        elif mode == "503":
            self.send(503, '{"detail":"Norma is not available"}')
        elif mode == "429":
            self.send(429, '{"detail":"too many calls"}', headers={"Retry-After": "30"})
        elif mode == "403html":
            self.send(403, "<html><body>403 Forbidden</body></html>", "text/html")
        elif mode == "slow":
            time.sleep(STATE["config"].get("status_delay", 12))
            self.send(200, status_sample(""))
        else:
            return False
        return True

    def do_POST(self):
        body = self.read_body()
        path = self.path.split("?")[0]
        if path.startswith("/_stub/"):
            return self.control(path, body)
        if path.endswith("/protocol/openid-connect/auth/device"):
            return self.device(body)
        if path.endswith("/protocol/openid-connect/token"):
            return self.token(body)
        if "/api/v1/plugin/copilot/hooks/" in path:
            return self.hook(path.rsplit("/", 1)[1], body)
        self.send(404, "{}")

    def control(self, path, body):
        with LOCK:
            if path == "/_stub/approve":
                STATE["approved"] = True
            elif path == "/_stub/config":
                STATE["config"].update(json.loads(body or b"{}"))
            elif path == "/_stub/reset":
                reset()
        self.send(200, "{}")

    def record(self, kind, **fields):
        with LOCK:
            STATE["log"].append({"kind": kind, "time": time.time(), **fields})

    def device(self, body):
        self.record("device", form=body.decode())
        port = self.server.server_address[1]
        base = "http://127.0.0.1:%d/realms/test" % port
        answer = {"device_code": "dev-code-1", "user_code": "ABCD-EFGH", "verification_uri": base + "/device",
                  "verification_uri_complete": base + "/device?user_code=ABCD-EFGH", "expires_in": 600, "interval": 1}
        with LOCK:
            if STATE["config"].get("no_complete"):
                del answer["verification_uri_complete"]
        self.send(200, json.dumps(answer))

    def token(self, body):
        form = dict(item.split("=", 1) for item in body.decode().split("&") if "=" in item)
        self.record("token", grant=form.get("grant_type", ""), form_keys=sorted(form))
        with LOCK:
            delay = STATE["config"].get("token_delay", 0)
        if delay and not form.get("grant_type", "").endswith("device_code"):
            time.sleep(delay)
        if form.get("grant_type", "").endswith("device_code"):
            return self.device_token()
        return self.refresh_token(form.get("refresh_token", ""))

    def issue(self):
        STATE["counter"] += 1
        access, refresh = "access-%d" % STATE["counter"], "refresh-%d" % STATE["counter"]
        STATE["valid_access"].add(access)
        STATE["valid_refresh"] = refresh
        return {"access_token": access, "refresh_token": refresh, "expires_in": STATE["config"]["expires_in"], "token_type": "Bearer"}

    def device_token(self):
        with LOCK:
            if not STATE["approved"]:
                return self.send(400, '{"error":"authorization_pending"}')
            self.send(200, json.dumps(self.issue()))

    def refresh_token(self, presented):
        with LOCK:
            if presented != STATE["valid_refresh"]:
                STATE["valid_refresh"] = None
                self.record("refresh_result", result="invalid_grant")
                return self.send(400, '{"error":"invalid_grant"}')
            self.record("refresh_result", result="ok")
            self.send(200, json.dumps(self.issue()))

    def hook(self, event, body):
        token = (self.headers.get("Authorization") or "").replace("Bearer ", "")
        parts = parse_multipart(self.headers.get("Content-Type", ""), body)
        fields = [(p["name"], p["bytes"].decode("utf-8", "replace")) for p in parts if p["filename"] is None]
        files = group_files(parts)
        self.record("hook", event=event, token=token, fields=fields, files=[{k: base64.b64encode(v).decode() for k, v in f.items()} for f in files],
                    parts=[{"name": p["name"], "filename": p["filename"]} for p in parts],
                    content_type=self.headers.get("Content-Type", ""), raw=base64.b64encode(body).decode())
        with LOCK:
            config = dict(STATE["config"])
        valid = self.accepts(token)
        self.answer(event, config, valid, files)

    def answer(self, event, config, valid, files):
        mode = config["mode"]
        if mode == "401" or not valid:
            return self.send(401, '{"detail":"unauthorized"}')
        if mode == "slow":
            time.sleep(config["delay"])
        if mode == "500":
            return self.send(500, "boom")
        if mode == "html":
            return self.send(200, "<html>login</html>", "text/html")
        headers = {} if mode == "noheader" else {"X-Norma-When-Unchecked": config["when_unchecked"]}
        progress = {"type": "progress", "message": "Norma: Norma is not available. 1 file is not checked."}
        answers = [progress, {}] if mode == "unchecked" else [decide(event, files)]
        self.send(200, "\n".join(json.dumps(answer) for answer in answers) + "\n", "application/x-ndjson", headers)


class QuietServer(ThreadingHTTPServer):
    daemon_threads = True

    def server_bind(self):
        # HTTPServer.server_bind calls socket.getfqdn, a reverse lookup that takes seconds on the macOS runners.
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address[0], self.server_address[1]

    def handle_error(self, request, client_address):
        pass


def main():
    reset()
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 0
    server = QuietServer(("127.0.0.1", port), Handler)
    print(server.server_address[1], flush=True)
    server.serve_forever()


if __name__ == "__main__":
    main()
