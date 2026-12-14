# TimeCraft

[![Windows CI](https://github.com/rakonsake/timecraft/actions/workflows/windows.yml/badge.svg?branch=main)](https://github.com/rakonsake/timecraft/actions/workflows/windows.yml) [![macOS CI](https://github.com/rakonsake/timecraft/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/rakonsake/timecraft/actions/workflows/ci.yml) · [MIT License](LICENSE)

TimeCraft is a local-first time tracker for **Windows and macOS**. Start a timer on a project, record what you accomplished, and turn your week into a report. Work offline on one computer or keep your time entries in sync between a PC and a Mac. No TimeCraft account or subscription is required.

| Platform | Current app | Get started |
| --- | --- | --- |
| Windows x64 | **0.1.0** · C# and WinUI 3 | [Find the Windows ZIP](https://github.com/rakonsake/timecraft/actions/workflows/windows.yml?query=branch%3Amain+is%3Asuccess) · [Install and use](docs/WINDOWS.md) |
| macOS 14+ | **0.9.12** · Swift and SwiftUI | [Build the Mac app](#build-on-macos) · [Mac guide](USER-GUIDE.md) |

[Compare features](FEATURES.md) · [Sync a PC and Mac](docs/WINDOWS.md#sync-a-pc-and-mac) · [Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md)

## Install on Windows

Sign in to GitHub, open a successful [Windows workflow run on main](https://github.com/rakonsake/timecraft/actions/workflows/windows.yml?query=branch%3Amain+is%3Asuccess), and download **TimeCraft-Windows-x64** under **Artifacts**. Extract the download, then extract the versioned ZIP inside it. Keep the app folder together and launch **TimeCraft.exe**.

This is an unsigned x64 preview with the .NET and Windows App SDK runtimes included. Artifacts expire after 30 days. The [Windows guide](docs/WINDOWS.md) covers checksum verification, updates, and building from source.

## Track a workday

1. **Plan** — Create a project and add a task with a tag such as `research`. Set a rate and a rounding rule for billable work.
2. **Track** — Press play on the task. Use the Windows system tray or Mac menu bar for quick controls. Turn on Focus for timed work intervals and breaks.
3. **Reflect** — Stop the timer, add a work note, and optionally give the session a private diary entry and rating.
4. **Report** — Search for `#research >1h`, compare time by project or day, and export entries as CSV or JSON. Import existing time records with **Time Entries → Import CSV** on Windows or **Import** on Mac.

## What syncs between Windows and macOS?

Choose the same private, locally synced folder on both devices in **Settings → Sync**. TimeCraft exchanges clients, projects, tasks, time entries (including running timers), and Focus history. Each device keeps its own settings. Sync is optional.

**Work notes are readable in sync logs.** Check diary sharing on each device. Windows shows this control after connecting. Disabling sharing keeps diary text and ratings local on subsequent updates. It does not erase previously shared text. Keep independent backups because deletions also sync.

Session files and encrypted attachment sync are available **between Macs only**. Windows 0.1.0 supports record sync. See the [platform comparison](FEATURES.md) for document transfer and reporting options.

## Build on macOS

Install Xcode or the Xcode Command Line Tools with Swift 5.9 or newer. Run `xcode-select --install` if needed.

```bash
git clone https://github.com/rakonsake/timecraft.git
cd timecraft
bash build.sh
open build/app.noindex/TimeCraft.app
```

The script creates a locally signed app. To install it, quit TimeCraft and copy the app into Applications. Enable **Open at Login** only from the installed copy. A development build uses your usual data folder by default. Back up before trying another version.

## Data and development

| Platform | Local database | Source |
| --- | --- | --- |
| Windows | `%LOCALAPPDATA%\TimeCraft\data.json` | [WinUI app](windows/TimeCraft.Windows) · [Core](windows/TimeCraft.Core) |
| macOS | `~/Library/Application Support/TimeCraft/data.json` | [Swift app](Sources/TimeCraft) |

Keep each database local. Share the [sync folder](SYNC_FORMAT.md) instead of copying a live database between devices. Use the [contributor guide](CONTRIBUTING.md) to build and test both implementations.

[Report a bug or request a feature](https://github.com/rakonsake/timecraft/issues/new/choose) · [Report a security issue privately](SECURITY.md)
