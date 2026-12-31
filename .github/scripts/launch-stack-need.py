"""How much main-thread stack a build needs to open its signed-in tabs: finds the smallest LC_MAIN stack it survives.

Usage: launch-stack-need.py UDID DERIVED_DATA LABEL OUT_DIR
"""
import glob, os, shutil, struct, subprocess, sys, time

udid, derived, label, out = sys.argv[1:5]
APP = f"{derived}/Build/Products/BootstrapDebug-iphonesimulator/Spoonjoy.app"
REPORTS = os.path.expanduser("~/Library/Logs/DiagnosticReports")
os.makedirs(out, exist_ok=True)
STEP = 16 * 1024
LAUNCH = {"SIMCTL_CHILD_SPOONJOY_SCREENSHOT_AUTH": "1", "SIMCTL_CHILD_SPOONJOY_SCREENSHOT_RESTORE_CACHE_ONLY": "1",
          "SIMCTL_CHILD_SPOONJOY_SCREENSHOT_ACCOUNT_ID": "chef_kitchen_capture"}


def run(*args, check=True, **kw):
    return subprocess.run(args, check=check, text=True, capture_output=True, **kw)


def set_stack(size):
    path = f"{APP}/Spoonjoy"
    data = bytearray(open(path, "rb").read())
    assert struct.unpack_from("<I", data, 0)[0] == 0xFEEDFACF, "expected one thin arm64 executable"
    offset = 32
    for _ in range(struct.unpack_from("<I", data, 16)[0]):
        command, length = struct.unpack_from("<II", data, offset)
        if command == 0x80000028:
            was = struct.unpack_from("<Q", data, offset + 16)[0]
            struct.pack_into("<Q", data, offset + 16, size)
            open(path, "wb").write(data)
            run("codesign", "--force", "--sign", "-", "--preserve-metadata=identifier,entitlements", APP)
            return was
        offset += length
    raise SystemExit("no LC_MAIN")


def reports():
    return set(glob.glob(f"{REPORTS}/Spoonjoy*.ips"))


def survives(size, picture=None):
    set_stack(size)
    before = reports()
    # Installs the patched app and writes the fixture kitchen.
    run("scripts/check-feel.sh", udid, derived, "--seed-only")
    pid = int(run("xcrun", "simctl", "launch", udid, "app.spoonjoy", env={**os.environ, **LAUNCH}).stdout.split()[-1])
    alive = True
    for _ in range(25):
        time.sleep(1)
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            alive = False
            break
    if picture and alive:
        run("xcrun", "simctl", "io", udid, "screenshot", f"{out}/{label}-{picture}.png")
    why = ""
    if not alive:
        for _ in range(20):
            new = reports() - before
            if new:
                break
            time.sleep(1)
        text = open(sorted(new)[0]).read() if new else ""
        why = "stack guard" if "Stack Guard" in text or "stack guard" in text.lower() else ("other crash" if text else "no report")
        if new:
            shutil.copy(sorted(new)[0], f"{out}/{label}-{size // 1024}KB.ips")
    run("xcrun", "simctl", "terminate", udid, "app.spoonjoy", check=False)
    print(f"{label}: {size // 1024} KB {'opens' if alive else 'dies: ' + why}", flush=True)
    return alive


print(f"{label}: built with {set_stack(8 << 20) // 1024} KB", flush=True)
at_limit = [survives(1 << 20, f"1024KB-{n}") for n in range(3)]
assert survives(8 << 20, "8192KB"), "does not open even with 8 MB"
low, high = 64 * 1024, 8 << 20
while high - low > STEP:
    middle = (low + high) // 2 // STEP * STEP
    if survives(middle):
        high = middle
    else:
        low = middle
again = [survives(high), survives(high), survives(low), survives(low)]
line = f"{label}: needs {high // 1024} KB of 1024 KB, {1024 - high // 1024} KB spare; at 1024 KB opened {sum(at_limit)} of 3; repeats at {high // 1024}/{low // 1024} KB {again}"
print(line, flush=True)
with open(os.environ.get("GITHUB_STEP_SUMMARY", "/dev/null"), "a") as summary:
    summary.write(f"- {line}\n")
