#!/usr/bin/env bash
# Fetches Gin Against the House at one commit into source/ next to this script
# and builds our bridge to it (bridge.rs) there, for `gin-bot match --vs house`.
# Needs git, Rust (cargo and rustc) and, the first time, the network. Run it
# again after a change to bridge.rs: that takes seconds.
set -euo pipefail
repo=https://github.com/QuinnLott/gin-against-the-house
commit=dd74715 # houseCommit in house_player.dart

missing=0
for program in git cargo rustc; do
  if ! command -v "$program" >/dev/null; then
    echo "build.sh: $program is missing" >&2
    missing=1
  fi
done
if [ "$missing" = 1 ]; then
  echo "Install git with your system's packages and Rust from https://rustup.rs, then run this again." >&2
  exit 1
fi

cd "$(dirname "${BASH_SOURCE[0]}")"

# Without its own .git, git would answer for the repo around it.
is_fetched() {
  [ -e source/.git ] && [[ "$(git -C source rev-parse HEAD)" == "$commit"* ]]
}
if ! is_fetched; then
  # In a folder of its own until it is complete, so that a stop in between
  # leaves nothing half done. The files of other commits are not fetched.
  rm -rf source.new
  git clone --filter=blob:none --no-checkout "$repo" source.new
  git -C source.new checkout --quiet --detach "$commit"
  rm -rf source
  mv source.new source
fi

mkdir -p source/src/bin
# Only if it changed: cargo goes by the time of the file.
cmp -s bridge.rs source/src/bin/bridge.rs || cp bridge.rs source/src/bin/bridge.rs
cd source
# The user's own settings may name another target or folder. Named here, both are
# known: cargo builds for this computer, into target/$host/release/.
host=$(rustc -vV | sed -n 's/^host: //p')
cargo build --release --bin bridge --target "$host" --target-dir target
# Where HousePlayer looks for it.
mkdir -p target/release
cp -f "target/$host/release/bridge" target/release/bridge
echo "Built. Now gin-bot can play: gin-bot match --vs house"
