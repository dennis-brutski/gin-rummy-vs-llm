#!/usr/bin/env bash
# The repo's checks: analyze and test every package that exists, all packages at the same time. `check.sh get` fetches packages instead;
# `check.sh test engine/test/melds_test.dart` runs one test file (path from the repo root).
# FLUTTER_ROOT set: the Flutter tool and Dart run straight from that SDK, which may be read-only
# (the factory's sandbox); `flutter precache --universal --linux --android` must have filled its cache once.
# Flutter's test and analyze run with --no-pub: its hidden pub get retries pub.dev forever behind a sandbox proxy
# that refuses it (agents' commands). `check.sh get` fetches packages once, where there is network.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
# The analyzer hangs when it cannot write its state under $HOME.
if ! { mkdir -p "$HOME/.dartServer" && [ -w "$HOME/.dartServer" ]; } 2>/dev/null; then
  export HOME="$root/.home"; mkdir -p "$HOME"
fi
if [ -n "${FLUTTER_ROOT:-}" ]; then
  export FLUTTER_ALREADY_LOCKED=true
  dart() { "$FLUTTER_ROOT/bin/cache/dart-sdk/bin/dart" "$@"; }
  flutter() { "$FLUTTER_ROOT/bin/cache/dart-sdk/bin/dart" \
    --packages="$FLUTTER_ROOT/packages/flutter_tools/.dart_tool/package_config.json" \
    "$FLUTTER_ROOT/bin/cache/flutter_tools.snapshot" --no-version-check --suppress-analytics "$@"; }
fi
if [ "${1:-}" = test ]; then
  f="${2:?usage: check.sh test <package>/test/<file>}"
  cd "$root/${f%%/*}"
  tool=dart; nopub=(); grep -q 'sdk: flutter' pubspec.yaml && tool=flutter nopub=(--no-pub)
  $tool test "${nopub[@]}" "${f#*/}"
  exit
fi
if [ "${1:-}" = get ]; then
  for pkg in engine llm llm_llamadart app; do
    [ -f "$root/$pkg/pubspec.yaml" ] || continue
    cd "$root/$pkg"
    tool=dart; grep -q 'sdk: flutter' pubspec.yaml && tool=flutter
    $tool pub get
    # Native-asset hooks (llamadart) download runtimes on the first build; do it here, where there is network.
    if [ $tool = flutter ] && [ -d test ]; then flutter test --plain-name=__warm_native_assets__ || true; fi
  done
  exit
fi

# Analyze and test one package.
check_package() {
  cd "$root/$1"
  local tool=dart nopub=()
  grep -q 'sdk: flutter' pubspec.yaml && tool=flutter nopub=(--no-pub)
  $tool analyze --fatal-infos "${nopub[@]}"
  # The packages share the CPU, so a test takes longer than alone: three times the default limit.
  if [ -d test ]; then $tool test "${nopub[@]}" --timeout 3x; fi
}

# train/: plain-Python tests, and a syntax check of every file (writes nothing, needs no torch).
check_train() {
  cd "$root"
  python3 -B -m unittest discover -s train/tests -p '*_test.py' -t train
  python3 -B - <<'EOF'
import ast, pathlib
for path in sorted(pathlib.Path('train').rglob('*.py')):
    if '.venv' in path.parts:
        continue
    ast.parse(path.read_text(encoding='utf-8'), filename=str(path))
EOF
}

# Every package's checks run at the same time; each one's output is printed whole when all are done.
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
names=() pids=()
for pkg in engine llm llm_llamadart app; do
  [ -f "$root/$pkg/pubspec.yaml" ] || continue
  (set -e; check_package "$pkg") >"$out/$pkg" 2>&1 &
  names+=("$pkg") pids+=($!)
done
if [ -d "$root/train" ]; then
  (set -e; check_train) >"$out/train" 2>&1 &
  names+=(train) pids+=($!)
fi
failed=()
for i in "${!pids[@]}"; do
  if wait "${pids[$i]}"; then result=passed; else result=FAILED; failed+=("${names[$i]}"); fi
  echo "=== ${names[$i]}: $result ==="
  cat "$out/${names[$i]}"
done
if [ ${#failed[@]} -gt 0 ]; then
  echo "check.sh: failed: ${failed[*]}" >&2
  exit 1
fi
