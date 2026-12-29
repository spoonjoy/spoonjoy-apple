#!/usr/bin/env bash
set -uo pipefail
# Runs each release's own upload script on a working Spoonjoy and on broken copies of it. Only Apple's side is faked:
# the kit, the packaging and the version number. An "upload" line means the app would have gone to App Store Connect.
[[ "${RUNNER_ENVIRONMENT:-}" == "github-hosted" ]] || { echo "only on a Mac GitHub hosts"; exit 1; }

HERE="$(cd "$(dirname "$0")" && pwd)"
WORK="$RUNNER_TEMP/see-work"
OUT="$RUNNER_TEMP/see-out/829"
mkdir -p "$WORK/apps/works" "$OUT"
ENTITLEMENTS="$GITHUB_WORKSPACE/upload-new/Apps/Spoonjoy/macOS/SpoonjoyMac.entitlements"

build() {
  cd "$GITHUB_WORKSPACE/upload-new" || exit 1
  xcodebuild -project Spoonjoy.xcodeproj -scheme "Spoonjoy macOS" -configuration Release -destination 'generic/platform=macOS' \
    -derivedDataPath "$WORK/derived" ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build > "$OUT/build.log" 2>&1 || { tail -40 "$OUT/build.log"; exit 1; }
  ditto "$WORK/derived/Build/Products/Release/Spoonjoy.app" "$WORK/apps/works/Spoonjoy.app" || exit 1
  codesign --force --sign - --entitlements "$ENTITLEMENTS" "$WORK/apps/works/Spoonjoy.app"
}

# A copy of the real app with its program replaced, and an ID of its own so no two copies share a sandbox folder.
broken() {
  local name="$1" flag="$2" app="$WORK/apps/$1/Spoonjoy.app" program
  mkdir -p "$WORK/apps/$name"
  ditto "$WORK/apps/works/Spoonjoy.app" "$app" || exit 1
  program="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app/Contents/Info.plist")"
  if [[ "$flag" == MISSING_LIBRARY ]]; then
    echo 'public func part() {}' > "$WORK/part.swift"
    swiftc -emit-library -emit-module -module-name Part -o "$WORK/libPart.dylib" -emit-module-path "$WORK/Part.swiftmodule" "$WORK/part.swift" || exit 1
    printf 'import Part\npart()\nwhile true { }\n' > "$WORK/main.swift"
    swiftc -I "$WORK" -L "$WORK" -lPart -o "$app/Contents/MacOS/$program" "$WORK/main.swift" || exit 1
    install_name_tool -change "$(otool -D "$WORK/libPart.dylib" | tail -1)" /nowhere/libPart.dylib "$app/Contents/MacOS/$program" || exit 1
  else
    swiftc -parse-as-library -D "$flag" -o "$app/Contents/MacOS/$program" "$HERE/broken.swift" || exit 1
  fi
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier app.spoonjoy.trial.$name" "$app/Contents/Info.plist"
  codesign --force --sign - --entitlements "$ENTITLEMENTS" "$app" || exit 1
}

# try <old|new> <app> [without-check]
try() {
  local release="$1" name="$2" without="${3:-}" dir="$WORK/try/$1-$2${3:+-$3}" log="$OUT/$1-$2${3:+-$3}.log" sha status before after
  mkdir -p "$dir/source/scripts" "$dir/source/distribution" "$dir/control"
  ditto "$GITHUB_WORKSPACE/upload-$release/scripts" "$dir/control/scripts"
  [[ -z "$without" ]] || rm "$dir/control/scripts/open-mac-app.sh"
  printf '#!/bin/sh\necho 1.0\n' > "$dir/control/scripts/next-app-version.sh"
  printf '#!/bin/sh\n' > "$dir/source/scripts/check-apple-distribution-kit.sh"
  cat > "$dir/source/scripts/package-mac-app-store.sh" <<'SH'
#!/usr/bin/env bash
set -e
mkdir -p "$SPOONJOY_MAC_SOURCE_ROOT/build/apple/mac/app-store" "$SPOONJOY_MAC_SOURCE_ROOT/build/apple/mac/Spoonjoy.xcarchive/Products/Applications"
ditto "$TRIAL_APP" "$SPOONJOY_MAC_SOURCE_ROOT/build/apple/mac/Spoonjoy.xcarchive/Products/Applications/Spoonjoy.app"
touch "$SPOONJOY_MAC_SOURCE_ROOT/build/apple/mac/app-store/Spoonjoy.pkg"
SH
  cat > "$dir/source/scripts/apple-distribution-kit.sh" <<'SH'
#!/usr/bin/env bash
case "$*" in
  *altool-upload*) echo upload >> "$CALLS"; echo '{}' ;;
  *"--path /v1/apps "*) echo '{"result":{"data":[{"id":"1"}]}}' ;;
  *) echo '{"result":{"data":[{"id":"b7","attributes":{"version":"7","processingState":"VALID"}}]}}' ;;
esac
SH
  chmod +x "$dir"/source/scripts/*.sh "$dir/control/scripts/next-app-version.sh"
  echo '{"team":{"providerPublicId":"p"}}' > "$dir/source/distribution/apple-distribution.json"
  : > "$dir/key.p8"
  jq -n --arg key "$dir/key.p8" '{keyId: "k", issuerId: "i", privateKeyPath: $key}' > "$dir/config.json"
  git -C "$dir/source" init -q
  git -C "$dir/source" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m t
  sha="$(git -C "$dir/source" rev-parse HEAD)"

  sleep 3600 &
  before=$!
  CALLS="$dir/calls" TRIAL_APP="$WORK/apps/$name/Spoonjoy.app" KIT_WHY=trial SPOONJOY_MAC_SOURCE_ROOT="$dir/source" \
    SPOONJOY_MAC_SOURCE_SHA="$sha" SPOONJOY_MAC_BUILD_NUMBER=7 APPLE_DISTRIBUTION_KIT_CONFIG="$dir/config.json" \
    SPOONJOY_MAC_ARTIFACT_DIR="$dir/artifacts" bash "$dir/control/scripts/ci-publish-mac-app-store.sh" > "$log" 2>&1
  status=$?
  after="ended"; kill -0 "$before" 2>/dev/null && after="still running"
  kill "$before" 2>/dev/null
  {
    printf '| %s | %s | %s | %s | %s | %s | %s |\n' "$release" "$name${without:+, check removed}" "$status" \
      "$([[ -f "$dir/calls" ]] && echo yes || echo no)" \
      "$([[ -f "$dir/artifacts/mac-app-store-publish-summary.json" ]] && echo yes || echo no)" "$after" \
      "$(grep -E '^[0-9]+s: (FAILED|.*showed a window)|^ci-publish-mac-app-store failed' "$log" | tail -2 | tr '\n' ' ')"
  } | tee -a "$OUT/results.md"
}

build
broken gone GONE
broken crash CRASH
broken crash-later CRASH_LATER
broken no-window NO_WINDOW
broken freeze FREEZE
broken missing-library MISSING_LIBRARY

{
  echo '| Release | App | Exit | Uploaded | Can be recorded | Bystander process | What the script said |'
  echo '| --- | --- | --- | --- | --- | --- | --- |'
} > "$OUT/results.md"
for name in works gone crash crash-later no-window freeze missing-library; do
  try old "$name"
  try new "$name"
done
try new works without-check
cat "$OUT/results.md" >> "$GITHUB_STEP_SUMMARY"
