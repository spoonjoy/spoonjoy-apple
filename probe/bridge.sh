#!/usr/bin/env bash
# Throwaway for spoonjoy-apple#566: carries instructions from the branch probe/walk-566-in to the running test, and its
# answers to probe/walk-566-out, until the test ends. Neither branch holds code, and the answers hold no password.
#   bridge.sh <walk folder> <file that appears when the test has ended>
set -uo pipefail
walk="$1"; ended="$2"
work="$(mktemp -d)"; answers="$work/answers"
url="https://x-access-token:${GH_TOKEN}@github.com/${GITHUB_REPOSITORY}.git"
git init -q "$work/orders"; git init -q -b out "$answers"
git -C "$answers" config user.name walk; git -C "$answers" config user.email walk@users.noreply.github.com
sent=0
carry() {
  local file name
  for file in "$walk"/out/*.done; do
    [[ -e "$file" ]] || continue
    name="$(basename "$file" .done)"
    [[ -e "$answers/$name.txt" ]] && continue
    cp "$walk/out/$name.jpg" "$walk/out/$name.txt" "$answers/"
    git -C "$answers" add -A; git -C "$answers" commit -q -m "$name"; sent=1
  done
  if [[ "$sent" == 1 ]]; then git -C "$answers" push -q -f "$url" out:refs/heads/probe/walk-566-out 2>/dev/null && sent=0; fi
}
while [[ ! -e "$ended" ]]; do
  carry
  if git -C "$work/orders" fetch -q --depth 1 "$url" probe/walk-566-in 2>/dev/null; then
    while IFS= read -r name; do
      [[ "$name" =~ ^[a-z]+-[0-9]+\.txt$ && ! -e "$walk/in/$name" ]] || continue
      git -C "$work/orders" show "FETCH_HEAD:$name" > "$walk/in/.$name" && mv "$walk/in/.$name" "$walk/in/$name"
    done < <(git -C "$work/orders" ls-tree --name-only FETCH_HEAD)
  fi
  sleep 2
done
carry
