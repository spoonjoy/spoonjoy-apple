#!/usr/bin/env bash
set -euo pipefail

# Opens a signed Mac app and passes only if it shows a window, stays open, and quits when asked.
# Usage: open-mac-app.sh <path to .app> <directory for what a failure leaves behind>
#
# macOS won't open an App Store build that didn't come from the App Store, so this opens a copy signed for this Mac
# alone. The copy keeps the compiled code, the sandbox and the hardened runtime. It loses the provisioning profile and
# the entitlements only a profile can grant: push, associated domains and Sign in with Apple.

APP="${1:?usage: open-mac-app.sh <app> <output directory>}"
OUT="${2:?usage: open-mac-app.sh <app> <output directory>}"
SCRIPTS="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

rm -rf "$OUT"
mkdir -p "$OUT"
copy="$OUT/$(basename "$APP")"
trap 'rm -rf "$copy" "$OUT/open-mac-app"' EXIT
ditto "$APP" "$copy"
rm -f "$copy/Contents/embedded.provisionprofile"
codesign -d --entitlements - --xml "$APP" 2>/dev/null | python3 -c '
import plistlib, sys
kept = {key: value for key, value in plistlib.loads(sys.stdin.buffer.read()).items() if key.startswith("com.apple.security.")}
plistlib.dump(kept, sys.stdout.buffer)
' > "$OUT/entitlements.plist"
codesign --force --sign - --options runtime --entitlements "$OUT/entitlements.plist" "$copy"

swiftc -o "$OUT/open-mac-app" "$SCRIPTS"/open-mac-app/*.swift
"$OUT/open-mac-app" "$copy" "$OUT"
