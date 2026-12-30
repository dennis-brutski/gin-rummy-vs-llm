#!/usr/bin/env bash
# Builds and signs the APK of the version in app/pubspec.yaml and puts it into a draft release on GitHub. Run it on the
# version's tag; docs/releasing.md has the steps before and after.
# bash tool/release.sh [--dry-run]    --dry-run: only build and check the APK of the last commit; needs no tag and no key
set -euo pipefail

# The SHA-256 of the release key's certificate, 64 lower-case hex digits. No secret: every APK shows it.
KEY_FINGERPRINT=ec74debfef7db8ef8fc4e5eefa10215c1605de1ab4fd285d3a6b418821d51d89

app=dev.ginrummy.gin_app
# Native parts the app never runs (hooks in app/pubspec.yaml).
left_out='libLiteRtLm|libGemmaModelConstraintProvider|libwebgpu_dawn|libggml-vulkan'

say() { echo "release.sh: $1"; }
fail() { echo "No release: $1" >&2; exit 1; }

dry=
case "$#:${1:-}" in
  0:) ;;
  1:--dry-run) dry=1 ;;
  *) fail "usage: release.sh [--dry-run]" ;;
esac
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

for command in flutter unzip gzip sha256sum; do command -v "$command" >/dev/null || fail "$command is not installed"; done
sdk="${ANDROID_HOME:-$HOME/Android/Sdk}/build-tools"
tools="$sdk/$(ls "$sdk" 2>/dev/null | sort -V | tail -n 1)"
[ -x "$tools/apksigner" ] && [ -x "$tools/aapt2" ] || fail "no Android build-tools in $sdk"

# The version line of app/pubspec.yaml at a commit.
version_at() { git show "$1:app/pubspec.yaml" | sed -n 's/^version: *//p'; }
commit="$(git rev-parse HEAD)"
full="$(version_at "$commit")"
[[ "$full" =~ ^[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+$ ]] || fail "the version in app/pubspec.yaml must look like 0.1.0+1, not \"$full\""
version="${full%+*}"
number="${full#*+}"
tag="v$version"
key="$root/app/android/key.properties"

if [ -n "$dry" ]; then
  say "dry run: no look at the tag, GitHub or the key"
  [ -z "$(git status --porcelain --untracked-files=no)" ] || say "your uncommitted changes are not in this APK"
else
  command -v gh >/dev/null || fail "gh is not installed"
  [ -z "$(git status --porcelain --untracked-files=no)" ] || fail "commit or undo your changes first"
  [ "$(git rev-parse -q --verify "refs/tags/$tag^{commit}" || true)" = "$commit" ] || fail "$tag is not on this commit"
  remote="$(git ls-remote origin "refs/tags/$tag" "refs/tags/$tag^{}")" || fail "GitHub did not answer"
  # The second line is the commit of an annotated tag.
  [ "$(tail -n 1 <<<"$remote" | cut -f 1)" = "$commit" ] || fail "$tag on GitHub is missing or another commit: push the tag first"
  git fetch -q origin master || fail "GitHub did not answer"
  git merge-base --is-ancestor "$commit" FETCH_HEAD || fail "$tag is not in master"
  checks="$(gh api "repos/{owner}/{repo}/commits/$commit/check-runs" --jq '.check_runs[] | "\(.status) \(.conclusion)"')" ||
    fail "GitHub did not answer"
  [ -n "$checks" ] || fail "no checks ran on GitHub for this commit"
  if grep -qv '^completed ' <<<"$checks"; then fail "GitHub's checks are still running"; fi
  if grep -qvE '^completed (success|skipped|neutral)$' <<<"$checks"; then fail "GitHub's checks failed"; fi
  releases="$(gh release list --limit 1000 --json tagName --jq '.[].tagName')" || fail "GitHub did not answer"
  if grep -qxF "$tag" <<<"$releases"; then fail "$tag already has a release, maybe a draft"; fi
  [ -f "$key" ] || fail "app/android/key.properties is missing (docs/releasing.md)"
  [ -n "$KEY_FINGERPRINT" ] || fail "KEY_FINGERPRINT in tool/release.sh is empty (docs/releasing.md)"
fi

# Android refuses an update whose number is not higher.
if last="$(git describe --tags --abbrev=0 --match 'v*' "$commit^" 2>/dev/null)"; then
  before="$(version_at "$last")"
  if [ "$number" -le "${before#*+}" ]; then
    reason="$last had the number ${before#*+}: raise the number after the + in app/pubspec.yaml"
    if [ -n "$dry" ]; then say "before a release, $reason"; else fail "$reason"; fi
  fi
fi

# A fresh copy of the commit, so that nothing uncommitted gets in. It has a link to the key's file, never a copy.
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
# Gradle's daemon needs some seconds to notice Ctrl+C, and until then it makes the removed folder again.
stop() {
  trap '' INT TERM
  say "stopping, takes 10 seconds"
  rm -rf "$tmp" || true
  sleep 10
  exit 130
}
trap stop INT TERM
git clone -q --shared --no-checkout "$root" "$tmp/src"
git -C "$tmp/src" checkout -q --detach "$commit"
if [ -f "$key" ]; then ln -s "$key" "$tmp/src/app/android/key.properties"; fi
say "building $full"
(cd "$tmp/src/app" && flutter pub get --enforce-lockfile &&
  flutter build apk --release --no-pub --target-platform android-arm64) || fail "the build failed"
apk="$tmp/src/app/build/app/outputs/flutter-apk/app-release.apk"

problems=()
badging="$("$tools/aapt2" dump badging "$apk")" || fail "the APK could not be read"
grep -q "^package: name='$app' versionCode='$number' versionName='$version' " <<<"$badging" ||
  problems+=("it is not version $full of $app")
libs="$(unzip -Z1 "$apk" 'lib/*')" || fail "the APK has no native parts"
other="$(grep -v '^lib/arm64-v8a/' <<<"$libs" | cut -d / -f 2 | sort -u | tr '\n' ' ')" || true
[ -z "$other" ] || problems+=("it has parts for ${other% }")
unused="$(grep -oE "($left_out)\.so" <<<"$libs" | sort -u | tr '\n' ' ')" || true
[ -z "$unused" ] || problems+=("it has unused parts: ${unused% }")
grep -qx 'lib/arm64-v8a/libllama.so' <<<"$libs" || problems+=("libllama.so is missing")
notices="$(unzip -p "$apk" assets/flutter_assets/NOTICES.Z | gzip -dc | tr -d '\0')" || notices=
for text in 'llama.cpp' 'SIL OPEN FONT LICENSE'; do
  grep -qF "$text" <<<"$notices" || problems+=("its licence texts lack \"$text\"")
done
signed="$("$tools/apksigner" verify --print-certs "$apk" | sed -n 's/.*certificate SHA-256 digest: *//p' | sort -u)" || signed=
if [ -z "$KEY_FINGERPRINT" ] || [ "$signed" != "$KEY_FINGERPRINT" ]; then
  if [ -n "$dry" ]; then
    say "not signed with the release key, but with ${signed:-none}"
  else
    problems+=("it is not signed with the release key")
  fi
fi

out="$root/app/build/release"
name="gin-rummy-vs-local-ai-$version.apk"
if [ ${#problems[@]} -gt 0 ]; then
  list="$(printf '; %s' "${problems[@]}")"
  fail "the APK is wrong ($(($(wc -c <"$apk") / 1000000)) MB): ${list:2}"
fi
mkdir -p "$out"
cp "$apk" "$out/$name"
(cd "$out" && sha256sum "$name" >"$name.sha256")
say "app/build/release/$name, $(($(wc -c <"$out/$name") / 1000000)) MB"
if [ -n "$dry" ]; then
  say "dry run: nothing was put on GitHub"
  exit
fi
gh release create "$tag" --draft --verify-tag --title "$tag" --generate-notes "$out/$name" "$out/$name.sha256" ||
  fail "GitHub did not take the draft; look at the releases page before you try again"
say "Try the APK from the draft on the phone. Rewrite the notes, then publish."
