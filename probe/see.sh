#!/usr/bin/env bash
# Throwaway for spoonjoy-apple#887: runs actions from the Shortcuts app on a GitHub-hosted Mac.
set -uo pipefail
[[ "${RUNNER_ENVIRONMENT:-}" == github-hosted ]] || { echo "Only for a GitHub-hosted Mac"; exit 1; }
t="${RUNNER_TEMP:?}"; out="$t/out"; see="$t/see"; here="$(cd "$(dirname "$0")" && pwd)"; mkdir -p "$out"

ready_home() { # Without ~/Pictures, Apple's shortcut runner can't set up its sandbox: nothing runs and no app's actions are listed.
  mkdir -p ~/Pictures ~/Movies ~/Music ~/Desktop ~/Documents ~/Downloads ~/Public; ls ~
  launchctl kickstart -k "gui/$(id -u)/com.apple.siriactionsd"; echo "restarted its daemon: $?"; pkill -f BackgroundShortcutRunner; sleep 5
}
part() { echo; echo "== $1"; }
S() { PROBE_APP=Shortcuts "$see" "$@"; }
tools() { swiftc -O "$here/see.swift" -o "$see" || exit 1; "$see" trusted || { echo "::error::no Accessibility"; exit 1; }; }
close_shortcuts() { pkill -x Shortcuts; pkill -f BackgroundShortcutRunner; launchctl kickstart -k "gui/$(id -u)/com.apple.siriactionsd"; sleep 5; }
empties() { local n; for n in $(seq 1 "$1"); do open "shortcuts://create-shortcut"; sleep 3; done; sleep 5; S look "$out" empties; close_shortcuts; }
new_shortcut() { # opens the editor on an empty shortcut, past the welcome page
  open "shortcuts://create-shortcut"; sleep 12
  S press Continue; sleep 2; S look "$out" "$1"
}
known() { # app path, its intent's name: does macOS list the app's actions yet?
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f -R "$1"
  codesign -dv "$1" 2>&1 | grep -E "Identifier|Signature"
  ls "$1/Contents/Resources/Metadata.appintents"
  log show --last 5m --style compact --predicate 'process == "linkd" OR process == "siriactionsd" OR process == "Shortcuts"' 2>/dev/null | grep -iE "$2|error|denied|not valid|reject" | cut -c1-300 | tail -40 | tee "$out/link-log.txt"
}
TK="$HOME/Library/Shortcuts/ToolKit"
tools_know() { sqlite3 "file:$TK/Tools-active?mode=ro" .dump 2>/dev/null | grep -c "$1"; }
listed_by_system() { # bundle id: waits until the Shortcuts app's own list of tools has this app
  local round try n
  for round in 1 2 3; do
    for try in $(seq 1 12); do
      n="$(tools_know "$1")"; if (( n > 0 )); then echo "  the list of tools has $1 ($n mentions, round $round, look $try)" | tee -a "$out/results.txt"; return 0; fi; sleep 10
    done
    echo "  round $round: not there yet"; ls -la "$TK/"
    log show --last 3m --style compact --info --debug --predicate 'subsystem == "com.apple.shortcuts" AND category CONTAINS "ool"' 2>/dev/null | cut -c1-420 | tail -40 | tee "$out/toolkit-log-$round.txt"
    (( round == 1 )) || { mv "$TK" "$t/ToolKit-aside-$round"; echo "  moved its list aside, so it's made anew"; }
    launchctl kickstart -k "gui/$(id -u)/com.apple.siriactionsd"; sleep 5; open -a Shortcuts
  done
  echo "  THE LIST OF TOOLS NEVER HAD $1" | tee -a "$out/results.txt"; return 1
}
hunt() { # what to search for, picture name, the words the result must show: the list of actions can take a while to fill
  local try
  for try in 1 2 3 4 5 6 7 8; do
    S find "$1"; if S has "$3" || S shows "$3"; then echo "  LISTED: $3 (look $try)" | tee -a "$out/results.txt"; S look "$out" "$2"; return 0; fi; sleep 10
  done
  echo "  NOT LISTED: $3, after $try looks" | tee -a "$out/results.txt"; S look "$out" "$2"; return 1
}
id_of() { plutil -extract "$1" raw "$t/spec.json.ids"; }
run() { # shortcut's name, picture name
  local pid s=$SECONDS
  : > "$t/said"; shortcuts run "$(id_of "$1")" -o "$t/said" > "$t/run.txt" 2>&1 & pid=$!
  sleep 4; screencapture -x "$out/$2.png"; S around "$out" "$2-around"
  for _ in $(seq 1 45); do kill -0 "$pid" 2>/dev/null || break; sleep 1; done
  if kill -0 "$pid" 2>/dev/null; then echo "  STILL RUNNING after $((SECONDS - s)) s"; screencapture -x "$out/$2-late.png"; S around "$out" "$2-late"; kill "$pid"; fi
  wait "$pid"; echo "RAN $1 | exit $? | $((SECONDS - s)) s | command said: $(cat "$t/run.txt") | handed on: $(cat "$t/said" 2>/dev/null)" | tee -a "$out/results.txt"
}

rehearse() {
  sw_vers; ready_home; tools
  part "build the stand-in"; command -v xcodegen > /dev/null || brew install xcodegen > /dev/null 2>&1
  (cd "$here/standin" && xcodegen generate && xcodebuild -project Standin.xcodeproj -scheme Standin -derivedDataPath "$t/dd" build > "$out/build.log" 2>&1) || { grep -E "error:|FAILED" "$out/build.log"; exit 1; }
  sudo cp -R "$t/dd/Build/Products/Debug/Standin.app" /Applications/; ls /Applications/Standin.app/Contents/Resources
  launchctl setenv SPOONJOY_API_BASE_URL http://localhost:8749
  open -a /Applications/Standin.app; sleep 10
  part "the same app, signed three ways"
  twin Plain app.probe.plain; twin Signed app.probe.signed
  certificate && sudo codesign -f --deep -s "$(cat "$t/identity")" --keychain "$t/see.keychain" /Applications/Signed.app; codesign -dvv /Applications/Signed.app 2>&1 | grep -E "Authority|Team|Signature"
  local a
  for a in Standin Plain Signed; do
    open -a "/Applications/$a.app"; sleep 6; known "/Applications/$a.app" "$a" > "$out/known-$a.txt" 2>&1
    pgrep -lx "$a" || echo "$a DID NOT START"
    osascript -e "tell application \"$a\" to activate" 2>&1; echo "a plain message to $a: $?"
  done
  part "filled in"
  python3 - > "$t/spec.json" <<'J'
import json
spec = {"q text": {"text": "plain words"}}
for name in ("Standin", "Plain", "Signed"):
    spec["q " + name.lower()] = {"app": "app.probe." + name.lower(), "appName": name, "intent": "ReadQuokkaIntent", "day": "2026-12-31"}
spec["q plan"] = {"app": "app.probe.plain", "appName": "Plain", "intent": "PlanQuokkaIntent", "day": "2027-01-01", "params": {"recipe": {"identifier": "stew", "title": {"key": "stew"}, "subtitle": {"key": ""}}, "meal": "lunch"}}
print(json.dumps(spec))
J
  close_shortcuts; empties 6; python3 "$here/shortcuts.py" fill "$t/spec.json"
  run "q text" 09-text
  for a in standin plain signed plan; do run "q $a" "10-$a"; whole_log "$a"; done
  part "closed"; pkill -x Plain; pkill -x Signed; pkill -x Standin; sleep 2
  for a in standin plain signed; do run "q $a" "11-closed-$a"; whole_log "closed-$a"; done
  part "does the list of tools have them now?"
  for a in standin plain signed; do echo "  $a: $(tools_know "app.probe.$a")" | tee -a "$out/results.txt"; done
}
twin() { # the stand-in again under another name, without the sandbox
  sudo cp -R /Applications/Standin.app "/Applications/$1.app"
  local plist="/Applications/$1.app/Contents/Info.plist"
  sudo mv "/Applications/$1.app/Contents/MacOS/Standin" "/Applications/$1.app/Contents/MacOS/$1"
  sudo plutil -replace CFBundleIdentifier -string "$2" "$plist"; sudo plutil -replace CFBundleName -string "$1" "$plist"; sudo plutil -replace CFBundleExecutable -string "$1" "$plist"
  sudo codesign -f --deep -s - "/Applications/$1.app"
}
certificate() { # a throwaway signing certificate, made on this runner and gone with it
  printf '[req]\ndistinguished_name=d\nx509_extensions=e\nprompt=no\n[d]\nCN=See 887\nOU=SEE8870000\n[e]\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=critical,codeSigning\n' > "$t/c.cnf"
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 2 -config "$t/c.cnf" -keyout "$t/c.key" -out "$t/c.pem" 2>/dev/null
  /usr/bin/openssl pkcs12 -export -inkey "$t/c.key" -in "$t/c.pem" -out "$t/c.p12" -passout pass:see
  security create-keychain -p see "$t/see.keychain"; security unlock-keychain -p see "$t/see.keychain"
  security import "$t/c.p12" -k "$t/see.keychain" -P see -A; security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k see "$t/see.keychain" > /dev/null
  security list-keychains -d user -s "$t/see.keychain" login.keychain
  sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain "$t/c.pem"
  security find-identity -p codesigning "$t/see.keychain" | awk '/See 887/ {print $2; exit}' > "$t/identity"; echo "identity: $(cat "$t/identity")"; [[ -s "$t/identity" ]]
}
whole_log() {
  log show --last 25s --style compact --info --debug --predicate 'process IN {"linkd","tccd","appleeventsd","amfid","syspolicyd","launchservicesd","Standin","Plain","Signed"} OR (process == "kernel" AND eventMessage CONTAINS "deny") OR (process == "BackgroundShortcutRunner" AND subsystem == "com.apple.appintents")' 2>/dev/null > "$out/log-$1.txt"
  grep -iE "appleevent|deny|denied|LNConnection|not permitted|-1743|-600|-609|reject|unauthor" "$out/log-$1.txt" | cut -c1-420 | head -25
}
[[ "$1" == rehearse ]] || source "$here/walk.sh"
"$1"
