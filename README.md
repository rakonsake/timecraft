# TimeCraft

[![macOS CI](https://github.com/rakonsake/timecraft/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/rakonsake/timecraft/actions/workflows/ci.yml) · [MIT License](LICENSE) · [Security policy](SECURITY.md)

TimeCraft is a native macOS app for people who want to see where their working hours went and what they accomplished. Track time by client, project, and task, then review each session alongside notes and the documents you worked on.

Built with Swift and SwiftUI for **macOS 14 or later**. You can use it offline without a TimeCraft account or a subscription.

[User guide](USER-GUIDE.md) · [Feature overview](FEATURES.md) · [Sync format](SYNC_FORMAT.md) · [Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md)

## From a timer to a weekly report

1. **Plan the work.** Create a project and add a task. Tag it with a label such as `research`.
2. **Track a session.** Start the task timer and check elapsed time in the menu bar. For timed work and breaks, enable Focus in Settings.
3. **Record the outcome.** Stop the timer. In Reports, expand **Sessions · comments and files** and select **Review**. Add a work note, a diary entry, or a copy of a document.
4. **Review the week.** Search for `#research >1h` to find longer sessions. Open **Review** in the sidebar to compare weeks or months and export a PDF.

Already tracking time elsewhere? Use **Time Entries → Import** to map CSV columns and preview duplicates before importing.

## Build and run

Install Xcode or the Xcode Command Line Tools with a Swift 5.9 or newer toolchain. If needed, run `xcode-select --install` first.

```bash
git clone https://github.com/rakonsake/timecraft.git
cd timecraft
bash build.sh
open build/app.noindex/TimeCraft.app
```

The build script creates a locally signed app. To install it, quit TimeCraft and copy the app into Applications. Enable **Open at Login** only from the installed copy.

**Already using TimeCraft?** A build opened this way shares your usual data folder. Back up your data before trying another version. For development, follow the [testing instructions](CONTRIBUTING.md).

## Where your data goes

TimeCraft stores your records in `~/Library/Application Support/TimeCraft/data.json`. The adjacent `Attachments/` folder holds document copies by session. Keep both the JSON snapshot and its matching `.files` folder when moving a backup.

| Goal | Option | What to check |
| --- | --- | --- |
| Work on one Mac | Leave sync off | Keep a separate backup of records and files. |
| Move to another Mac | Export Encrypted in Settings → Data | Keep the vault passphrase separately. The payload limit is 128 MiB. |
| Use multiple Macs | Choose a shared folder in Settings → Sync | Record logs contain readable work notes. Check diary sharing on each Mac before connecting. |
| Share session documents between Macs | Enable encrypted attachment sync separately | Wait for the first Mac's key file before joining. Earlier encrypted versions remain in the folder. |

**Attachment encryption covers document contents and filenames.** TimeCraft does not encrypt the record logs, local backups, or plain folder exports. Restrict access to those locations. Sync can propagate deletions, so keep independent backups.

See the [user guide](USER-GUIDE.md) for recovery, conflict handling, export options, and keyboard shortcuts.

## Development

The app is a Swift Package Manager executable with no external package dependencies. Start in [TimeCraftApp.swift](Sources/TimeCraft/TimeCraftApp.swift) for the app lifecycle and [Store.swift](Sources/TimeCraft/Store.swift) for local state. The [contributor guide](CONTRIBUTING.md) covers tests and bug reports.

Read the [version history](CHANGELOG.md) for changes and compatibility notes. Report bugs and suggest features through the [issue forms](https://github.com/rakonsake/timecraft/issues/new/choose). For security or privacy concerns, follow the [security policy](SECURITY.md).

## License

TimeCraft is available under the [MIT License](LICENSE).
