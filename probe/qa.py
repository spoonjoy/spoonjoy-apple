#!/usr/bin/env python3
"""Throwaway for spoonjoy-apple#857: makes this run's recipes on QA, and stands between the app and QA so a sync and
Sign Out can be made to overlap on purpose. Never prints a password, a token or a request body."""
import http.server, json, os, socketserver, sys, threading, time, urllib.error, urllib.request, uuid

QA = "https://spoonjoy-v2-qa.mendelow-studio.workers.dev"
HOLD = os.environ.get("HOLD_DIR", "/tmp/hold")


def call(method, path, body=None, token=None):
    headers = {"Accept": "application/json", "User-Agent": "spoonjoy-probe-857"}
    if body is not None:
        headers["Content-Type"] = "application/json"
    if token:
        headers["Authorization"] = "Bearer " + token
    data = None if body is None else json.dumps(body).encode()
    request = urllib.request.Request(QA + path, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(request, timeout=40) as answer:
            return json.load(answer)
    except urllib.error.HTTPError as error:
        sys.exit(f"QA answered {error.code} to {method} {path}: {error.read()[:400]!r}")


def sign_in(account):
    answer = call("POST", "/api/v1/auth/password/native", {"emailOrUsername": account["username"], "password": account["password"]})
    fields = answer.get("data", answer)
    return fields.get("access_token") or fields["accessToken"]


def mutation(**fields):
    return {"clientMutationId": "probe-" + uuid.uuid4().hex, **fields}


def step(title, *ingredients):
    return {"stepTitle": title, "description": title + ".", "duration": None,
            "ingredients": [{"quantity": q, "unit": u, "name": n} for q, u, n in ingredients]}


RECIPES = {
    "stew": ("Quokkaplan Bean Stew", [step("Simmer", (1, "cup", "quokkabeans"))]),
    "soup": ("Quokkaplan Leek Soup", [step("Simmer", (2, "cup", "quokkaleeks"))]),
}


def as_local(path, data):
    """The app calls this proxy "local", as it's on localhost, and files QA's sync under QA's own name where it never looks."""
    if not path.endswith("/me/sync"):
        return data, ""
    answer = json.loads(data)
    freshness = answer.get("data", {}).get("freshness")
    if not freshness or freshness.get("environment") == "local":
        return data, ""
    said, freshness["environment"] = freshness.get("environment"), "local"
    return json.dumps(answer).encode(), f", {len(answer['data'].get('entries', []))} entries, labelled local for {said}"


def account(accounts, index):
    return json.load(open(accounts))["accounts"][int(index)]


def prepare(accounts, index, out):
    token = sign_in(account(accounts, index))
    with open(out, "w") as file:
        for key, (title, steps) in RECIPES.items():
            answer = call("POST", "/api/v1/recipes", mutation(title=title, description=None, servings="4", steps=steps), token)
            file.write(f"{key}={answer['data']['recipe']['id']}\n")
            print("made", title)


def server(accounts, index, first, last):
    token = sign_in(account(accounts, index))
    entries = call("GET", f"/api/v1/plan?from={first}&to={last}", token=token)["data"]["entries"]
    print(f"  on the server: {len(entries)} meals")
    for e in entries:
        print("   ", json.dumps({k: v for k, v in e.items() if k in ("date", "day", "mealType", "title", "note", "kind", "scaleFactor", "onShoppingList")}, sort_keys=True))
    data = call("GET", "/api/v1/shopping-list", token=token)["data"]
    items = data.get("items") or data.get("shoppingList", {}).get("items") or []
    print(f"  on the server's shopping list: {len(items)}")
    for i in items:
        print("   ", i.get("name"), i.get("quantity"), i.get("unit"), "deleted" if i.get("deletedAt") else "")


class Proxy(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    number, lock = 0, threading.Lock()

    def log_message(self, *_):
        pass

    def note(self, text):
        with Proxy.lock:
            print(time.strftime("%H:%M:%S"), text, flush=True)

    def wait_for(self, name, what):
        if not os.path.exists(f"{HOLD}/{name}"):
            return
        self.note("held " + what)
        end = time.time() + 50
        while os.path.exists(f"{HOLD}/{name}") and time.time() < end:
            time.sleep(0.1)
        self.note("let go " + what)

    def serve(self):
        path = self.path.split("?")[0]
        with Proxy.lock:
            Proxy.number += 1
            what = f"{self.command} {path} #{Proxy.number}"
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0)) or None
        self.note("asked " + what)
        if self.command == "POST" and path == "/oauth/revoke":
            self.wait_for("revoke", what)
        elif self.command == "GET" and path.endswith("/sync"):
            self.wait_for("sync", what)
        headers = {k: v for k, v in self.headers.items() if k.lower() not in ("host", "connection", "accept-encoding", "content-length")}
        request = urllib.request.Request(QA + self.path, data=body, headers=headers, method=self.command)
        try:
            with NoRedirect.open(request, timeout=40) as answer:
                status, sent, data = answer.status, answer.headers, answer.read()
        except urllib.error.HTTPError as error:
            status, sent, data = error.code, error.headers, error.read()
        except Exception as error:
            status, sent, data = 502, {}, repr(error).encode()
        label = ""
        if status == 200:
            data, label = as_local(path, data)
        try:
            self.send_response(status)
            for key, value in sent.items():
                if key.lower() not in ("transfer-encoding", "connection", "content-length", "content-encoding"):
                    self.send_header(key, value)
            if status not in (204, 304):
                self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            if self.command != "HEAD" and status not in (204, 304):
                self.wfile.write(data)
            self.note(f"answered {what} {status}{label}")
        except OSError as error:
            self.note(f"app hung up on {what}: {error}")

    do_GET = do_POST = do_PATCH = do_PUT = do_DELETE = do_HEAD = serve


class Server(http.server.ThreadingHTTPServer):
    allow_reuse_address = True

    def server_bind(self): # HTTPServer's own looks this Mac's name up on the network, and macOS asks a person before that
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = "localhost", self.server_address[1]


class KeepRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *_):
        return None


NoRedirect = urllib.request.build_opener(KeepRedirect)

if sys.argv[1] == "prepare":
    prepare(*sys.argv[2:5])
elif sys.argv[1] == "server":
    server(*sys.argv[2:6])
elif sys.argv[1] == "field":
    print(account(sys.argv[2], sys.argv[3])[sys.argv[4]], end="")
elif sys.argv[1] == "proxy":
    os.makedirs(HOLD, exist_ok=True)
    Server(("127.0.0.1", 8749), Proxy).serve_forever()
