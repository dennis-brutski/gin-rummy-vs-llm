#!/usr/bin/env bash
# Compiles the bridge, the contest's base code and the winning bot MARJJ for
# engine/bin/contest_vs.dart. Their code has no licence that lets us copy it, so
# it stays outside this repo:
#   git clone https://github.com/tneller/gin-rummy-eaai REPOS/gin-rummy-eaai
#   git clone https://github.com/aqibahm/MARJJ REPOS/MARJJ
#   bash tool/contest/build.sh REPOS OUT
set -euo pipefail
repos="${1:?usage: build.sh REPOS OUT}" out="${2:?usage: build.sh REPOS OUT}"
here="$(cd "$(dirname "$0")" && pwd)"
src="$(mktemp -d)"
trap 'rm -rf "$src"' EXIT
cp "$repos"/gin-rummy-eaai/ginrummy/*.java "$here/Bridge.java" "$src"
# MARJJ comes without the package line.
{ echo 'package ginrummy;'; cat "$repos/MARJJ/MARJJ_v5-1.java"; } >"$src/MARJJ_v5.java"
mkdir -p "$out"
javac -nowarn -d "$out" "$src"/*.java
