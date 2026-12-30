# Gin Against the House

Lets `gin-bot` play against [Gin Against the House](https://github.com/QuinnLott/gin-against-the-house) by Quinn Lott, the strongest other gin bot we know.

None of his code or networks are in this repo. `build.sh` fetches his repo at commit `dd74715` from GitHub into `source/` and builds a small program of ours, `bridge.rs`, against it. His files are not changed. His code has the MIT licence; its text is in his repo.

Build it once. It needs `git` and Rust (`cargo` and `rustc`, from <https://rustup.rs>):

```sh
bash build.sh
```

Then, in `engine/`, where `FOLDER` has our networks (a copy of `app/assets/net/`) and, for levels 2 and 3, `libfastnet.so` (how to build it is at the top of `bin/native/playout.rs`):

```sh
dart run bin/gin_bot.dart match --vs house --games 100 --files FOLDER              # his `tournament` setting
dart run bin/gin_bot.dart match --vs house:grandmaster --games 100 --files FOLDER  # his `grandmaster` setting
```

There is no ready-made `gin-bot` to download yet.
