#!/usr/bin/env python3
"""Throwaway for spoonjoy-apple#849: makes this run's recipes on QA, and stands between the app and QA so a sync and
Sign Out can be made to overlap on purpose. Never prints a password, a token or a request body."""
import http.server, json, os, sys, threading, time, urllib.error, urllib.request, uuid

QA = "https://spoonjoy-v2-qa.mendelow-studio.workers.dev"
HOLD = os.environ.get("HOLD_DIR", "/tmp/hold")


def call(method, path, body=None, token=None):
    headers = {"Accept": "application/json", "User-Agent": "spoonjoy-probe-849"}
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
    "words": ("Quokkaword Salted Greens", [step("Season the greens", (3, "cup", "greens"), (1, "to taste", "sea salt"),
              (1, "for garnish", "parsley"), (1, "optional", "chilli flakes"), (2, "tbsp", "olive oil"))]),
    "counts": ("Quokkacount Lemon Tomatoes", [
        step("Start the sauce", (2, "whole", "lemon"), (2, "(14 oz) can", "tomatoes"), (3, "large", "eggs"), (2, "each", "onion")),
        step("Finish the sauce", (1, "cup", "tomatoes"))]),
    "toes1": ("Quokkatoe Garlic Bread", [step("Mix", (1, "toe", "garlic"), (1, "tbsp", "garlic"))]),
    "toes2": ("Quokkatoe Garlic Soup", [step("Simmer", (1, "toe", "garlic"), (1, "tbsp", "garlic"))]),
}


def prepare(accounts, out):
    account = json.load(open(accounts))["accounts"][0]
    token = sign_in(account)
    ids = {}
    for key, (title, steps) in RECIPES.items():
        answer = call("POST", "/api/v1/recipes", mutation(title=title, description=None, servings="4", steps=steps), token)
        recipe = answer["data"]["recipe"]
        ids[key] = recipe["id"]
        print(title, json.dumps([[i.get("quantity"), i.get("unit"), i.get("name")] for s in recipe.get("steps", []) for i in s.get("ingredients", [])]))
    call("POST", "/api/v1/shopping-list/add-from-recipe", mutation(recipeId=ids["words"], scaleFactor=1), token)
    call("POST", "/api/v1/shopping-list/items", mutation(name="quokkashop persimmon"), token)
    call("POST", f"/api/v1/recipes/{ids['words']}/spoons",
         mutation(note="quokkacook went well", nextTime=None, cookedAt=None, photoUrl=None, useAsRecipeCover=False), token)
    with open(out, "w") as file:
        for key, value in ids.items():
            file.write(f"{key}={value}\n")


def add_item(accounts, name):
    token = sign_in(json.load(open(accounts))["accounts"][0])
    call("POST", "/api/v1/shopping-list/items", mutation(name=name), token)
    print("  added to the list on the server:", name)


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

    def as_local(self, data):
        """The app files a page under the server's own word for itself and calls this proxy's address `local`, so QA's
        word would leave the kitchen empty. Only that word changes."""
        page = json.loads(data)
        freshness = page.get("data", page).get("freshness")
        if not freshness or "environment" not in freshness:
            self.note("NO ENVIRONMENT in a sync answer")
            return data
        freshness["environment"] = "local"
        return json.dumps(page).encode()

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
        if path.endswith("/sync") and status == 200:
            data = self.as_local(data)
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
            self.note(f"answered {what} {status}")
        except OSError as error:
            self.note(f"app hung up on {what}: {error}")

    do_GET = do_POST = do_PATCH = do_PUT = do_DELETE = do_HEAD = serve


class KeepRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *_):
        return None


NoRedirect = urllib.request.build_opener(KeepRedirect)

if sys.argv[1] == "prepare":
    prepare(*sys.argv[2:4])
elif sys.argv[1] == "add":
    add_item(*sys.argv[2:4])
elif sys.argv[1] == "field":
    print(json.load(open(sys.argv[2]))["accounts"][0][sys.argv[3]], end="")
elif sys.argv[1] == "proxy":
    os.makedirs(HOLD, exist_ok=True)
    http.server.ThreadingHTTPServer(("127.0.0.1", 8749), Proxy).serve_forever()
