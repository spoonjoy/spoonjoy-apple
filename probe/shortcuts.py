#!/usr/bin/env python3
"""Throwaway for spoonjoy-apple#887, for a GitHub-hosted Mac only. Fills in the actions of shortcuts in this Mac's Shortcuts app.
  dump                      every shortcut's name and actions
  fill <spec>               names and fills the empty shortcuts made in the app, one per entry in the JSON spec; writes <spec>.ids
"""
import json, os, plistlib, sqlite3, sys, uuid

DB = os.path.expanduser("~/Library/Shortcuts/Shortcuts.sqlite")


def connect():
    db = sqlite3.connect(DB, timeout=20)
    db.create_function("NSCoreDataDATriggerInsertUpdatedAffectedObjectValue", 5, lambda *a: None)
    db.create_function("NSCoreDataDATriggerUpdatedAffectedObjectValue", 7, lambda *a: None)
    db.row_factory = sqlite3.Row
    return db


def dump():
    for row in connect().execute("select s.ZNAME n, a.ZDATA d from ZSHORTCUT s left join ZSHORTCUTACTIONS a on a.Z_PK = s.ZACTIONS"):
        print("SHORTCUT", row["n"])
        if row["d"]:
            print(json.dumps(plistlib.loads(row["d"]), indent=1, default=lambda b: f"<{len(b)} bytes>" if isinstance(b, bytes) else str(b)))


def attach(output, name):
    return {"Value": {"OutputUUID": output, "OutputName": name, "Type": "ActionOutput"}, "WFSerializationType": "WFTextTokenAttachment"}


def actions(spec):
    """{"app": bundle, "appName": ..., "intent": ..., "day": "2026-12-30" or null, "params": {...}}"""
    if "text" in spec:  # Apple's own Text action alone, to show the shortcuts themselves run
        return [{"WFWorkflowActionIdentifier": "is.workflow.actions.gettext", "WFWorkflowActionParameters": {"UUID": str(uuid.uuid4()).upper(), "WFTextActionText": spec["text"]}}]
    made, params = [], dict(spec.get("params", {}))
    if spec.get("day"):
        date = str(uuid.uuid4()).upper()
        made.append({"WFWorkflowActionIdentifier": "is.workflow.actions.date", "WFWorkflowActionParameters": {
            "UUID": date, "WFDateActionMode": "Specified Date", "WFDateActionDate": spec["day"] + " 12:00"}})
        params["day"] = attach(date, "Date")
    made.append({"WFWorkflowActionIdentifier": f"{spec['app']}.{spec['intent']}", "WFWorkflowActionParameters": {
        "UUID": str(uuid.uuid4()).upper(),
        "AppIntentDescriptor": {"TeamIdentifier": spec.get("team", "0000000000"), "BundleIdentifier": spec["app"], "Name": spec["appName"], "AppIntentIdentifier": spec["intent"]},
        **params}})
    return made


def fill(spec):
    db, ids = connect(), {}
    empty = db.execute("select * from ZSHORTCUT where ZNAME like 'New Shortcut%' and ifnull(ZTOMBSTONED,0)=0 order by Z_PK").fetchall()
    wanted = json.load(open(spec))
    if len(empty) < len(wanted):
        sys.exit(f"only {len(empty)} empty shortcuts for {len(wanted)}")
    for (name, one), row in zip(wanted.items(), empty):
        made = actions(one)
        db.execute("update ZSHORTCUTACTIONS set ZDATA=?, Z_OPT=Z_OPT+1 where Z_PK=?", (plistlib.dumps(made, fmt=plistlib.FMT_BINARY), row["ZACTIONS"]))
        db.execute("update ZSHORTCUT set ZNAME=?, ZACTIONCOUNT=?, Z_OPT=Z_OPT+1 where Z_PK=?", (name, len(made), row["Z_PK"]))
        ids[name] = row["ZWORKFLOWID"]
        print("filled the shortcut", name)
    db.commit()
    json.dump(ids, open(spec + ".ids", "w"))


if os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted":
    sys.exit("Only for a GitHub-hosted Mac")
dump() if sys.argv[1] == "dump" else fill(sys.argv[2])
