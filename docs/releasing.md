# Releasing

A release is a git tag (`v0.1.0`, `v0.2.0`, …) with a GitHub release that has a signed APK. The APK is built and signed on the owner's PC, so the signing key never gets to GitHub.

## Versions

The version is one line in `app/pubspec.yaml`, like `version: 0.1.0+1`:

- `0.1.0` is what people see. A minor bump (0.1 → 0.2) brings something new or changes how something works. A patch bump (0.1.0 → 0.1.1) only repairs. 1.0.0 is kept for the start on Google Play.
- The number after the `+` goes up by one with every release, whatever the version does. Android refuses an update whose number is lower.

## How to release

The owner does this, with `<version>` as the new version, like `0.2.0`:

1. From a clean, up-to-date `master`, create a branch: `git switch -c release-<version>`.
2. Raise both parts of `version:` in `app/pubspec.yaml`.
3. Run `bash tool/check.sh` and commit as "Release <version>". Then run `bash tool/release.sh --dry-run`, which builds and checks the APK of the last commit. Push the branch and open a pull request.
4. When GitHub's checks pass, merge it.
5. Tag the commit on `master` and push the tag:

   ```sh
   git switch master
   git pull --ff-only
   git tag -a v<version> -m "Release <version>"
   git push origin v<version>
   ```

6. When GitHub's checks for that commit on `master` have passed, build the APK and create the draft:

   ```sh
   bash tool/release.sh
   ```

   It stops with the reason when something is wrong, and then puts nothing on GitHub. The APK and its SHA-256 are also in `app/build/release/`.
7. Download the APK from the draft on the phone and install it over the last release. The games are still there, and a hand against each level works.
8. Rewrite the notes, then publish the draft.

When the APK turns out to be bad before it is published: delete the draft, repair, and start again with a new version. A tag that is on GitHub is never moved.

## The notes

Rewrite the generated notes by hand:

- `## Before you upgrade`: what users must do, one bullet each, starting with a bold lead. Leave it out when there is nothing.
- `## What's new`: merged pull requests grouped by topic, one bullet per group, each ending with its numbers, like `(#284, #285)`. Work that users don't notice goes into one last bullet. Leave out the release pull request itself.
- No "by @login", no "New Contributors" and no "Full Changelog" link.

## The signing key

Android installs an update only when it has the same signature as the installed app. **Without the key there can be no update, ever:** everybody would have to uninstall the app, which deletes their games. Google Play is meant to get the same key later.

The key is made once, in the owner's own terminal. `keytool` asks for a password:

```sh
mkdir -p -m 700 ~/keys/gin-rummy
keytool -genkeypair -v -keystore ~/keys/gin-rummy/release.jks -alias gin-rummy -keyalg RSA -keysize 4096 -validity 10950
```

- **Backup:** a copy of `release.jks` on another device, and the password in the password manager. One without the other is worth nothing.
- **`app/android/key.properties`** tells the build where the key is. Git ignores this file. Make it readable only for you (`chmod 600`). A backslash in the password is written twice:

  ```properties
  storeFile=/home/<you>/keys/gin-rummy/release.jks
  storePassword=<password>
  keyAlias=gin-rummy
  keyPassword=<the same password>
  ```

- **`KEY_FINGERPRINT` in `tool/release.sh`** is the SHA-256 of the key's certificate, which is no secret. The script refuses an APK signed with anything else. This prints it in the form the script needs:

  ```sh
  keytool -list -v -keystore ~/keys/gin-rummy/release.jks -alias gin-rummy | sed -n 's/.*SHA256: //p' | tr -d : | tr A-F a-f
  ```

Without `key.properties`, `flutter run --release` signs with the PC's debug key, as before. Android won't replace such an app with a release, or a release with such an app.

## From a debug-signed app to a release

The app must be uninstalled once, which deletes its games, settings and downloaded models. The games can be brought along:

1. `bash tool/pull-phone-games.sh`, then copy the fetched files to a folder of their own.
2. Uninstall the app, install the release and start it once.
3. `bash tool/push-phone-games.sh <folder>`. It refuses when the app already has games.
4. Look at Results, finish a game and see that Results has it too. Only then delete the copy.
