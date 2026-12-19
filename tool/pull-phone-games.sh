#!/usr/bin/env bash
# Copies the games played on the phone into train/phone/, replacing the files there: they only grow,
# so the newest copy holds everything. Needs adb, and the phone connected over USB or wireless debugging.
set -euo pipefail
logs=/sdcard/Android/data/dev.ginrummy.gin_app/files/logs

fail() { echo "Could not fetch the games: $1" >&2; exit 1; }
# The last line of adb's output: its reason, without the lines about starting its server.
reason() { echo "${1##*$'\n'}"; }

command -v adb >/dev/null || fail "adb is not installed"
if ! state="$(adb get-state 2>&1)"; then
  case "$state" in
    *"no devices"*) fail "no phone connected" ;;
    *) fail "the phone is not ready ($(reason "$state"))" ;;
  esac
fi
adb shell "[ -d $logs ]" </dev/null >/dev/null 2>&1 || fail "no logs folder on the phone yet"

# Pull aside first, so a broken pull never damages the files fetched before.
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
pulled="$(adb pull "$logs" "$tmp" 2>&1)" || fail "$(reason "$pulled")"
shopt -s nullglob
files=("$tmp"/logs/*)
[ ${#files[@]} -gt 0 ] || fail "no games in the logs folder yet"

out="$(cd "$(dirname "$0")/.." && pwd)/train/phone"
mkdir -p "$out"
cp "${files[@]}" "$out/"
fetched=""
for f in "${files[@]}"; do
  fetched+="${fetched:+, }${f##*/} ($(($(wc -c <"$f"))) bytes)"
done
echo "Fetched into train/phone/: $fetched"
