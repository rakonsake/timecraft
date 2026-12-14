# TimeCraft for Windows: architecture

Windows 0.1.0 is on `main` alongside macOS 0.9.12. See the [Windows user guide](WINDOWS.md) for installation and the [feature comparison](../FEATURES.md) for platform differences.

## Goals

- A native Windows app (C#, .NET 10 LTS, WinUI 3 / Windows App SDK) that shares data with the Mac app through the existing sync folder.
- Share record formats and compatibility tests. The Core implements attachment cryptography for interoperability tests. The Windows desktop app does not yet exchange attachments.
- Windows 0.1.0 includes tracking, tray controls, a global hotkey, idle detection, record sync, Diary, Focus, reports, CSV import, and CSV/JSON exports.

## Repository layout

```
windows/
  TimeCraft.slnx
  TimeCraft.Core/          platform-neutral library (net10.0): models, store, record sync, crypto, bplist
  TimeCraft.Core.Tests/    xUnit tests, including compatibility tests against shared/fixtures
  TimeCraft.Windows/       WinUI 3 desktop app for Windows
  tools/cross_check.py     opens Core output with an independent implementation
shared/fixtures/
  windows-review-0.9.12/   files produced by the real macOS 0.9.12 code (public test data only)
.github/workflows/windows.yml
```

Core has no Windows APIs, so its tests run on Linux, macOS and Windows. Tray, hotkey, startup and idle detection live in `TimeCraft.Windows` behind small interfaces.

## Data

| | macOS | Windows |
|---|---|---|
| App data | `~/Library/Application Support/TimeCraft/data.json` | `%LOCALAPPDATA%\TimeCraft\data.json` |
| Override (tests) | `TIMECRAFT_SUPPORT_DIR` | `TIMECRAFT_SUPPORT_DIR` |
| Sync state | `sync-state.json` | `sync-state.json` |
| Default sync folder | user-picked (iCloud, OneDrive, Dropbox…) | `%OneDrive%\TimeCraft Sync` |

`data.json` is the same document on both platforms. Rules the Core follows:

- Unknown fields are kept at every level (`[JsonExtensionData]`) and written back. The Mac's Codable drops unknown keys, so a new shared field must ship on both platforms together, behind a format version.
- UUIDs inside records are upper case; ids on sync lines are lower case.
- Dates are UTC ISO 8601 without fractional seconds (Swift's decoder rejects fractions).
- An unreadable `data.json` is copied aside, the store refuses to save, and sync refuses to push, so a bad load can never turn into deletions.
- Writes are atomic (temporary file, then replace). Backups keep the newest 30.

## Record sync

Implements [SYNC_FORMAT.md](../SYNC_FORMAT.md) v1 exactly: one append-only `<device-id>.jsonl` per device, a header line, newest `t` wins with ties broken by device id, tombstones, byte offsets advanced only over complete lines, re-reading a file that shrank, change hashes (SHA-256 of the canonical record, first 12 bytes), join = read first then push, the mass-deletion hold (more than 20 and more than half of known records) with "push anyway", and the diary rules (diary and rating stay local unless sharing is on; a missing key keeps the local value; an explicit empty diary clears it). Settings and `lastTaskID` never sync.

Imported records re-encode to the same bytes the Mac wrote, so they are not echoed back; two idle rounds write nothing.

## Encrypted attachments

Same layout as `AttachmentSync.swift`:

- Key: PBKDF2-HMAC-SHA256, 600 000 rounds, 32 bytes, UTF-8 passphrase. `attachments-key.json` holds base64 `salt` and `check` (the sealed word `TimeCraft`, no AAD).
- File: ASCII `TCF1` + nonce (12) + ciphertext + tag (16), AES-256-GCM. AAD = `TCF1` + upper-case hyphenated entry UUID.
- Plaintext: Apple binary property list (`bplist00`) with `name`, `bytes`, optional `deleted`, optional `edges` (`[[revision, parent], …]`).
- File name `<nameTag>-<ms>-<revision>-<parent>.tcf`; nameTag = first 16 bytes of HMAC-SHA256(key, `UUID/name`) as lower-case hex. Always `/`, never `\`. NFC and NFD spellings are different names.
- Planned for attachment exchange on Windows: store the derived key in Credential Manager. The Mac uses Keychain.
- The Core checks Windows filename constraints and collisions. User-facing handling is pending.

The `.tcvault` transfer format (TC01) is separate and comes later.

## Compatibility testing

1. `TimeCraft.Core.Tests` reads the macOS fixtures: `data.json` load and lossless round trip, unknown fields, record bytes identical to the Mac's lines, joining the Mac folder, diary rules, line format, partial lines, the mass-deletion cases 20/30, 21/42, 21/41, an unreadable store, the key verifier and a wrong passphrase, all three `.tcf` revisions (names, bytes, removal, edges, name tags), tampering, Windows file names (reserved and console device names, case and NFC/NFD collisions), backup names under th-TH/ar-SA/fa-IR calendars, LF line endings, and a log that starts with a BOM.
   The fixture `.tcf` files are stored under short names (`tcf/NAMES.txt` maps them) because their real paths pass the 260-character limit in a Windows clone; CI fails if any repository path exceeds 120 characters.
2. Windows → other implementations: with `TC_EXPORT_DIR` set, the tests write a `.tcf`, its name tag and a bplist; `tools/cross_check.py` opens them with Python `cryptography` and `plistlib`. Next step: the macOS CI job opens the same files with the unmodified Swift code.
3. The project team reported six successful manual OneDrive record sync checks on a Mac and a Windows PC. These checks did not cover attachment exchange. Fixture credentials are public and must never be reused.

## Delivery

- GitHub Actions runs Core tests on `windows-latest` and `ubuntu-latest`. WinUI builds only on Windows runners.
- The Windows job publishes an unsigned, self-contained x64 ZIP as a workflow artifact after a smoke test. A clean-machine installation test is separate.
- The app uses the Windows Run key for sign-in launch, GetLastInputInfo for idle detection, RegisterHotKey for Ctrl+Alt+Shift+T, native tray integration, and WinUI controls for report charts.

## Roles

Claude is lead developer (code, build, tests, PRs). ChatGPT/Codex reviews each PR independently and helps with cross-platform tests, CI and docs. The maintainer makes UX decisions and merges.

## Review checklist status (from the 0.9.12 fixture review)

| # | Item | Status |
|---|---|---|
| 1 | Byte rules: UTF-8 no BOM, LF lines, UTC dates, id case, invariant numbers, two idle rounds | Done, tested |
| 2 | Unknown fields; diary/rating rules; explicit empty diary | Done, tested |
| 3 | bplist read/write, TCF1 layout, AAD, verifier, PBKDF2 | Done, tested both directions (Python) |
| 4 | Name tag, Thai, NFC/NFD, reserved names, case collisions, trailing dots | Done for checks; reporting UI later |
| 5 | Attachment exchange: ancestry, late revisions, offline dual edits, 3-day gap, interrupted writes | Not started (next Core step) |
| 6 | Swift decoders verify Windows output in CI; adapters; clean-VM deployment | Python check done; Swift CI next |
| 7 | Backup and restore, Buddhist Era CSV dates | Implemented. See the [platform comparison](../FEATURES.md) for remaining differences. |
