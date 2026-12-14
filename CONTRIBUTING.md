# Contributing to TimeCraft

## Report a problem

For security or privacy concerns, follow the [private reporting instructions](SECURITY.md).

[Open an issue](https://github.com/rakonsake/timecraft/issues/new/choose) with the TimeCraft version, operating system, and processor architecture, the steps to reproduce the problem, and the expected and actual results. Use fictional project names and sample documents.

For sync problems, include the cloud provider, which device made each change, whether each device was online, and the order in which files arrived. On Mac, distinguish **Sync Now** for records from **Sync Attachments Now** for documents.

Keep personal records, diary entries, device identifiers, sync logs, backups, passphrases, and key files out of public issues and pull requests.

## Build and test on Windows

Install the .NET 10 SDK on Windows x64 and run these commands from the repository root in PowerShell.

```powershell
dotnet test windows/TimeCraft.Core.Tests -c Release
dotnet publish windows/TimeCraft.Windows -c Release -r win-x64 -p:Platform=x64 -o "$env:TEMP/TimeCraft-build"
```

Quit any running Windows instance before manual tests. Set `$env:TIMECRAFT_SUPPORT_DIR` to a fresh local test directory before starting the published executable. Use only synthetic records and a disposable sync folder.

The [Core library](windows/TimeCraft.Core) and its tests run without WinUI. The [Windows UI](windows/TimeCraft.Windows) requires Windows. See the [architecture notes](docs/WINDOWS_ARCHITECTURE.md) and [compatibility fixtures](shared/fixtures/windows-review-0.9.12).

## Build and test on macOS

Use macOS 14 or later, a Swift 5.9 or newer toolchain, and Python 3 for the sync test. Run these commands from the repository root in a logged-in desktop session.

```bash
bash build.sh
bash tests/regression.sh
bash tests/sync_test.sh
```

- [Regression checks](tests/Regression.swift) compile against the app sources and exercise temporary fixtures, including recovery and attachment history.
- [Sync integration tests](tests/sync_test.sh) launch two instances of the built app with temporary data directories and simulate changes from another device. This does not test a real cloud provider or two physical Macs.

For manual tests, use a separate macOS test account, synthetic data, and a new sync folder. The `TIMECRAFT_SUPPORT_DIR` environment variable redirects the data directory only. App preferences and Keychain access can still be shared within a macOS account.

## Find the relevant code

| Area | Start here |
| --- | --- |
| State and backup snapshots | [Store](Sources/TimeCraft/Store.swift) and [SafeStorage](Sources/TimeCraft/SafeStorage.swift) |
| Reports and search | [ReportsView](Sources/TimeCraft/ReportsView.swift) and [Search](Sources/TimeCraft/Search.swift) |
| Data transfer | [Importer](Sources/TimeCraft/Importer.swift), [Migration](Sources/TimeCraft/Migration.swift), and [Vault](Sources/TimeCraft/Vault.swift) |
| Mac sync | [Record sync](Sources/TimeCraft/Sync.swift), [attachment sync](Sources/TimeCraft/AttachmentSync.swift), and [format notes](SYNC_FORMAT.md) |

## Continuous integration

[Windows Core CI](.github/workflows/windows.yml) runs for changes matching its path filters. It tests the Core on Windows and Linux, checks exported files with Python, and publishes an x64 ZIP after a Windows app smoke test. Use the [Actions page](https://github.com/rakonsake/timecraft/actions/workflows/windows.yml) to review runs.

[macOS CI](https://github.com/rakonsake/timecraft/actions/workflows/ci.yml) builds the release app, verifies its local signature, and runs both test scripts on pull requests targeting `main` and pushes to `main`. Maintainers can also run it manually from the Actions tab. A successful run does not establish notarization or verify cloud delivery between physical Macs.

## Propose a change

Keep the pull request focused. Describe the user-visible effect, test results, and any tests you could not run. Include a regression case for a bug fix when possible. For changes to stored data, explain compatibility with older versions and how users can recover their data. Update the relevant documentation when behavior changes.
