#!/usr/bin/env python3
"""Throwaway for spoonjoy-apple#869: makes this run's recipe on QA. Never prints a password or a token."""
import json, sys, urllib.error, urllib.request, uuid

QA = "https://spoonjoy-v2-qa.mendelow-studio.workers.dev"


def call(method, path, body=None, token=None):
    headers = {"Accept": "application/json", "User-Agent": "spoonjoy-probe-869"}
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


def mutation(**fields):
    return {"clientMutationId": "probe-" + uuid.uuid4().hex, **fields}


def step(title, *ingredients):
    return {"stepTitle": title, "description": title + ".", "duration": None,
            "ingredients": [{"quantity": q, "unit": u, "name": n} for q, u, n in ingredients]}


def prepare(accounts, out):
    account = json.load(open(accounts))["accounts"][0]
    answer = call("POST", "/api/v1/auth/password/native", {"emailOrUsername": account["username"], "password": account["password"]})
    fields = answer.get("data", answer)
    token = fields.get("access_token") or fields["accessToken"]
    steps = [step("Cook the rice", (1, "cup", "jasmine rice")), step("Warm the broth", (2, "cup", "broth")),
             step("Bring it together", (1, "tbsp", "lemon juice"))]
    made = call("POST", "/api/v1/recipes", mutation(title="Quokka Lemon Rice", description=None, servings="4", steps=steps), token)
    recipe_id = made["data"]["recipe"]["id"]
    path = f"/api/v1/recipes/{recipe_id}"

    def read():
        data = call("GET", path, token=token)["data"]
        return data.get("recipe", data)["steps"]

    # Step 2 uses step 1's rice; step 3 uses both.
    now = read()
    for number, uses in ((2, [1]), (3, [1, 2])):
        old = next(s for s in now if s["stepNum"] == number)
        call("PATCH", f"{path}/steps/{old['id']}",
             mutation(stepTitle=steps[number - 1]["stepTitle"], description=old["description"], duration=None, outputStepNums=uses), token)
    for s in read():
        print(s["stepNum"], s.get("stepTitle"), "uses", json.dumps({k: v for k, v in s.items() if "using" in k.lower() or "output" in k.lower()}))
    call("POST", "/api/v1/shopping-list/items", mutation(name="quokkashop persimmon"), token)
    call("POST", path + "/spoons", mutation(note="quokkacook went well", nextTime=None, cookedAt=None, photoUrl=None, useAsRecipeCover=False), token)
    with open(out, "w") as file:
        file.write(f"recipe={recipe_id}\n")


if sys.argv[1] == "prepare":
    prepare(*sys.argv[2:4])
else:
    print(json.load(open(sys.argv[2]))["accounts"][0][sys.argv[3]], end="")
