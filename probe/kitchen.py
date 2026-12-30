# Prints what each reply of spoonjoy-reins shows: refusals, the cook's timer and what the kitchen says is cooking.
import json, sys
print("exit code", sys.argv[1])
raw = sys.stdin.read()
decoder, at, seen = json.JSONDecoder(), 0, 0
while True:
    at = raw.find("{", at)
    if at < 0:
        break
    try:
        reply, at = decoder.raw_decode(raw, at)
    except ValueError:
        at += 1
        continue
    if not isinstance(reply, dict):
        continue
    seen += 1
    screen = reply.get("screen", reply)
    state = screen.get("state", {}) if isinstance(screen, dict) else {}
    focus = screen.get("focus") if isinstance(screen, dict) else None
    if focus == "kitchen":
        hero = state.get("hero") or {}
        print("  KITCHEN main card: %s, cooking: %s; also on the stove: %s" % (hero.get("title"), hero.get("cooking"), [r.get("title") for r in state.get("alsoOnTheStove") or []]))
    elif focus == "cook":
        ring = state.get("ring") or {}
        print("  cook mode: %s, timer running: %s, running timers: %s" % (state.get("step"), ring.get("running"), state.get("runningTimers")))
    elif focus:
        print("  " + focus, {k: state[k] for k in ("clearProgress", "timers") if k in state})
    if focus is None or reply.get("error") or reply.get("ok") is False:
        print("  RAW", json.dumps(reply)[:500])
if not seen:
    print("  NO JSON; raw output:", raw[:1500])
