#!/usr/bin/env bash
# Puts games that tool/pull-phone-games.sh fetched back on the phone, for example after the app was uninstalled. Only
# into an app without games, so nothing is ever replaced.
# bash tool/push-phone-games.sh <folder> [--app <application id>]
set -euo pipefail

fail() { echo "Could not put the games back: $1" >&2; exit 1; }
# The last line of adb's output: its reason, without the lines about starting its server.
reason() { echo "${1##*$'\n'}"; }

app=dev.ginrummy.gin_app
if [ $# = 3 ] && [ "$2" = --app ]; then app=$3; elif [ $# != 1 ]; then app=; fi
if [[ "${1:-}" = -* || ! "$app" =~ ^[A-Za-z0-9_.]+$ ]]; then
  fail "usage: push-phone-games.sh <folder> [--app <application id>]"
fi
from=$1
logs=/sdcard/Android/data/$app/files/logs

files=()
for name in decisions.jsonl finished_games.jsonl current_game.json; do
  if [ -s "$from/$name" ]; then files+=("$name"); fi
done
[ ${#files[@]} -gt 0 ] || fail "no games in $from"

command -v adb >/dev/null || fail "adb is not installed"
if ! state="$(adb get-state 2>&1)"; then
  case "$state" in
    *"no devices"*) fail "no phone connected" ;;
    *) fail "the phone is not ready ($(reason "$state"))" ;;
  esac
fi
# The app makes the folder when it starts. One made here would belong to somebody else.
adb shell "[ -d $logs ]" </dev/null >/dev/null 2>&1 || fail "start the app once, then try again"
adb shell "am force-stop $app" </dev/null >/dev/null 2>&1 || fail "the app could not be stopped"
# "none" only when the phone looked: a lost connection must not count as an app without games.
found="$(adb shell "if [ -s $logs/decisions.jsonl ] || [ -s $logs/finished_games.jsonl ] || [ -s $logs/current_game.json ]; then echo games; else echo none; fi" </dev/null 2>&1 | tr -d '\r')" || true
case "$found" in
  none) ;;
  games) fail "the app already has games" ;;
  *) fail "the phone did not answer ($(reason "$found"))" ;;
esac

# Under other names first, so a lost connection leaves nothing that stops a second try.
put="" rename=""
for name in "${files[@]}"; do
  pushed="$(adb push "$from/$name" "$logs/$name.part" 2>&1)" || fail "$(reason "$pushed")"
  size=$(($(wc -c <"$from/$name")))
  there="$(adb shell "wc -c < $logs/$name.part" </dev/null 2>/dev/null | tr -d '[:space:]')" || true
  [ "$there" = "$size" ] || fail "$name did not arrive whole"
  put+="${put:+, }$name ($size bytes)"
  rename+="${rename:+ && }mv $logs/$name.part $logs/$name"
done
adb shell "$rename" </dev/null >/dev/null 2>&1 || fail "the files could not be renamed on the phone"
echo "Put back: $put"
