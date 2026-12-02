# Changelog

## 0.2.0

- DriveSync is now Apple silicon only. The app and its sync engine both target macOS 14 and run natively without Rosetta.
- Update protects newer Drive files. Compare shows them separately and counts folders that need creating. Mirror continues to treat the Mac as the source.
- Folder-pair settings offer checksum comparison. The Compare screen supports path search, status filters and a right-click action to exclude a file or folder.
- Each backup run has its own version folder. Recover Versions browses both new runs and existing daily archives and restores individual files to the Mac. Restore checks the available Drive checksum before saving.
- Mirror keeps custom filters inside the selected subfolders. Preview-based Mirror verifies the reviewed removal list even when the preview found zero removals. Backup profiles using the same connection must have separate Drive destinations.
- Mirror archives reviewed files individually and preserves their enclosing folders, including folders with skipped Google Drive shortcuts.
- Improved pause, cancellation, time windows, quota retries and recovery after a worker exits. The CLI distinguishes profile names from mode arguments.
- Connections includes Google Cloud setup instructions and accepts a downloaded Desktop OAuth client JSON file. New connections can use limited access for a fresh backup folder.
- Activity, the menu bar and run history show Google Drive throttling, upload-limit responses and retry timing. A background backup can send a limit notification.
