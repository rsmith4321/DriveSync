# DriveSync

A Mac app that backs up folders to Google Drive, in the style of FreeFileSync: pick a folder on
your Mac and a folder in Drive, compare them, then upload what's new and changed. Nightly runs work
with the app closed. Uploads use [rclone](https://rclone.org), which ships inside the app.

## Install

Download **DriveSync-0.3.4-Apple-Silicon.zip** for an M-series Mac. Open the ZIP, move
**DriveSync.app** to Applications, and open it. Both DriveSync and its sync engine run natively
on Apple silicon without Rosetta.
[DriveSync website](https://drivesyncapp.com/) · [Download DriveSync](https://github.com/rsmith4321/DriveSync/releases/latest)

## Back up

Open **Backups**, then select a backup. **Compare** opens in the same window. Use **Back to** the backup to return to its settings and **Back to Backups** to see every backup. DriveSync compares every selected folder before uploading. The dashboard shows **Found so far** during comparison and **Left to upload** when the full selection has been checked. The remaining size decreases as files finish uploading. It stays visible while the run waits for Google Drive, and Reports keeps the figures afterward.

- **Folder Activity** shows top-level folders on the Mac next to their Drive destinations. **Selected on Mac** automatically measures and remembers the local selection even while Drive is paused. **Refresh Mac Size** updates it offline. **Refresh Sizes** measures both sides on demand, using the backup’s exclusions. The app remembers the date and folder totals. Current transfers and the five most recent confirmed uploads appear above the folder rows. Use Compare for individual file changes.
- **Folders to Back Up** lets you choose a source once. Select **Whole Folder**, expand any branch, and uncheck the folders to skip. New folders are included automatically unless they fall under an exclusion. Existing pairs using **Only Selected Subfolders** keep their saved selection.
- **Exclusion Presets** in the folder-pair editor can skip development caches, Lightroom previews and Camera Raw cache, or temporary files. Each checkbox is optional. The Lightroom option includes Smart Previews, which can be rebuilt when the originals are available. Compare, Update, Mirror and Refresh Sizes all use the selection. Excluded files already on Drive stay in place.
- **Compare** previews changes in a folder tree. Search the displayed paths or filter by status. Update identifies newer Drive copies separately. Unchanged files are counted per folder. Select checksum comparison in the pair settings when you need to detect changes with the same size and modification time.
- **Update or Mirror**, switched per folder pair (like FreeFileSync's sync variants):
  - **Update** uploads missing files and local changes, preserves newer Drive copies, and leaves destination-only files in place.
  - **Mirror** makes Drive match the Mac: files you delete on the Mac are moved out of the Drive
    folder into `_Replaced` too, so nothing is deleted outright. It runs on its own (nightly, Back Up
    Now, command line) as long as a run removes 1,000 files or fewer; above that, review the proposed removals in Compare. The empty-source guard and a hard cap of 10,000 removals protect the archive. Mirror preserves destination-only empty directories.
- **Recover Versions** opens from Compare or a folder pair’s menu. Browse overwritten or removed files and restore a copy to a new filename on the Mac. Each run stores its versions in a separate folder under `_Replaced/Versions` beside the destination. Existing daily archives also appear.
- **Multiple backups** need separate destination folders. Reuse one connection for folders on the same Drive. DriveSync checks for overlapping paths across profiles and can recognize two connections to the same Drive. Imported connections rooted at different subfolders can give the same physical folder different paths.
- **Nightly schedule** (a launchd agent), with a time limit or "run until done", keep-awake, and
  pause on battery or when the Mac is hot. It also runs after a night the Mac slept through.
- **Google Drive limits** appear in Activity, the menu bar and reports. DriveSync distinguishes short-term request throttling from an upload-limit response. Google documents a 750 GB daily upload and copy limit per Workspace user across My Drive and shared drives. Your next retry is when DriveSync will try again. Google’s error does not supply your account-wide byte count or a reset time. [Google Drive quotas](https://developers.google.com/workspace/drive/api/guides/quotas) Reviewed Mirror jobs ask for a fresh review when the limit clears.
- **Reports** for every run (kept 90 days): what uploaded, errors in plain words, and what is left.
- **Menu bar** progress, pause, resume and stop. Opening DriveSync again brings the existing window forward. Closing the window or quitting doesn't stop an upload.
- **Command line** for scripts, e.g. to run after another backup job:
  `drivesync run --profile "Photo Archive"` (install it from Settings), and
  `drivesync mode --profile "Photo Archive" mirror` to switch modes. When adding a pair, repeat `--exclude-folder "relative/path"` for each folder to skip.

When you change an active or waiting backup’s folder selection, DriveSync explains which run the change affects. Saving the change keeps completed copies in Drive. A fresh Update compares the new selection and skips files that still match.

## Connect Google Drive

Open **Connections → Google Drive Setup** in DriveSync for instructions and direct links.
For a single account, use Google’s **Personal mode**. The [illustrated setup guide](https://drivesyncapp.com/setup/) explains how this differs from FreeFileSync and walks through your first backup.

1. Sign in to Google Cloud with the account whose Drive you want to use. Select or create a Personal
   project, choose **Desktop app**, and continue. Download the OAuth client JSON or copy its
   **Client ID** and **Client secret** while Google displays them. Keep the download and secret private.
   [Personal mode setup](https://console.cloud.google.com/auth/overview/personal)
2. With that same project selected, enable the **Google Drive API**. A **Manage** button means it is
   already enabled. [Google Drive API](https://console.cloud.google.com/apis/library/drive.googleapis.com)
3. In DriveSync, open **Connections → Connect Google Drive**. Choose the downloaded JSON or paste
   the ID and secret into the fields. Set a connection name, choose the Drive access below, and
   complete **Sign In with Google** in your browser.
4. Check that the connection appears in **Connections**. In a folder pair, select that connection and
   click **Browse** next to **Folder in Drive**. If this is a limited connection with no folders yet,
   create a new backup folder from DriveSync. Run **Compare** before backing up.

Choose **Limited Access** (`drive.file`) for a new folder created in DriveSync. The connection can
access files and folders created with its OAuth client, and existing Drive folders can be absent
from Browse. Choose **Full Drive Access** (`drive`) when reusing an existing folder or comparing
against files already there. Google classifies full Drive access as restricted.
[Google Drive access scopes](https://developers.google.com/workspace/drive/api/guides/api-specific-auth)

### Existing Cloud projects and Workspace accounts

Select or [create a Cloud project](https://console.cloud.google.com/projectcreate), enable the
Drive API, and open Google Auth Platform. Under [Branding](https://console.cloud.google.com/auth/branding),
click **Get Started** if needed and enter the app name, support email, and contact email. In
[Audience](https://console.cloud.google.com/auth/audience), choose **Internal** for eligible
organization-only use or **External** for Google Accounts outside that organization. For External
Testing, add the account you will sign in with under **Test users**. Add the selected Drive scope in
[Data Access](https://console.cloud.google.com/auth/scopes). Under [Clients](https://console.cloud.google.com/auth/clients),
create a **Desktop app** client and download the JSON or save its ID and secret locally.

Google issues seven-day refresh tokens for Drive access on External projects in **Testing**. For
scheduled backups, use Personal mode or move an eligible External project **In production** with
**Publish app** and reconnect. Google can require additional branding or scope verification for
External production use. A managed Workspace account may also need administrator approval. Personal
mode only accepts the account that created the application.
[Google’s audience and publishing guidance](https://support.google.com/cloud/answer/15549945)

### Import an existing rclone connection

Choose **Connections → Import from rclone** and select a Google Drive remote with a saved sign-in.
DriveSync looks at `~/.config/rclone/rclone.conf` by default. Run `rclone config file` in Terminal to
locate a different file. A remote must have write access for backups. For encrypted configs, connect
using the Google setup above. [rclone’s Google Drive guide](https://rclone.org/drive/)

DriveSync keeps the imported sign-in and OAuth secret in the macOS login Keychain. The downloaded OAuth
client JSON and any existing rclone config remain on disk where you saved them.

## Build

DriveSync targets macOS 14 and later on Apple silicon. Building requires an Apple silicon Mac and Xcode 16 or later.

```bash
scripts/prepare-engine.sh   # prepares the pinned rclone v1.76.0 engine in Vendor/
swift build && swift test   # engine tests run real rclone against local folders
scripts/build-app.sh        # build/DriveSync.app, Apple silicon, signed
```

`build-app.sh` signs with your first "Developer ID Application" identity (or ad hoc), and notarizes
when `NOTARY_PROFILE` names a `notarytool` keychain profile. The build checks that both executables
contain only arm64 code and target the advertised minimum macOS version before signing.

## Layout

- `Sources/DriveSyncCore`: engine (rclone runs, Compare tree, Update/Mirror), profiles, Keychain
  connections, background runner, launchd scheduler, CLI.
- `Sources/DriveSync`: the SwiftUI app. The same executable is the app, the `drivesync` CLI and the
  background worker (hidden `__worker`, `__nightly` and `__retry` commands).
- Settings and reports: `~/Library/Application Support/DriveSync`.

## License

MIT. rclone is MIT licensed; see `THIRD-PARTY.txt`.
