# TimeCraft sync folder format (version 1)

TimeCraft uses separate mechanisms for records and session documents. The version 1 record logs below are readable JSON. Encrypted document revisions live in a separate directory.

Windows 0.1.0 and macOS 0.9.12 support personal record sync. The Windows Core tests cover attachment encryption, but the Windows app does not exchange documents. See the [PC and Mac setup guide](docs/WINDOWS.md#sync-a-pc-and-mac).

## Folder

The user picks a folder in a cloud drive. TimeCraft uses `TimeCraft Sync/` inside it (or the picked folder itself if it is named that or already holds `.jsonl` files).

Each device owns exactly one file, `<deviceID>.jsonl`, where `deviceID` is a lowercase UUID. A device **only appends to its own file** and only reads the others, so the cloud drive never has two writers for one file.

## Lines

UTF-8, one JSON object per line, each line ends with `\n`. A reader processes only complete lines.

First line (header):

```json
{"app":"TimeCraft","d":"<deviceID>","hdr":1,"n":"Example Mac"}
```

Change lines (schematic, with record contents omitted):

```text
{"d":"<deviceID>","id":"<record uuid, lowercase>","k":"entry","t":1796789000.123,"rec":{...record...}}
{"d":"<deviceID>","id":"<record uuid, lowercase>","k":"task","t":1796789100.456,"del":true}
```

| Field | Meaning |
| --- | --- |
| `k` | Record kind: `client`, `project`, `task`, `entry`, `focus` |
| `id` | The record's UUID |
| `t` | Change time, seconds since 1970 (UTC), 3 decimals |
| `d` | Device that made the change |
| `rec` | The whole record, encoded exactly as in `data.json` (ISO 8601 dates) |
| `del` | `true` for a deletion; no `rec` |

## Merge rule

For each `kind:id`, keep the change with the highest `t`; if two have equal `t`, the higher `d` (string comparison) wins. A deletion is a change like any other, so an older edit cannot bring a deleted record back, and a newer edit after a deletion restores it.

Readers remember how many bytes of each file they have read and continue from there. If a file gets shorter, read it from the start again; applying the same change twice is harmless.

## Not synced

App settings, the last-used task, and interface preferences stay per device. Session documents use the separate protocol below.

## Known limits

- Clocks: the newest change wins by each device's clock, so a device whose clock is far off can win or lose wrongly.
- Files only grow. A later version may fold old lines into a snapshot.

## Diary sharing since 0.8.1

A missing diary key means preserve the local diary and rating. When a receiver disables diary sharing it always preserves those fields during updates. If shared, an empty diary string clears the text and an omitted rating clears the rating. Whole-record deletion still deletes the entry. Prior clients do not implement the preserve rule. Upgrade all peers first.

## Encrypted attachment revisions

[AttachmentSync.swift](Sources/TimeCraft/AttachmentSync.swift) stores a passphrase verifier and salt in `Encrypted Attachments/attachments-key.json`. Each session has a directory named by entry UUID. Encrypted `.tcf` files use opaque document identifiers and carry revision information. The folder still exposes session identifiers, file sizes, and the presence of revisions.

Clients track verified history locally. Since 0.9.11, revisions also carry ancestry so a missing intermediate file need not turn an ordinary update into a conflict. A previously synced, unchanged document waits when the folder shows no history. An explicit removal in TimeCraft propagates to other Macs. A missing local copy alone does not create a deletion.

For older revisions with competing heads and incomplete ancestry, 0.9.12 waits up to three days from the first observed gap on that Mac. If the gap persists, the newest revision wins. A newer removal leaves the older document encrypted in the folder and reports it instead of restoring it.

The legacy manual exchange in 0.8.1 wrote readable copies under `Attachments/`. Enabling encrypted sync does not remove those files. See the [user guide](USER-GUIDE.md) before cleaning up an older folder.
