#!/usr/bin/env bash
set -euo pipefail

# Prints the version number the next build carries, and makes xcodebuild build with it.
#
#   scripts/next-app-version.sh SOURCE_ROOT BUNDLE_ID ASC_CONFIG SIGNING_XCCONFIG
#
# Apple closes a version number once it approves it, so a project that keeps its own stops publishing after one
# release (error 90186; #505 and #554 raised the number by hand). apple-distribution-kit answers the project's own
# number while Apple still takes it, and the next one up after that (1.3.1, then 1.3.2).
#
# The number goes into the signing xcconfig that the package scripts already pass to xcodebuild, where it wins over
# every target's own setting. So it also reaches a rollback to a commit whose package script predates this.

CONTROL_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

fail() {
  printf 'next-app-version failed: %s\n' "$1" >&2
  exit 1
}

[[ $# -eq 4 ]] || fail "usage: next-app-version.sh SOURCE_ROOT BUNDLE_ID ASC_CONFIG SIGNING_XCCONFIG"
source_root="$1"
bundle_id="$2"
asc_config="$3"
xcconfig="$4"

[[ -f "$xcconfig" ]] || fail "the signing xcconfig does not exist, so nothing would carry the number to xcodebuild: $xcconfig"
number='^[0-9]+(\.[0-9]+)*$'
project="$(sed -nE 's/^[[:space:]]*MARKETING_VERSION = ([^;]+);[[:space:]]*$/\1/p' "$source_root/Spoonjoy.xcodeproj/project.pbxproj" | sort -u)"
[[ "$project" =~ $number ]] || fail "expected one MARKETING_VERSION in Spoonjoy.xcodeproj, found: ${project:-none}"

version="$("$CONTROL_ROOT/scripts/apple-distribution-kit.sh" store next-version \
  --bundle-id "$bundle_id" --project "$project" --config "$asc_config")" \
  || fail "the kit could not work out the next version number after $project"
[[ "$version" =~ $number ]] || fail "the kit gave no next version number after $project: ${version:-nothing}"

printf '\n// From scripts/next-app-version.sh: the project says %s.\nMARKETING_VERSION = %s\n' "$project" "$version" >> "$xcconfig"
printf '%s\n' "$version"
