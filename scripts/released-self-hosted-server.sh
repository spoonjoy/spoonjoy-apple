#!/bin/bash
# Prints the spoonjoy-v2 commit that ghcr.io/spoonjoy/spoonjoy:latest was built from: the server people who host
# Spoonjoy themselves get when they pull it. A fixed commit kept a build fault for days after spoonjoy-v2 had fixed it
# (#712). The image names its version YYYY.MM.DD-<short commit> (spoonjoy-v2's self-host-image.yml).
#
# Usage: released-self-hosted-server.sh     (reads the public image with no login; `gh` needs GH_TOKEN)
set -euo pipefail

image="spoonjoy/spoonjoy"
registry="https://ghcr.io"
index="application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json"
manifest="application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json"

read_url() { curl -fsSL --retry 4 --retry-delay 5 --retry-all-errors --max-time 60 "$@"; }

token="$(read_url "$registry/token?scope=repository:$image:pull" | jq -er .token)"
registry_read() { read_url -H "Authorization: Bearer $token" -H "Accept: $2" "$registry/v2/$image/$1"; }

platform="$(registry_read manifests/latest "$index" | jq -er 'first(.manifests[] | select(.platform.os == "linux")).digest')"
config="$(registry_read "manifests/$platform" "$manifest" | jq -er .config.digest)"
version="$(registry_read "blobs/$config" "*/*" | jq -er '.config.Labels["org.opencontainers.image.version"]')"

if [[ ! "$version" =~ ^[0-9]{4}\.[0-9]{2}\.[0-9]{2}-([0-9a-f]{7,40})$ ]]; then
  echo "::error::$registry/$image:latest has the version '$version', which names no commit" >&2
  exit 1
fi
sha="$(gh api "repos/spoonjoy/spoonjoy-v2/commits/${BASH_REMATCH[1]}" --jq .sha)"
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || { echo "::error::GitHub gave no commit for Spoonjoy $version" >&2; exit 1; }

echo "Spoonjoy $version, commit $sha" >&2
echo "$sha"
