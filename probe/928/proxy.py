"""Between the Mac app and a throwaway Spoonjoy server on the same runner. The UI test steers it over /__ctl/<command>.
Nothing it prints or saves holds a token or a password."""
import datetime, http.client, json, os, re, signal, socket, socketserver, subprocess, threading, time, urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ORIGIN, OUT, MAC, HOOK = "http://localhost:8080", os.environ["OUT"], os.environ["MAC_STATE"], os.environ["SEE928_DIR"]
ACCOUNTS = json.load(open(os.environ["ACCOUNTS"]))["accounts"]
HOP = {"connection", "transfer-encoding", "content-length", "keep-alive", "content-encoding"}
cond, loglock = threading.Condition(), threading.Lock()
rules, seen, tokens, last = [], [], {}, [0.0]
began, proofs = [None], []


def log(text):
    with loglock, open(os.path.join(OUT, "timeline.txt"), "a") as f:
        f.write(f"{datetime.datetime.now().strftime('%H:%M:%S.%f')[:-3]} {text}\n")


def backend(method, path, headers, body):
    c = http.client.HTTPConnection("127.0.0.1", 8082, timeout=60)
    c.request(method, path, body=body, headers=headers)
    r = c.getresponse()
    data = r.read()
    out = [(k, v) for k, v in r.getheaders() if k.lower() not in HOP]
    c.close()
    return r.status, out, data


def call(method, path, body=None, token=None):
    h = {"Content-Type": "application/json", "Host": "localhost:8080"}
    if token:
        h["Authorization"] = "Bearer " + token
    st, _, data = backend(method, path, h, json.dumps(body) if body is not None else None)
    try:
        d = json.loads(data)
    except ValueError:
        d = {}
    return st, d.get("data", d) if isinstance(d, dict) else d


def sign_in(i=0):
    a = ACCOUNTS[i]
    st, d = call("POST", "/api/v1/auth/password/native", {"emailOrUsername": a["username"], "password": a["password"]})
    if st >= 300:
        raise RuntimeError(f"sign-in answered {st}")
    return d


def mine():
    if time.time() > tokens.get("until", 0):
        d = sign_in()
        tokens.update(value=d["access_token"], until=time.time() + min(d.get("expires_in", 600), 3000) / 2)
    return tokens["value"]


def session_file():
    os.makedirs(MAC, exist_ok=True)
    return os.path.join(MAC, "debug-auth-session.json")


def seed():
    t = sign_in()
    s = {"clientID": t["client_id"], "accessToken": t["access_token"], "refreshToken": t["refresh_token"],
         "tokenType": "Bearer", "expiresAt": time.time() + t.get("expires_in", 3600) - 978307200,
         "scope": t["scope"], "serverOrigin": ORIGIN}
    json.dump({"clientID": t["client_id"], "session": s}, open(session_file(), "w"))
    return {"seeded": True, "expires_in": t.get("expires_in")}


def session():
    p = session_file()
    d = (json.load(open(p)) if os.path.exists(p) else {}).get("session")
    if not d:
        return {"signedIn": False}
    left = d["expiresAt"] + 978307200 - time.time() if isinstance(d["expiresAt"], (int, float)) else None
    return {"signedIn": True, "linked": bool(d.get("accountID")), "minutesLeft": round(left / 60, 1) if left is not None else str(d["expiresAt"])}


def expire():
    p = session_file()
    d = json.load(open(p))
    d["session"]["expiresAt"] = time.time() - 120 - 978307200
    json.dump(d, open(p, "w"))
    return session()


def items(node):
    """Every shopping item anywhere in an answer: a dict with a name and a quantity."""
    if isinstance(node, list):
        for x in node:
            yield from items(x)
    elif isinstance(node, dict):
        if isinstance(node.get("name"), str) and "quantity" in node:
            yield node
        else:
            for x in node.values():
                yield from items(x)


def server_list(name):
    st, d = call("GET", "/api/v1/shopping-list", token=mine())
    rows = [f"{i.get('quantity')} {i.get('unit') or ''}".strip() for i in items(d) if name.lower() in i["name"].lower() and not i.get("deletedAt")]
    return {"status": st, "rows": rows, "keys": list(d)[:8] if isinstance(d, dict) else [], "first": json.dumps(d)[:300] if name == "?" else ""}


def on_disk(name):
    """How often the item is in what the app would find after a restart: its queue of changes, and its saved list."""
    out = {}
    for f in ("native-sync-store.json", "native-durable-cache.json"):
        p = os.path.join(MAC, f)
        text = open(p, errors="replace").read() if os.path.exists(p) else ""
        out[f.split("-")[1]] = text.lower().count(name.lower())
    return out


def recipe(q):
    mins = int(q["minutes"]) if q.get("minutes") else None
    st, d = call("POST", "/api/v1/recipes", {
        "clientMutationId": f"probe-{time.time()}", "title": q["title"], "description": None, "servings": None,
        "steps": [{"stepTitle": "Make it", "description": "Make it.", "duration": mins,
                   "ingredients": [{"quantity": 2, "unit": "cup", "name": q["ingredient"]}]}]}, mine())
    r = d.get("recipe", d) if isinstance(d, dict) else {}
    return {"status": st, "id": r.get("id"), "why": "" if st < 300 else json.dumps(d)[:300]}


def control(cmd, q):
    if cmd == "rule":
        # mode: hold (secs, then on) | drop | fail | holddrop; when: before or after the server takes it
        with cond:
            rules.append({"match": re.compile(q["match"]), "mode": q["mode"], "when": q.get("when", "before"),
                          "secs": float(q.get("secs", 20)), "left": int(q.get("n", 999)), "hits": 0, "off": False, "text": q["match"]})
        return {"ok": True}
    if cmd == "clear":
        with cond:
            hits = {r["text"] + " " + r["mode"]: r["hits"] for r in rules}
            for r in rules:
                r["off"] = True
            rules.clear(); cond.notify_all()
        return {"hits": hits}
    if cmd == "seen":
        with cond:
            out = list(seen); seen.clear()
        return {"paths": out, "quiet_for": round(time.time() - last[0], 1)}
    if cmd == "quiet":
        return {"quiet_for": round(time.time() - last[0], 1)}
    if cmd == "ask":
        p = os.path.join(HOOK, "ask.json")
        json.dump({"name": q["name"], "quantity": 2.0}, open(p + ".new", "w")); os.rename(p + ".new", p)
        log("ASK " + q["name"])
        return {"ok": True}
    if cmd == "hook":
        p = os.path.join(HOOK, "hook.txt")
        lines = open(p).read().splitlines() if os.path.exists(p) else []
        return {"lines": [l for l in lines if q["name"].lower() in l.lower()]}
    if cmd == "kill":
        log("kill -9 the app")
        return {"code": subprocess.run(["pkill", "-9", "-f", os.environ["APP_PATH"] + "/Contents/MacOS/"]).returncode}
    if cmd == "open":
        return {"code": subprocess.run(["open", "-a", os.environ["APP_PATH"], q["url"]], capture_output=True).returncode}
    if cmd == "dump":
        open(os.path.join(OUT, "dump-" + re.sub(r"[^a-zA-Z0-9-]", "-", q["name"]) + ".txt"), "w").write(q["body"])
        return {"ok": True}
    if cmd == "start":
        began[0] = time.time()
        return {"ok": True}
    if cmd == "proofs": return {"proofs": proofs[-6:]}
    if cmd == "account": return {k: ACCOUNTS[0][k] for k in ("username", "password")}
    if cmd == "started": return {"at": began[0]}
    if cmd == "seed": return seed()
    if cmd == "session": return session()
    if cmd == "expire": return expire()
    if cmd == "server": return server_list(q["name"])
    if cmd == "disk": return on_disk(q["name"])
    if cmd == "recipe": return recipe(q)
    if cmd == "note":
        with loglock, open(os.path.join(OUT, "results.txt"), "a") as f:
            f.write(q["text"] + "\n")
        return {"ok": True}
    if cmd == "shot":
        subprocess.run(["screencapture", "-x", os.path.join(OUT, re.sub(r"[^a-zA-Z0-9-]", "-", q["name"]) + ".png")], capture_output=True, timeout=60)
        return {"ok": True}
    raise RuntimeError("no such command " + cmd)


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a): pass

    def answer(self, status, headers, data):
        try:
            self.send_response_only(status)
            for k, v in headers: self.send_header(k, v)
            self.send_header("Content-Length", str(len(data))); self.end_headers()
            if self.command != "HEAD": self.wfile.write(data)
        except OSError as e:
            log(f"the app had gone away: {type(e).__name__}")

    def hang_up(self):
        self.close_connection = True
        try: self.connection.shutdown(socket.SHUT_RDWR)
        except OSError: pass

    def handle_any(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0)) or None
        url = urllib.parse.urlparse(self.path)
        if url.path.startswith("/__ctl/"):
            q = dict(urllib.parse.parse_qsl(url.query, keep_blank_values=True))
            q["body"] = (body or b"").decode(errors="replace")
            try: out, status = control(url.path[7:], q), 200
            except Exception as e:
                out, status = {"error": f"{type(e).__name__}: {e}"}, 500
                log(f"control {url.path[7:]} failed: {type(e).__name__}: {e}")
            return self.answer(status, [("Content-Type", "application/json")], json.dumps(out).encode())
        what = f"{self.command} {url.path}"
        about = {k: (v if len(v) < 24 else f"{len(v)} characters") for k, v in self.headers.items() if re.search("proof|attest", k, re.I)}
        proof = f" | app says {about}" if about else ""
        with cond:
            seen.append(what)
            rule = next((r for r in rules if r["left"] > 0 and r["match"].search(what)), None)
            if rule: rule["left"] -= 1; rule["hits"] += 1
        headers = {k: v for k, v in self.headers.items() if k.lower() not in ("accept-encoding", "connection")}
        reply = None
        if not rule or rule["when"] == "after":
            reply = backend(self.command, self.path, headers, body)
        if rule:
            took = f"server said {reply[0]}" if reply else "server not told"
            log(f"{what} {rule['mode']} {rule['when']} ({took}){proof}")
            if rule["mode"] == "fail":
                return self.answer(503, [("Content-Type", "application/json")], b'{"ok":false,"error":{"code":"internal_error","message":"probe","status":503}}')
            if rule["mode"].startswith("hold"):
                with cond: cond.wait_for(lambda: rule["off"], rule["secs"])
            if "drop" in rule["mode"]:
                log(f"{what} hung up"); return self.hang_up()
        if not reply: reply = backend(self.command, self.path, headers, body)
        if re.search("oauth/token|/auth/|proof|attest", url.path):
            back = {k: v for k, v in reply[1] if re.search("proof|attest", k, re.I)}
            proofs.append(f"{what} -> {reply[0]}, app says {about or 'nothing'}, server says {back or 'nothing'}")
        self.answer(*reply); last[0] = time.time()
        log(f"{what} -> {reply[0]}{proof}")

    do_GET = do_POST = do_PUT = do_PATCH = do_DELETE = do_HEAD = do_OPTIONS = handle_any


class Server(ThreadingHTTPServer):
    daemon_threads = True

    def server_bind(self):
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = "localhost", 8080


server = Server(("", 8080), Handler)
log("proxy ready")
server.serve_forever()
