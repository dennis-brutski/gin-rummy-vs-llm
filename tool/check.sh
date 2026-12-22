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

# Every package's checks run at the same time. When one finishes, its result is printed: after its whole output if it
# passed; if it failed, its output is printed at the very end, because the factory keeps only the end of a failed check.
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
# Each package writes "<name> <exit code>" here when it finishes.
mkfifo "$out/finished"
exec 3<>"$out/finished"

# Run a package's checks in the background: start <name> <command...>.
start() {
  names+=("$1")
  (
    set +e
    (set -e; "${@:2}") >"$out/$1" 2>&1 3>&-
    echo "$1 $?" >&3
  ) &
}

names=()
SECONDS=0
for pkg in engine llm llm_llamadart app; do
  [ -f "$root/$pkg/pubspec.yaml" ] || continue
  start "$pkg" check_package "$pkg"
done
if [ -d "$root/train" ]; then start train check_train; fi
list="$(printf ', %s' "${names[@]}")"
echo "check.sh: checking ${list:2}"

declare -A code=()
for _ in "${names[@]}"; do
  read -r name status <&3
  code[$name]=$status
  running=""
  for n in "${names[@]}"; do [ -n "${code[$n]:-}" ] || running+=", $n"; done
  if [ "$status" = 0 ]; then result=passed; cat "$out/$name"; else result=FAILED; fi
  echo "=== $name: $result (${SECONDS}s)${running:+, still running: ${running:2}} ==="
done

failed=()
for name in "${names[@]}"; do
  [ "${code[$name]}" != 0 ] || continue
  failed+=("$name")
  echo "=== $name: output ==="
  cat "$out/$name"
done
if [ ${#failed[@]} -gt 0 ]; then
  echo "check.sh: failed: ${failed[*]}" >&2
  exit 1
fi
