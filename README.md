# DriveSync

A Mac app that backs up folders to Google Drive, in the style of FreeFileSync: pick a folder on
your Mac and a folder in Drive, compare them, then upload what's new and changed. Nightly runs work
with the app closed. Uploads use [rclone](https://rclone.org), which ships inside the app.

- **Compare** sorts every file into New, Changed, Same or Only on Drive, in a tree you can open folder
  by folder. It uploads nothing.
- **Update or Mirror**, switched per folder pair (like FreeFileSync's sync variants):
  - **Update** uploads new and changed files and never deletes anything on Drive. When a changed
    file replaces the Drive copy, the old copy moves to `_Replaced/<date>/` next to the backup folder.
  - **Mirror** makes Drive match the Mac: files you delete on the Mac are moved out of the Drive
    folder into `_Replaced` too, so nothing is deleted outright. It runs on its own (nightly, Back Up
    Now, command line) as long as a run removes 1,000 files or fewer; above that, or when the Mac
    folder looks empty, it uploads but removes nothing until you review the list in Compare.
- **Nightly schedule** (a launchd agent), with a time limit or "run until done", keep-awake, and
  pause on battery or when the Mac is hot. It also runs after a night the Mac slept through.
- **Google's 750 GB daily upload limit** is detected; the backup pauses and continues by itself.
- **Reports** for every run (kept 90 days): what uploaded, errors in plain words, and what is left.
- **Menu bar** progress, pause, resume and stop. Closing the window or quitting doesn't stop an upload.
- **Command line** for scripts, e.g. to run after another backup job:
  `drivesync run --profile "Photo Archive"` (install it from Settings), and
  `drivesync mode --profile "Photo Archive" mirror` to switch modes.

## Sign-in: your own Google client

DriveSync signs in with a Google Cloud OAuth client that belongs to you (Desktop app type), so your
uploads don't share a quota with other users. The app walks you through creating one. You can also
import a Google Drive remote you already use with rclone (`~/.config/rclone/rclone.conf`); files it
already uploaded show as Same, so nothing uploads twice.

Tokens are stored in the macOS login Keychain and passed to rclone through its environment. They are
never written to a config file or log.

## Build

Requires macOS 14+ and Xcode 16 or later.

```bash
scripts/prepare-engine.sh   # downloads and checksums rclone v1.76.0 into Vendor/
swift build && swift test   # engine tests run real rclone against local folders
scripts/build-app.sh        # build/DriveSync.app, universal, signed
```

`build-app.sh` signs with your first "Developer ID Application" identity (or ad hoc), and notarizes
when `NOTARY_PROFILE` names a `notarytool` keychain profile.

## Layout

- `Sources/DriveSyncCore`: engine (rclone runs, Compare tree, Update/Mirror), profiles, Keychain
  connections, background runner, launchd scheduler, CLI.
- `Sources/DriveSync`: the SwiftUI app. The same executable is the app, the `drivesync` CLI and the
  background worker (hidden `__worker`, `__nightly` and `__retry` commands).
- Settings and reports: `~/Library/Application Support/DriveSync`.

## License

MIT. rclone is MIT licensed; see `THIRD-PARTY.txt`.
