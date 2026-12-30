"""Sits between the app and a throwaway Spoonjoy server on the same runner, and holds answers back on request.

The UI test steers it over /__ctl/<command>. Nothing it prints or saves holds a token or a password.
"""
import datetime
import http.client
import json
import os
import re
import socketserver
import stat
import subprocess
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

BACKEND_PORT = 8082
ORIGIN = "http://localhost:8080"
OUT = os.environ["OUT"]
UDID = os.environ.get("UDID", "")
MAC = os.environ.get("MAC_STATE")  # the Mac app's folder; unset on the simulator
ACCOUNTS = json.load(open(os.environ["ACCOUNTS"]))["accounts"]
QUIET = re.compile(r"^/(__ctl|oauth|api/v1/auth|api/v1/native|api/v1/health|health)")
HOP = {"connection", "transfer-encoding", "content-length", "keep-alive", "content-encoding"}

cond = threading.Condition()
S = {}
pipe = {}
log_lock = threading.Lock()


def reset():
    S.update(armed=False, k=0, count=0, held=[], open_sync=True, hold_revoke=False, revoke_waiting=False,
             open_revoke=True, revokes=0, fail_sync=0, failed=0, last_answer=0.0, paths=[], sync_delay=0.0,
             revoke_delay=0.0)


reset()


def log(text):
    line = f"{datetime.datetime.now().strftime('%H:%M:%S.%f')[:-3]} {text}"
    with log_lock:
        with open(os.path.join(OUT, "timeline.txt"), "a") as f:
            f.write(line + "\n")


def backend(method, path, headers, body):
    c = http.client.HTTPConnection("127.0.0.1", BACKEND_PORT, timeout=60)
    c.request(method, path, body=body, headers=headers)
    r = c.getresponse()
    data = r.read()
    out = [(k, v) for k, v in r.getheaders() if k.lower() not in HOP]
    c.close()
    return r.status, out, data


def session_path():
    if MAC:
        os.makedirs(MAC, exist_ok=True)
        return os.path.join(MAC, "debug-auth-session.json")
    base = subprocess.check_output(
        ["xcrun", "simctl", "get_app_container", UDID, "app.spoonjoy", "data"], text=True).strip()
    for root, _, files in os.walk(base):
        if "debug-auth-session.json" in files:
            return os.path.join(root, "debug-auth-session.json")
    for root, _, files in os.walk(base):
        if "native-durable-cache.json" in files:
            return os.path.join(root, "debug-auth-session.json")
    return None


def read_session():
    p = session_path()
    if not p or not os.path.exists(p):
        return {"file": False, "session": False, "linked": False}
    if stat.S_ISFIFO(os.stat(p).st_mode):
        return {"file": True, "session": "pipe", "linked": False}
    raw = open(p).read()
    s = (json.loads(raw) if raw else {}).get("session")
    return {"file": True, "session": bool(s), "linked": bool(s and s.get("accountID"))}


def token(i):
    a = ACCOUNTS[i]
    st, _, data = backend("POST", "/api/v1/auth/password/native",
                          {"Content-Type": "application/json", "Host": "localhost:8080"},
                          json.dumps({"emailOrUsername": a["username"], "password": a["password"]}))
    d = json.loads(data)
    if st >= 300:
        raise RuntimeError(f"sign-in answered {st}")
    return d.get("data") or d


def seed(i=0):
    """What the app saves at sign-in, before its first sync has said whose session it is."""
    t = token(i)
    p = session_path()
    if not p:
        raise RuntimeError("the app has no state folder yet")
    session = {
        "clientID": t["client_id"], "accessToken": t["access_token"], "refreshToken": t["refresh_token"],
        "tokenType": "Bearer", "expiresAt": time.time() + t.get("expires_in", 3600) - 978307200,
        "scope": t["scope"], "serverOrigin": ORIGIN,
    }
    if os.path.exists(p):
        os.unlink(p)
    with open(p, "w") as f:
        json.dump({"clientID": t["client_id"], "session": session}, f)
    return {"seeded": True}


def slow_storage():
    """Swaps the session file for a named pipe: the app's next read of it waits until /__ctl/letread."""
    p = session_path()
    content = open(p, "rb").read()
    fifo = p + ".pipe"
    if os.path.exists(fifo):
        os.unlink(fifo)
    os.mkfifo(fifo, 0o600)
    go = threading.Event()
    pipe.clear()
    pipe.update(path=p, content=content, go=go, reading=False, done=False)
    os.rename(fifo, p)

    def serve():
        fd = os.open(p, os.O_WRONLY)  # returns once the app has opened the file to read it
        pipe["reading"] = True
        log("the app started reading its session (held)")
        # Every later read and write meets an ordinary file again, holding the same session.
        plain = p + ".plain"
        with open(plain, "wb") as f:
            f.write(content)
        os.chmod(plain, 0o600)
        os.rename(plain, p)
        go.wait(60)
        os.write(fd, content)
        os.close(fd)
        pipe["done"] = True
        log("the read was let through")

    threading.Thread(target=serve, daemon=True).start()
    return {"pipe": True}


def cancel_pipe():
    if pipe and not pipe["reading"]:
        fd = os.open(pipe["path"], os.O_RDONLY | os.O_NONBLOCK)
        time.sleep(0.2)
        pipe["go"].set()
        time.sleep(0.2)
        os.close(fd)
    return {"ok": True}


def recipe():
    t = token(0)
    st, _, data = backend("POST", "/api/v1/recipes",
                          {"Content-Type": "application/json", "Authorization": "Bearer " + t["access_token"],
                           "Host": "localhost:8080"},
                          json.dumps({"clientMutationId": f"probe-{time.time()}", "title": "Probe Lentil Soup",
                                      "description": None, "servings": None,
                                      "steps": [{"stepTitle": "Simmer", "description": "Simmer.",
                                                 "duration": None,
                                                 "ingredients": [{"quantity": 1, "unit": "cup", "name": "lentils"}]}]}))
    return {"status": st, "why": "" if st < 300 else data.decode()[:300]}


def control(cmd, q):
    n = lambda k, d=0.0: float(q.get(k, d))
    if cmd == "reset":
        with cond:
            S.update(open_sync=True, open_revoke=True)
            cond.notify_all()
        time.sleep(0.1)
        with cond:
            reset()
        return {"ok": True}
    if cmd == "arm":
        # Answers from the k-th read onward are fetched at once and handed over on release. k=0 holds none.
        with cond:
            S.update(armed=True, k=int(n("k")), count=0, held=[], open_sync=False, paths=[],
                     hold_revoke=q.get("revoke") == "1", open_revoke=False)
        return {"ok": True}
    if cmd == "fail":
        with cond:
            S["fail_sync"] = int(n("n"))
        return {"ok": True}
    if cmd == "release":
        with cond:
            if q.get("what") in ("sync", "both"):
                S.update(open_sync=True, sync_delay=n("sync_ms") / 1000)
            if q.get("what") in ("revoke", "both"):
                S.update(open_revoke=True, revoke_delay=n("revoke_ms") / 1000)
            cond.notify_all()
        log(f"released {q.get('what')}")
        return {"ok": True}
    if cmd == "state":
        with cond:
            return {"count": S["count"], "held": len(S["held"]), "revoke_waiting": S["revoke_waiting"],
                    "revokes": S["revokes"], "failed": S["failed"], "paths": S["paths"],
                    "quiet_for": round(time.time() - S["last_answer"], 2) if S["last_answer"] else 999,
                    "pipe_reading": bool(pipe.get("reading")), "pipe_done": bool(pipe.get("done"))}
    if cmd == "session":
        return read_session()
    if cmd == "seed":
        return seed(int(n("account")))
    if cmd == "slow":
        return slow_storage()
    if cmd == "letread":
        pipe["go"].set()
        return {"ok": True}
    if cmd == "cancelpipe":
        return cancel_pipe()
    if cmd == "recipe":
        return recipe()
    if cmd == "account":
        return {"username": ACCOUNTS[int(n("i"))]["username"], "password": ACCOUNTS[int(n("i"))]["password"]}
    if cmd == "note":
        with log_lock:
            with open(os.path.join(OUT, "results.txt"), "a") as f:
                f.write(q["text"] + "\n")
        log("NOTE " + q["text"])
        return {"ok": True}
    if cmd == "shot":
        name = re.sub(r"[^a-zA-Z0-9-]", "-", q["name"])
        picture = os.path.join(OUT, name + ".png")
        subprocess.run(["screencapture", "-x", picture] if MAC else
                       ["xcrun", "simctl", "io", UDID, "screenshot", picture], capture_output=True, timeout=60)
        return {"ok": True}
    raise RuntimeError("no such command " + cmd)


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def answer(self, status, headers, data):
        try:
            self.send_response_only(status)
            for k, v in headers:
                self.send_header(k, v)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(data)
        except OSError as e:
            log(f"the app had gone away: {type(e).__name__}")

    def handle_any(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0)) or None
        url = urllib.parse.urlparse(self.path)
        if url.path.startswith("/__ctl/"):
            q = dict(urllib.parse.parse_qsl(url.query, keep_blank_values=True))
            try:
                out, status = control(url.path[7:], q), 200
            except Exception as e:  # the test prints it
                out, status = {"error": f"{type(e).__name__}: {e}"}, 500
                log(f"control {url.path[7:]} failed: {type(e).__name__}: {e}")
            return self.answer(status, [("Content-Type", "application/json")], json.dumps(out).encode())

        # http.client writes the answer's encoding through unchanged, so ask for plain bytes.
        headers = {k: v for k, v in self.headers.items() if k.lower() not in ("accept-encoding", "connection")}
        is_revoke = url.path == "/oauth/revoke"
        counted = not QUIET.match(url.path)
        number = 0
        if is_revoke:
            with cond:
                S["revokes"] += 1
                if S["hold_revoke"]:
                    S["revoke_waiting"] = True
                    log("sign-out reached the server (held)")
                    cond.wait_for(lambda: S["open_revoke"], 60)
                    S["revoke_waiting"] = False
                delay = S["revoke_delay"]
            if delay:
                time.sleep(delay)
        if counted:
            with cond:
                if S["fail_sync"] and url.path == "/api/v1/me/sync":
                    S["failed"] += 1
                    log(f"{self.command} {url.path} -> 500 (made to fail)")
                    fail = True
                else:
                    fail = False
                    S["count"] += 1
                    number = S["count"]
                    S["paths"].append(f"{self.command} {url.path}")
            if fail:
                body500 = b'{"ok":false,"error":{"code":"internal_error","message":"probe","status":500}}'
                return self.answer(500, [("Content-Type", "application/json")], body500)
        status, out, data = backend(self.command, self.path, headers, body)
        if counted:
            with cond:
                if S["armed"] and S["k"] and number >= S["k"] and not S["open_sync"]:
                    S["held"].append(number)
                    log(f"#{number} {self.command} {url.path} -> {status} (held)")
                    cond.wait_for(lambda: S["open_sync"], 60)
                    delay = S["sync_delay"]
                else:
                    delay = 0
            if delay:
                time.sleep(delay)
        self.answer(status, out, data)
        S["last_answer"] = time.time()
        log(f"#{number} {self.command} {url.path} -> {status}")

    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = do_HEAD = do_OPTIONS = handle_any


class Server(ThreadingHTTPServer):
    daemon_threads = True

    def server_bind(self):
        # HTTPServer looks up this Mac's name here, before it listens, and that takes many seconds on a runner.
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = "localhost", 8080


server = Server(("", 8080), Handler)
log("proxy ready")
server.serve_forever()
