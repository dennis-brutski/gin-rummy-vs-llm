# Releases with an APK: design

Date: 2026-12-30. Status: approved by the owner on 2026-12-30. Plan: `docs/superpowers/plans/2026-12-30-releases.md`.

## Why

People should be able to install the app without building it. Releases work like those of the owner's issue-to-pr-factory: a version pull request, a tag and hand-written notes, plus an APK. GitHub comes first, Google Play some weeks later. The first GitHub releases also give the Play testers an app that has been tried.

## Goals

1. One command on the owner's PC turns a tagged version into a draft GitHub release with a signed APK.
2. A newer APK installs over an older one and keeps the games. Later this also holds between GitHub and Google Play.
3. The APK holds only what the app uses.
4. The owner's games survive the change from the test key to the real key.

## Not goals

- Google Play itself: it gets a design of its own (see "Later").
- Releases built by GitHub, updates from inside the app, iPhone, 32-bit phones, emulators, `gin-bot`.

## Must not happen

- The key or its password in the repo, in a log, on GitHub or in the factory's reach.
- A release signed with the test key, or built from code that isn't the tag.
- Lost games on the owner's phone.

## Approaches

| | Trade-off |
|---|---|
| **A. A script on the owner's PC** *(chosen by the owner)* | The key stays there. Only that PC can release. |
| B. GitHub builds and signs | Needs no PC, but the key lies on GitHub, where a bad change to the build steps could expose it. |
| C. GitHub builds, the PC signs | Clean build and a safe key, but the most steps. |

## The design

### The key

- The owner makes one key with `keytool`, in their own terminal: RSA 4096, valid for 30 years. It lies outside the repo, in `~/keys/gin-rummy/`, with a backup on another device and the password in the password manager.
- The same key later goes to Google Play as the app signing key, so that both sources can update each other's installs.
- `app/android/key.properties` (already git-ignored) says where the key is. `app/android/app/build.gradle.kts` signs release builds with it. Without the file it uses the test key as today, so `flutter run --release` still works for everybody.

### The APK

- Only `arm64-v8a`: every current Android phone.
- `app/pubspec.yaml` tells llamadart to leave out what the app never runs: LiteRT-LM and Vulkan. Models run through llama.cpp on the CPU only. In the build of December 21 these parts are about 70 of the 115 MB of native code. Expected: about 60 MB instead of 252 MB. The true size is measured.
- A "Licences" entry in the settings opens Flutter's own licence page, with the fonts' licence and the one of llama.cpp added. An APK passes other people's software on, so their licence texts must be in it.

### Versions

- `version:` in `app/pubspec.yaml`, starting with `0.1.0+1`. The number after the `+` goes up by one with every release; Android refuses an update without that.
- Tags `v0.1.0`. A minor bump may lose or change something for the player, a patch bump never does.

### `tool/release.sh`

It runs on the tagged commit, says what it does, and stops with a plain sentence when something is wrong:

1. **Checks:** nothing uncommitted, `HEAD` is the tag of the version in `app/pubspec.yaml`, the tag is on GitHub and in `master`, GitHub's checks passed for the commit, the number after the `+` is higher than in the last release, `key.properties` is there.
2. **Builds** in a fresh checkout of the tag in a temporary folder, so that untracked files can't get in.
3. **Checks the APK:** signed with the real key (its fingerprint is in the script; it is no secret), the right version, only `arm64-v8a`, no LiteRT-LM and no Vulkan.
4. **Creates a draft release** with `gin-rummy-vs-local-ai-0.1.0.apk` and its SHA-256, and generated notes.

The owner rewrites the notes and publishes. `--dry-run` stops before step 4 and also works without a tag. `docs/releasing.md` has the steps, in the shape of the factory's. The README gets an "Install" section with the link to the newest release and how to allow the install.

### The owner's games

Android refuses an update with another key, and uninstalling deletes the games. So, before the first release goes on the owner's phone:

1. `tool/pull-phone-games.sh` fetches the games, and a copy goes to a folder of its own.
2. A new `tool/push-phone-games.sh` puts them back. It refuses when the app there already has games.
3. It is tried first with a second app beside the real one: a test build with another application id. Its Results must show the games.
4. Only then: uninstall, install the release, push, look at Results.

Settings and downloaded models are not carried over.

## Testing

- `push-phone-games.sh` with a pretended `adb`, as `train/tests/pull_phone_games_test.py` does for its sibling.
- `release.sh --dry-run` on the PC. Each refusal of step 1 once, with pretended `git` and `gh`.
- A widget test: the settings open the licence page, and it lists llama.cpp and both fonts.
- By hand on the phone, with the APK downloaded from the draft release: install, a game against each level, one language model downloaded and played. The smaller APK must still run models.
- The next version installs over the first and keeps a game.

## Order

1. The build: signing, `arm64-v8a`, without the unused parts, the licence page. By hand: these files are closed to the factory. The licence page alone could be a factory issue.
2. Both scripts, `docs/releasing.md`, the README section.
3. The owner makes the key. Dry run.
4. The owner's games, then version 0.1.0.

The repo must be public before others can download a release.

## Later: Google Play

A design of its own, after the first GitHub release has been tried. Already known: a bundle in place of the APK, the same key, a closed test with 12 testers for 14 days in a row, a privacy policy, the data safety form, store texts and pictures, the rules for text that a language model writes, and the target Android version Google asks for by then. The application id `dev.ginrummy.gin_app` can't change after the first upload.
