# TimeCraft sync folder format (version 1)

Any TimeCraft app (Mac now, iPhone and others later) can sync by following these rules.

## Folder

The user picks a folder in a cloud drive. TimeCraft uses `TimeCraft Sync/` inside it (or the picked folder itself if it is named that or already holds `.jsonl` files).

Each device owns exactly one file, `<deviceID>.jsonl`, where `deviceID` is a lowercase UUID. A device **only appends to its own file** and only reads the others, so the cloud drive never has two writers for one file.

## Lines

UTF-8, one JSON object per line, each line ends with `\n`. A reader processes only complete lines.

First line (header):

```json
{"app":"TimeCraft","d":"<deviceID>","hdr":1,"n":"Khoon's MacBook Pro"}
```

Change lines:

```json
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

App settings, the last-used task, and anything else outside the five record kinds stay per device.

## Known limits

- Clocks: the newest change wins by each device's clock, so a device whose clock is far off can win or lose wrongly.
- Files only grow. A later version may fold old lines into a snapshot.

## TimeCraft 0.8.1

A missing diary key means preserve the local diary and rating. When a receiver disables diary sharing it always preserves those fields during updates. If shared, an empty diary string clears the text and an omitted rating clears the rating. Whole-record deletion still deletes the entry. Prior clients do not implement the preserve rule. Upgrade all peers first.

The user-triggered document exchange copies missing files under Attachments/<entry UUID>/ in the sync directory. No document data or filename is appended to JSONL. Content conflicts require manual resolution. Document deletion does not propagate.
