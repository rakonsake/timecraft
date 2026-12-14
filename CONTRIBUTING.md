# Contributing to TimeCraft

## Report a problem

[Open an issue](https://github.com/rakonsake/timecraft/issues/new) with the TimeCraft and macOS versions, the steps to reproduce the problem, and the expected and actual results. Use fictional project names and sample documents.

For sync problems, include the cloud provider, which Mac made each change, whether each device was online, and the order in which files arrived. Distinguish **Sync Now** for records from **Sync Attachments Now** for documents.

Keep personal records, diary entries, device identifiers, sync logs, backups, passphrases, and key files out of public issues and pull requests.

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
| Multi-Mac behavior | [Record sync](Sources/TimeCraft/Sync.swift), [attachment sync](Sources/TimeCraft/AttachmentSync.swift), and [format notes](SYNC_FORMAT.md) |

## Propose a change

Keep the pull request focused. Describe the user-visible effect, test results, and any tests you could not run. Include a regression case for a bug fix when possible. For changes to stored data, explain compatibility with older versions and how users can recover their data. Update the relevant documentation when behavior changes.
