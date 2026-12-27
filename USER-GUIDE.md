# TimeCraft for macOS

Using a PC? See the [Windows guide](docs/WINDOWS.md), [PC and Mac sync instructions](docs/WINDOWS.md#sync-a-pc-and-mac), and [platform comparison](FEATURES.md).

## Getting started

Create a project, add a task, and press the play button to start tracking. Stop the timer before reviewing the session in Reports. Use the menu bar for quick access while working in another app.

Open Settings with Command–Comma. In General, Open at Login reflects the system registration on this Mac. If macOS requires approval, use Open Login Items. Enable this only for the installed copy.

## Focus and readability

In Focus, turn on Enable Focus to show the sidebar, task checkboxes and Shift–Command–F. End an active focus session before disabling the feature. Start Focus with task timers shares its value with the task checkbox. Leave it off for ordinary time tracking.

In Appearance, choose an installed font and a base size of 12–24 points (Command-Plus, Command-Minus, Command-0). Small labels use two points less. Restore defaults returns to System at 14 points. These preferences stay on this Mac. System menus, some native controls, chart axes and the large countdown have independent sizing.

## Reviewing work

In Reports, choose a period, expand Sessions · comments and files and select Review. The work note appears in CSV and JSON entry reports. Diary text and the optional rating stay out of those reports. Diary text is included in full transfers, backups and explicit diary exports. Record sync follows Settings → Sync → Sync diary text and ratings. Save commits text and rating edits. Skip discards those edits.

Use Attach copies for documents such as TXT, Markdown, Word, PowerPoint, spreadsheets, PDF and images. Select a filename to reveal the copy in Finder. Attaching and moving copies to Trash take effect immediately, even if you skip text edits. A session cannot hold two files of the same name.

Copies live under `~/Library/Application Support/TimeCraft/Attachments/<session UUID>/`. Moving the original is safe. Changes to the original do not update the copy. Deleting a session leaves copies available for recovery from a database backup. Remove unwanted files before deleting a session to reclaim space.

Daily summaries and charts split time at local midnight, allocating rounding once across all days. A 23:30–00:30 session contributes half an hour to each day with rounding off. Entry CSV, entry JSON and billing use the whole session on its start date. Use Summary CSV for daily allocations.

## Private transfer between Macs

Prefer Settings → Data → Export Encrypted. Stop all timers and choose a password of 12 characters or more. Move the .tcvault to the other Mac and use Import Encrypted. Store the password separately. There is no password reset. A vault contains records, diary and session documents. Archives have a 128 MiB payload limit. Import adds missing IDs and files and preserves local settings and records. Plaintext documents are staged privately during import. Only import archives you trust.

## Moving to another Mac with a plain folder

1. Stop timers. In Settings › Data select Export Folder and choose a destination outside the live data and sync folders.
2. Move the entire new TimeCraft-… folder to the other Mac. Keep it private. The folder is unencrypted. The JSON manifest contains a complete database snapshot, including diary and settings, and SHA-256 file checksums. Only documents for existing entries are included.
3. In TimeCraft choose Settings › Data › Import Folder and select that folder. Check the new session count before confirming. Verify a few sessions and files before disposing of the source copy.

Import adds missing clients, projects, tasks, entries and focus history by ID. Matching local records and preferences win. Names alone do not identify duplicates. A differently edited file with the same name in the same session stops the import. The importer checks file contents and saves a database snapshot first. Only import trusted folders. On a connected Mac the new records can then sync. Documents can also be exchanged separately.

## Sync privacy

Use the same current release on every Mac. Diary sharing controls require 0.8.1 or later. Older versions can overwrite diary text when reading a record with no diary field. Existing connected installations retain their previous sharing behavior. New connections on fresh installations default to private. Check each Mac's setting before connecting or changing folders.

With sharing off, outgoing records omit diary and rating. Incoming record updates preserve the local diary and rating. Work notes and deletion of entire sessions still sync. Previously written change logs and backups are unaffected. Turning sharing on can publish existing local diaries. Record logs and local backups are unencrypted.

See [Encrypted attachment sync](#encrypted-attachment-sync) for document privacy. The 0.8.1 "Exchange attachment copies" button is gone; if it left readable copies in the sync folder, Settings › Sync offers to move them to the Trash.

## Backups and recovery

Each new automatic or manual backup has a JSON file and a matching .files folder with checksums and session documents. Keep them together. Automatic backups run at approximately eight-hour intervals while active. Rotation retains the latest 30 snapshots. Backups run in the background. Check for warnings about missing or unreadable files before relying on a snapshot. Old JSON-only backups restore records only.

If startup cannot read the database, timers, edits and sync are blocked. Use Settings → Data → Restore from Backup. Restoration preserves existing documents, adds missing files, and stops on a conflicting filename. Restored records can propagate to connected Macs. Settings → Data → Review files from deleted sessions reveals unreferenced folders in Finder for manual review.


## Background behavior

While sync is on, a timer is recording or a focus session runs, TimeCraft asks macOS not to put it into App Nap, so sync checks, focus alarms and automatic stops happen on time. Backups run in the background and skip, then name, any attachment they cannot read.

## Tags, filters and smart search

Give a task tags in its editor (comma separated, for example "meeting, research"). A session gets its task's tags plus any you add to the session itself. Time Entries, Reports and the Diary can filter by client, project, task and tag, and all three have a smart search box. Words search notes, task, project, client and tags (the Diary also searches diary text). Add operators to narrow it down: #tag, project:name, client:name, task:name, "exact phrase", -exclude, >1h, <30m, is:billed, is:paid, is:unbilled, is:running, has:diary, has:note, rating:4. Clear resets everything except the period. CSV and JSON exports include tags.

A task can also have its own focus preset (Task editor › Focus preset). Starting that task with focus uses it, unless you pick another preset when starting.

## Importing time

Time Entries › Import, or Settings › Data › Import. Choose a CSV file from TimeCraft, a spreadsheet or another time tracker's export. TimeCraft guesses what each column holds; change any column with its menu. Pick how dates are written (day/month/year and so on). Years in the Buddhist era (2569) are converted. A session that ends before it starts is read as running past midnight. The preview shows what will be created. Clients, projects and tasks are matched by name; sessions already in TimeCraft (same task, start and end to the second) are skipped and listed in the preview, so importing the same file twice adds nothing. Turn off "Skip sessions already in TimeCraft" to import them anyway. A backup is saved before anything changes.

## Weekly and monthly review, PDF

Review in the sidebar shows a week or a month: totals with the change from the previous period, where the time went by project, day by day, by tag, your notes, and Focus insights. Use the arrows (Command-[ and Command-]) to move between periods. Export PDF saves an A4 report; diary text is included only if you tick Include diary in PDF. Reports › Export › Report as PDF saves the same kind of report for the current filters.

## Focus alarm

When a focus interval or break ends, TimeCraft plays an alarm and shows a notice that stays on top of other apps until you close it. Stop Alarm ends the sound. Pausing, skipping or ending the session, or starting the next phase, also stops it.

Settings › Focus › Sounds: pick a macOS sound, or Use My Own Sound… for an audio file. Set how long it rings (Ring for, or Ring until I stop it) and how often the sound repeats in that time. For example, Glass for 2 seconds every 0.5 s rings four times and fades out at 2 seconds. Play lets you hear the result. Sounds longer than 3 seconds play to the end before they repeat. The alarm follows your Mac's volume, so it is silent while the Mac is muted.

## Distractions and focus insights

Settings › Focus › Distractions: add the apps that pull you away (Add App… or Add Running App). During a focus work interval, when one of them comes to the front TimeCraft counts it and shows a short notice, and can hide the app. This feature does not prevent you from reopening apps or visiting websites.

Focus insights (in Focus for the last 30 days, and in Review for the chosen period) show focused time, completed and started intervals, completion rate, distractions, your daily-target streak, average rating with and without focus, and when you focus best by hour and weekday.

## Encrypted attachment sync

1. On the first Mac, check diary sharing and choose a private folder in **Settings → Sync**. Record sync begins when you connect.
2. Under **Attachments (encrypted)**, choose a passphrase of at least 12 characters. Select **Turn On Encrypted Attachment Sync**. Save the passphrase somewhere safe. Each Mac uses its own Keychain.
3. Wait for the cloud service to download `TimeCraft Sync/Encrypted Attachments/attachments-key.json` on the second Mac. Choose the same shared folder there. If you see **Repeat passphrase**, wait for the existing key file instead of creating another one.
4. Enter the same passphrase on the second Mac. Test with a disposable document before sharing important work. **Sync Attachments Now** transfers documents. **Sync Now** updates records. Automatic document sync runs about every ten minutes when enabled.

### Edits, conflicts, and removals

- Edit the attached copy to share changes. Click its name in the session to reveal it in Finder.
- If two Macs edit the same document independently, check for a conflict copy and compare both versions before removing either.
- Use **Move to Trash** in TimeCraft to propagate a removal. A file removed in Finder can return from the sync folder. Earlier encrypted revisions remain there.
- If the app reports that it is waiting, check that your cloud service has finished downloading. Keep local copies and retry. See the [sync format](SYNC_FORMAT.md) for older revisions with missing history.
- **Forget Passphrase on This Mac** stops attachment sync locally. **Stop Syncing** disconnects that Mac from the shared folder. Neither action erases cloud history.

## Teams

A team shares one folder in OneDrive, Dropbox, Google Drive or iCloud Drive. Everyone logs time with TimeCraft on Mac or Windows, and each project is either personal or belongs to a team.

1. **Create:** Settings › Teams › Create a Team. Pick a folder in your cloud drive; TimeCraft creates "TimeCraft Team" inside it. Share that folder with your team, with permission to edit. Copy Invitation gives you a message to send.
2. **Join:** once the shared folder has downloaded, choose Settings › Teams › Join a Team and pick it. Check the team code with the person who invited you. TimeCraft then shows this device's code.
3. **Approve:** an owner or admin opens the team in the sidebar and chooses Review. They ask the person to read their device code, tick "The code matches", and choose the person's access and role on each project. To add another device of your own, join from it with "I am …" and approve it from a device you already use.
4. **Projects:** a new project can belong to a team (Belongs to). An existing personal project can be moved with Move to a Team. People on This Project sets who is a manager, contributor or viewer, and their role.
5. **Log time** as usual. On a team task, the running timer shows the team and your role.

The dashboard shows time by person, role or project, who is working now, and a people × projects table, and can export CSV. Contributors see everyone's time on their projects unless an admin turns that off; viewers only look. Notes can be hidden from the team in Team Settings. Your diary and ratings never leave your device.

Anyone with access to the shared folder can read its files: the settings change what TimeCraft shows, not who can read. Each device signs what it writes, so TimeCraft refuses changes made by someone without permission, and edits to the files themselves, and lists them under Settings › Teams.

**Work done together:** for a meeting, an off-site event or a trip to a government office, choose Log Shared Work… on the team dashboard. Pick the task and the time, then either Everyone on This Project or the people who took part. Each person's TimeCraft adds the time to their own entries and tells them who logged it. Anyone can delete theirs; it does not come back. Managers can untick Include Me to log time for others only; everyone else is always included. Time older than the team's lock cannot be logged.

**Tasks:** managers add and change a project's tasks. An admin can let contributors add tasks too (Team Settings › Contributors can add tasks to their projects); changing and deleting them stays with managers.

Leave Team stops syncing on this device. Choose Leave and Keep My Hours to keep a personal copy of what you logged.

## Keyboard

Command-1 to Command-7 switch sections. Shift-Command-T starts or stops the last task, Shift-Command-F starts or pauses focus, Command-period stops all timers, Control-Option-Command-T is the global start/stop hotkey.
