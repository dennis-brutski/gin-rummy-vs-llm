# Gin Against the House

Lets `gin-bot` play against [Gin Against the House](https://github.com/QuinnLott/gin-against-the-house) by Quinn Lott, the strongest other gin bot we know.

None of his code or networks are in this repo. `build.sh` fetches his repo at commit `dd74715` from GitHub into `source/` and builds a small program of ours, `bridge.rs`, against it. His files are not changed. His code has the MIT licence; its text is in his repo.

Build it once. It needs `git` and Rust (`cargo` and `rustc`, from <https://rustup.rs>):

```sh
bash build.sh
```

Then, with the program from the archive:

```sh
gin-bot match --vs house --games 100              # his `tournament` setting
gin-bot match --vs house:grandmaster --games 100  # his `grandmaster` setting
```

Or from the source, in `engine/`: `dart run bin/gin_bot.dart match --vs house --files FOLDER`, where `FOLDER` has our networks and, for levels 2 and 3, `libfastnet.so`.
