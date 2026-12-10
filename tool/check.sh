#!/usr/bin/env bash
# The repo's checks: analyze and test every Dart package that exists. `check.sh get` fetches packages instead.
# DART overrides the dart binary (the factory points it at the SDK binary, as the flutter wrapper writes to its cache).
set -euo pipefail
dart="${DART:-dart}"
root="$(cd "$(dirname "$0")/.." && pwd)"
for pkg in engine llm llm_llamadart; do
  [ -f "$root/$pkg/pubspec.yaml" ] || continue
  cd "$root/$pkg"
  if [ "${1:-}" = get ]; then
    "$dart" pub get
  else
    "$dart" analyze --fatal-infos
    if [ -d test ]; then "$dart" test; fi
  fi
done
