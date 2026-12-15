# TimeCraft team folder format, version 1

This spec covers the shared folder that TimeCraft for Mac (0.10.0 and later) and TimeCraft for Windows (0.2.0 and later) use for team time tracking. Any client that follows it can take part. Personal data and personal sync (SYNC_FORMAT.md) are separate and unchanged.

## Layout

```
TimeCraft Team/
  team.json                 the team's genesis, signed by the owner's first device
  log/<deviceID>.jsonl      one append-only file per device
  join/<deviceID>.json      one join request per device
```

The folder lives in a cloud drive (OneDrive, Dropbox, Google Drive or iCloud Drive) shared with every member, who needs permission to edit. Anyone who can open the folder can read every file in it. Permissions decide what TimeCraft accepts, not who can read.

## Signing

- Keys are ECDSA P-256. A public key is written as the base64 of its 65-byte uncompressed X9.63 form (`04 || X || Y`).
- A signature is computed over SHA-256 of the exact UTF-8 bytes of the payload string, and written as the base64 of the 64-byte raw `r || s`.
- A device's short code is the first 4 bytes of SHA-256 over the decoded 65-byte public key, written in hex as `XXXX-XXXX`. People compare it by eye before approving a device.
- An envelope is one line of JSON: `{"p":"<payload JSON as a string>","s":"<signature>"}`. Payloads are written with sorted keys. Readers verify `s` over `p` exactly as stored, and never re-serialize `p` first.

## team.json

The genesis envelope signed with `key`:

`{"app":"TimeCraft","team":1,"id":"<team uuid>","name":"…","owner":"<member uuid>","ownerName":"…","ownerDevice":"<device id>","ownerDeviceName":"…","key":"<owner device public key>","created":<seconds>}`

The owner member and the owner device exist from the start, so nobody has to approve them.

## Device logs

The first line of `log/<deviceID>.jsonl` is a header envelope, signed by that device: `{"app":"TimeCraft","hdr":"team1","d":"<deviceID>","key":"<public key>","n":"<device name>","team":"<team uuid>"}`. The header's `d` must equal the file name. If it does not, the whole file is ignored.

Each later line is an envelope whose payload is:

`{"d":"<deviceID>","m":"<member uuid>","k":"<kind>","id":"<record id>","t":<seconds, 3 decimals>,"rec":{…}}`

To delete, the payload carries `"del":true` in place of `rec`. Lines are only ever appended. A reader remembers how far it has read each file and a hash of the last 64 bytes. If a file gets shorter or those bytes change, the file is reported as rewritten and nothing new is taken from it.

## Kinds

| Kind | id | Record |
| --- | --- | --- |
| `team` | team uuid | settings: `name`, `membersSeeAll`, `notesVisible`, `lockDays`, `contributorsAddTasks` (missing = false) |
| `member` | member uuid | `name`, `colorHex`, `level` (owner, admin, member, viewer), `shareLive`, optional `removedAt` |
| `device` | device id | `memberID`, `key`, `name`, optional `revokedAt`, optional `proof` |
| `role` | role uuid | `name`, `colorHex`, optional `hourlyRate`, `archived` |
| `client`, `project`, `task` | record uuid | the same JSON as in data.json. A project also carries `teamID`. |
| `assign` | `<projectID>_<memberID>` in lower case | `projectID`, `memberID`, `access` (manager, contributor, viewer), optional `roleID` |
| `shared` | shared work uuid | work done together: `id`, `taskID`, `start`, `end`, `note`, `organizer` (member uuid), `attendees` (member uuids) |
| `entry` | entry uuid | a data.json time entry with `memberID` and optional `roleID`. `diary` and `rating` are never written. |

## Folding

Every client computes the same state from the same lines:

1. Collect every verified line from every log and sort it by `(t, device id, line number)`.
2. Apply the governance kinds (team, member, device, role, client, project, assign) in rounds. In each round, a line is applied once its signer is authorized by the state so far. Rounds repeat until nothing changes, so an approval signed by a device whose clock runs slow still counts. Lines that never become authorized are rejected.
3. Apply tasks, then shared work, then entries, in time order.
4. For the same record, the later `(t, device)` wins.

Tasks, shared work and entries are allowed if the signer has the access **now** (after all governance) **or had it at the line's `t`**. "At `t`" means the latest accepted `member` level, `assign` and `team` setting with a time at or before `t` (none before = no access). Taking access away, or turning `contributorsAddTasks` off, therefore stops new work but keeps tasks and time added before. The same holds for `lockDays`: a line is checked against the lock in force at its `t`, so turning a lock on later keeps what was accepted and only stops later changes.

### Limits: member clocks

`t` comes from the signer's own clock. Signatures prove who wrote a line and that nobody changed it, but not when it was written. A member who sets their clock back can add or change work dated before they lost access or before a lock was turned on. This is fine for small teams that trust each other. Before hours are used for payroll, plan for timesheet approval, period closing, an audit trail and a review of late entries (issue #8).

### Who may sign

A line's signer is the device that wrote the log. Its `device` record must carry the same key as the log's header, must not be revoked at time `t`, and its member must not have been removed at time `t`. The payload's `m` must name that member.

- **Owner and admins** may change settings, members, devices, roles, clients, projects and assignments. Admins may not create, change or remove admins. Nobody changes the owner, who always keeps the level `owner`.
- **A member** may change only their own name, colour and `shareLive`.
- **Devices** are approved by an admin, or by the same member from an approved device. In that case the record must carry `proof`: the new device's signature over `TimeCraft team device\n<team>\n<member>\n<device>`.
- **Managers** of a project may assign contributors and viewers to it, and manage its tasks. With `contributorsAddTasks` on, contributors may also add tasks that do not exist yet; changing, moving or deleting a task stays with managers.
- **Shared work** may be logged by anyone with manager or contributor access to the task's project, with `end` after `start`. The organizer must be among the attendees unless they are a manager of the project (logging for others). With `lockDays` set, its `start` may not be older than that at the line's `t`. An attendee's first entry for accepted shared work (the id below, with the same task, start and end) is checked against the lock in force when the shared work was accepted, so an attendee who syncs after a lock was turned on still gets the time; later edits to it follow the normal lock. Only its organizer (or an admin) may change or delete it, and the organizer never changes. It holds no time itself: each attendee's client adds an entry of its own, with the id below, once. The entry is an ordinary entry, so the attendee may edit or delete it; a client never adds it again once that entry's key has a stamp in the folded state (it was written or deleted), or once that client has added it before.
  The entry id is the same on every device and platform: SHA-256 of the UTF-8 text `shared:<shared work id>:<member id>` (both ids lower case), first 16 bytes, with byte 6 set to `(b & 0x0F) | 0x40` and byte 8 to `(b & 0x3F) | 0x80`, read as a UUID in byte order. Test vector: work `11111111-2222-4333-8444-555555555555`, member `aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee` → `dbcda4db-6281-4550-a731-b2d6df13dbc9`.
- **Entries** belong to the member who wrote them. They are stored under the key `<entry id>@<member id>`, so nobody can overwrite someone else's entry. The signer needs manager or contributor access to the entry's project, and with `lockDays` set, may not change entries older than that.

Removing a member sets `removedAt` and keeps the level, so what they did before the removal still counts.

## Local files (not shared)

Each client keeps its device key and its copy of the verified lines under its own support folder (`teams/<team id>/`). It also keeps the person's own team entries, with their private diary text, in `mine.json`. On the Mac the key is a file only that user can read. On Windows it is encrypted with DPAPI for the current user.

`mine.json` is written in one atomic step as `{"format": 2, "payload": "<the records as JSON text>", "sha256": "<SHA-256 of the payload bytes, lower-case hex>"}`, so a crash leaves either the last complete copy or the new one. At launch a copy whose checksum matches is trusted even if it is empty (the person deleted everything). Copies without `format` are read the older way (with `mine.json.sha256` next to them if present). If `mine.json` cannot be read, does not match its checksum, lacks the `projects`, `tasks` or `entries` lists, or (for older copies without a checksum) holds no records of a kind the client had synced before (for example `{}`), the client moves it aside (`mine.json.unreadable-<time>`) and writes a `recover` marker; the same holds when `mine.json` is missing although records were synced before. Until the copy is rebuilt from the folder, the client sends nothing, so nothing missing locally is read as a deletion. A sync that would delete every team record the client knew is held until the person confirms it. A change that cannot be written to the log stays local and is sent at the next sync. Reports that cover a period count only the part of an entry inside it (an entry across midnight is split between the days).

## Test fixtures

`shared/fixtures/team-windows` (written by C#) and `shared/fixtures/team-mac` (written by Swift) each hold a team folder and `expected.json`, which is the folded state as a summary. Each app checks that the other's folder folds to the same summary.
