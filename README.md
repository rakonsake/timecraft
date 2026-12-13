# TimeCraft

A personal time tracker for macOS. No account, no subscription: records live locally with optional folder sync. See [the user guide](USER-GUIDE.md) for files and migration.

## Build

Needs macOS 14 or later and Xcode or the Command Line Tools (`xcode-select --install`).

```bash
./build.sh
cp -R build/app.noindex/TimeCraft.app /Applications/
open /Applications/TimeCraft.app
```

## Where your data lives

`~/Library/Application Support/TimeCraft/data.json`, with automatic backups in the `Backups` folder next to it.

## Using it

- Add a client and a project (toolbar **+**), then add tasks to the project.
- Press ▶ on a task to start its timer. The menu bar shows the running time; click it for quick controls.
- **⌃⌥⌘T** from any app stops the running timer or restarts the last task.
- Time Entries: filter, edit, mark billed/paid, add entries by hand.
- Reports: totals by client, project, task or day; export CSV or JSON.

See [FEATURES.md](FEATURES.md) for what's done and what's next.
