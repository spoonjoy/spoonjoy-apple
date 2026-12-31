#!/usr/bin/env python3
"""Throwaway for spoonjoy-apple#921: what the test can't do itself. Takes pictures, keeps notes, reads QA's preferences."""
import http.server, json, os, re, subprocess, urllib.parse, urllib.request
QA = "https://spoonjoy-v2-qa.mendelow-studio.workers.dev"
OUT, UDID = os.environ["OUT"], os.environ.get("UDID")
WHO = json.load(open(os.environ["ACCOUNTS"]))["accounts"][0]
token = None

def call(method, path, body=None, bearer=None):
    headers = {"Accept": "application/json", "Content-Type": "application/json", "User-Agent": "spoonjoy-probe-921"}
    if bearer: headers["Authorization"] = "Bearer " + bearer
    request = urllib.request.Request(QA + path, method=method, headers=headers, data=json.dumps(body).encode() if body else None)
    with urllib.request.urlopen(request, timeout=30) as answer: return json.load(answer)

def prefs():
    global token
    if not token:
        answer = call("POST", "/api/v1/auth/password/native", {"emailOrUsername": WHO["username"], "password": WHO["password"]})
        fields = answer.get("data", answer); token = fields.get("access_token") or fields["accessToken"]
    text = json.dumps(call("GET", "/api/v1/me/notification-preferences", bearer=token))
    return ", ".join(f"{k}={v}" for k, v in re.findall(r'"(notify\w+)": (true|false)', text))

def run(*args): return str(subprocess.run(args, capture_output=True, timeout=90).returncode)

class Helper(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_): pass
    def do_GET(self): self.answer(None)
    def do_POST(self): self.answer(self.rfile.read(int(self.headers.get("Content-Length") or 0)).decode())
    def answer(self, body):
        url = urllib.parse.urlparse(self.path); what = url.path.strip("/")
        name = re.sub(r"[^A-Za-z0-9-]", "-", dict(urllib.parse.parse_qsl(url.query)).get("name", "x"))
        try:
            said = "ok"
            if what == "account": said = WHO["username"] + "\n" + WHO["password"]
            elif what == "prefs": said = prefs()
            elif what == "shot": said = run(*(["xcrun", "simctl", "io", UDID, "screenshot"] if UDID else ["screencapture", "-x"]), f"{OUT}/{name}.png")
            elif what == "open": said = run("open", "-a", os.environ["APP_PATH"], "spoonjoy://settings")
            elif what == "largest-text": said = run("xcrun", "simctl", "ui", UDID, "content_size", "accessibility-extra-extra-extra-large")
            elif what == "ordinary-text": said = run("xcrun", "simctl", "ui", UDID, "content_size", "large")
            elif what == "dump": open(f"{OUT}/{name}.txt", "w").write(body)
            elif what == "note": open(f"{OUT}/results.txt", "a").write(body + "\n")
        except Exception as error: said = f"failed: {error}"
        data = said.encode()
        self.send_response(200); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
http.server.ThreadingHTTPServer(("127.0.0.1", 8750), Helper).serve_forever()
