"""Prints the names the two notification actions show in Shortcuts, from the built app's own list of actions."""
import glob, json, sys
for path in glob.glob(sys.argv[1] + "/**/extract.actionsdata", recursive=True):
    actions = json.load(open(path))["actions"]
    for key in ("ReadNotificationPreferencesIntent", "UpdateNotificationPreferencesIntent"):
        if key in actions:
            a = actions[key]
            text = lambda v: v.get("key", v) if isinstance(v, dict) else v
            print(f"action {key}: {text(a.get('title'))}")
            for p in a.get("parameters", []):
                print(f"  field {p.get('name')}: {text(p.get('title'))} | {text(p.get('parameterDescription') or p.get('description') or '')}")
