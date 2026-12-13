# TimeCraft user guide

Open Settings with Command–Comma. In General, Open at Login reflects the system registration on this Mac. If macOS requires approval, use Open Login Items. Enable this only for the installed copy.

## Focus and readability

In Focus, turn on Enable Focus to show the sidebar, task checkboxes and Shift–Command–F. End an active focus session before disabling the feature. Start Focus with task timers shares its value with the task checkbox. Leave it off for ordinary time tracking.

In Appearance, choose an installed font and a base size of 12–24 points (Command-Plus, Command-Minus, Command-0). Small labels use two points less. Restore defaults returns to System at 14 points. These preferences stay on this Mac. System menus, some native controls, chart axes and the large countdown have independent sizing.

## Reviewing work

In Reports, choose a period, expand Sessions · comments and files and select Review. The work note appears in CSV and JSON entry reports. Diary text and the optional rating stay out of those reports. Diary text is included in full transfers, backups and explicit diary exports. Record sync follows Settings → Sync → Sync diary text and ratings. Save commits text and rating edits. Skip discards those edits.

Use Attach copies for documents such as TXT, Markdown, Word, PowerPoint, spreadsheets, PDF and images. Select a filename to reveal the copy in Finder. Attaching and moving copies to Trash take effect immediately, even if you skip text edits. A session cannot hold two files of the same name.

Copies live under ~/Library/Application Support/TimeCraft/Attachments/<session UUID>/. Moving the original is safe. Changes to the original do not update the copy. Deleting a session leaves copies available for recovery from a database backup. Remove unwanted files before deleting a session to reclaim space.

Daily summaries and charts split time at local midnight, allocating rounding once across all days. A 23:30–00:30 session contributes half an hour to each day with rounding off. Entry CSV, entry JSON and billing use the whole session on its start date. Use Summary CSV for daily allocations.

## Private transfer between Macs

Prefer Settings → Data → Export Encrypted. Stop all timers and choose a password of 12 characters or more. Move the .tcvault to the other Mac and use Import Encrypted in 0.8.1. Store the password separately. There is no password reset. A vault contains records, diary and session documents. Archives have a 128 MiB payload limit. Import adds missing IDs and files and preserves local settings and records. Plaintext documents are staged privately during import. Only import archives you trust.

## Moving to another Mac with a plain folder

1. Stop timers. In Settings › Data select Export Folder and choose a destination outside the live data and sync folders.
2. Move the entire new TimeCraft-… folder to the other Mac. Keep it private. The folder is unencrypted. The JSON manifest contains a complete database snapshot, including diary and settings, and SHA-256 file checksums. Only documents for existing entries are included.
3. In TimeCraft 0.8.1 choose Settings › Data › Import Folder and select that folder. Check the new session count before confirming. Verify a few sessions and files before disposing of the source copy.

Import adds missing clients, projects, tasks, entries and focus history by ID. Matching local records and preferences win. Names alone do not identify duplicates. A differently edited file with the same name in the same session stops the import. The importer checks file contents and saves a database snapshot first. Only import trusted folders. On a connected Mac the new records can then sync. Documents can also be exchanged separately.

## Sync privacy

Update all Macs to 0.8.1 before using the diary switch. Older versions can overwrite diary text when reading a record with no diary field. Existing connected installations retain their previous sharing behavior. New connections on fresh installations default to private. Check each Mac's setting before connecting or changing folders.

With sharing off, outgoing records omit diary and rating. Incoming record updates preserve the local diary and rating. Work notes and deletion of entire sessions still sync. Previously written change logs and backups are unaffected. Turning sharing on can publish existing local diaries. Shared folders and local backups are unencrypted.

Attachments sync encrypted (0.9.2): see "Encrypted attachment sync" below. The 0.8.1 "Exchange attachment copies" button is gone; if it left readable copies in the sync folder, Settings › Sync offers to move them to the Trash.

## Backups and recovery

Each new automatic or manual backup has a JSON file and a matching .files folder with checksums and session documents. Keep them together. Automatic backups run at approximately eight-hour intervals while active. Rotation retains the latest 30 snapshots. Large documents may increase disk usage and pause the interface while copying. Old JSON-only backups restore records only.

If startup cannot read the database, timers, edits and sync are blocked. Use Settings → Data → Restore from Backup. Restoration preserves existing documents, adds missing files, and stops on a conflicting filename. Restored records can propagate to connected Macs. Settings → Data → Review files from deleted sessions reveals unreferenced folders in Finder for manual review.


## Background behaviour (0.8.2)

While sync is on, a timer is recording or a focus session runs, TimeCraft asks macOS not to put it into App Nap, so sync checks, focus alarms and automatic stops happen on time. Backups run in the background and skip, then name, any attachment they cannot read.

## Tags, filters and smart search (0.9.1)

Give a task tags in its editor (comma separated, for example "meeting, research"). A session gets its task's tags plus any you add to the session itself. Time Entries, Reports and the Diary can filter by client, project, task and tag, and all three have a smart search box. Words search notes, task, project, client and tags (the Diary also searches diary text). Add operators to narrow it down: #tag, project:name, client:name, task:name, "exact phrase", -exclude, >1h, <30m, is:billed, is:paid, is:unbilled, is:running, has:diary, has:note, rating:4. Clear resets everything except the period. CSV and JSON exports include tags.

A task can also have its own focus preset (Task editor › Focus preset). Starting that task with focus uses it, unless you pick another preset when starting.

## Importing time (0.9.0)

Time Entries › Import, or Settings › Data › Import. Choose a CSV file from TimeCraft, Tyme or any spreadsheet. TimeCraft guesses what each column holds; change any column with its menu. Pick how dates are written (day/month/year and so on). Years in the Buddhist era (2569) are converted. A session that ends before it starts is read as running past midnight. The preview shows what will be created. Clients, projects and tasks are matched by name; sessions already in TimeCraft (same task, start and end to the second) are skipped and listed in the preview, so importing the same file twice adds nothing. Turn off "Skip sessions already in TimeCraft" to import them anyway. A backup is saved before anything changes.

Import from Tyme 2 reads straight from Tyme 2 when it is installed (macOS asks once for permission). It was written from Tyme 2's documented AppleScript terms and has not been tried against a real Tyme 2 yet; the CSV route is the tested one.

## Weekly and monthly review, PDF (0.9.3)

Review in the sidebar shows a week or a month: totals with the change from the previous period, where the time went by project, day by day, by tag, your notes, and Focus insights. Use the arrows (Command-[ and Command-]) to move between periods. Export PDF saves an A4 report; diary text is included only if you tick Include diary in PDF. Reports › Export › Report as PDF saves the same kind of report for the current filters.

## Distractions and focus insights (0.9.5)

Settings › Focus › Distractions: add the apps that pull you away (Add App… or Add Running App). During a focus work interval, when one of them comes to the front TimeCraft counts it and shows a short notice, and can hide the app. This is a nudge, not a block: blocking apps or websites outright needs system extensions that require Apple's developer program.

Focus insights (in Focus for the last 30 days, and in Review for the chosen period) show focused time, completed and started intervals, completion rate, distractions, your daily-target streak, average rating with and without focus, and when you focus best by hour and weekday.

## Encrypted attachment sync (0.9.2)

Settings › Sync › Attachments (encrypted). On the first Mac choose a passphrase of 12 characters or more; on each other Mac enter the same one. Each Mac keeps it in its Keychain (after an update macOS may ask once more to allow access). Documents are encrypted with AES-256-GCM before they reach the sync folder, and their names are hidden. Sync runs every 10 minutes and on demand. An edited document replaces the older copy on your other Macs. To remove a document everywhere, use Move to Trash in the session's files in TimeCraft: your other Macs move it to their Trash. A document that disappears any other way (deleted in Finder, a missing folder) is restored from the sync folder, and one that cannot be read is left alone and reported. If two Macs change the same document before they see each other's change, both versions are kept: the newer under its own name, the other as "name (conflict xxxxxx)". A document is never replaced by an older version: if the sync folder has not caught up yet, TimeCraft keeps yours and tries again later. Earlier versions stay, encrypted, in the sync folder. Changing the sync folder asks for that folder's passphrase.

## Keyboard

Command-1 to Command-7 switch sections. Shift-Command-T starts or stops the last task, Shift-Command-F starts or pauses focus, Command-period stops all timers, Control-Option-Command-T is the global start/stop hotkey.
