#!/usr/bin/env python3
"""CI only: stops a new simulator's first-day jobs (indexing, widgets, photo analysis), then waits for the Mac to calm down.

    python3 -I .github/scripts/calm-new-simulator.py <Ouro UI for Apple's scripts folder> <name> <udid>
    python3 -I .github/scripts/calm-new-simulator.py --check <Ouro UI for Apple's scripts folder>

Both halves are Ouro UI for Apple's own, in its two-phones.py. When its 1.21.0 moved one of them, launch smoke only warned, so
two builds were checked on a busy Mac and a third failed its iPad install (#690). So `--check` runs in a required job, on the
version Package.swift pins: it calls the first half as launch smoke does, on a simulator that isn't there, and fails when
something has moved again.
"""
import runpy
import sys
from pathlib import Path


def load(scripts):
    """The parts used here, so a missing one stops the run before any simulator is touched."""
    kit = runpy.run_path(str(Path(scripts) / "two-phones.py"))
    sim = kit["sim"]
    return sim.quiet, [sim.PUSH_DAEMON, *sim.FIRST_BOOT_JOBS], kit["settle"]


def check(scripts):
    quiet, jobs, settle = load(scripts)
    asked, answers = [], iter(["\n".join(jobs), "", "", ""])
    quiet("Check", "no-simulator", jobs, ask=lambda udid, *what, **_: (asked.append(what), next(answers) if what[-1] == "list" else "")[1], files=lambda udid: {})
    if ("launchctl", "list") not in asked:
        raise SystemExit("quiet() no longer asks the simulator which jobs run")
    settle("in this check", load=lambda: 0, nap=lambda seconds: None, alone=True)


if __name__ == "__main__":
    if sys.argv[1] == "--check":
        check(sys.argv[2])
    else:
        quiet, jobs, settle = load(sys.argv[1])
        quiet(sys.argv[2], sys.argv[3], jobs)
        settle("after booting " + sys.argv[2], alone=True)
