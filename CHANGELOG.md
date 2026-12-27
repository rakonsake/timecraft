# Changelog

## 0.10.2
From the independent review of 0.10.1 (Mac).

- Changing your own alarm sound removes only the copy TimeCraft made of the previous one. 0.10.1 cleared everything else in its Sounds folder. A file there with the same name is no longer written over.
- The alarm ends exactly at the time you set, with a short fade. Glass for 2 seconds used to ring on for about 3.15 seconds. "Until I stop it" now ends at 10 minutes sharp.

## 0.10.1
The focus alarm is hard to miss (Mac).

- The alarm strikes the sound several times instead of once: for 2 seconds, every half second, unless you change it. Settings › Focus › Sounds sets how long it rings (1 to 60 seconds, or until you stop it, up to 10 minutes) and how fast it repeats. Play lets you hear exactly that.
- Use My Own Sound… takes any MP3, M4A, WAV or AIFF file. TimeCraft keeps its own copy.
- A notice stays on top of other apps, in every space, until you close it. It has Stop Alarm, and a button for the next phase when that does not start by itself.
- The default alarm volume goes from 80 % to 100 %.

## 0.10.0 (Windows 0.2.0)
Team time tracking: a team shares a folder in a cloud drive, and everyone logs time to it with TimeCraft on Mac or Windows.

- Teams: create a team in a shared folder, or join one. A new device is approved after checking its code. Owner and Admin work team-wide. Manager, Contributor and Viewer are set per project. Roles (Designer, Developer…) can have their own hourly rate.
- Every device signs what it writes, so changes nobody approved are refused and reported. The folder format is in TEAM_FORMAT.md.
- Each project is personal or belongs to a team. An admin can move a personal project into a team; a backup is made first.
- Team dashboard: time by person, role or project for today, this week or this month, who is working now, people × projects, and CSV export. A badge shows join requests.
- Timers on team tasks record your role, and you can change it in the running timer or the entry editor. Reports group by role or by source, and the entry lists filter by source (personal or a team).
- Your personal data and personal sync are unchanged: team records are never written to data.json or the personal sync folder. Diary text and ratings never go to the team. Leaving a team can keep a personal copy of your hours.
- Shared work: log a meeting, an off-site event or an errand once, for everyone on the project or the people you choose. Each person's TimeCraft adds it to their own time; anyone can delete theirs and it does not come back.
- Team setting: contributors can add tasks to their projects (off by default). Changing and deleting tasks stays with managers.
- Windows GUI test (W19–W25): an attendee who syncs after a lock was turned on still gets shared work accepted before it; the "rebuilt" notice stays until dismissed; Windows retries a file replace that another program briefly blocks ("Access to the path is denied").
- Safety (ChatGPT's third review): turning a lock on later keeps time already accepted (the lock in force when a line was signed decides); the local team copy carries its checksum inside the same file, written in one atomic step (so an interrupted save keeps the last complete copy), so deleting your last entry offline is sent after a restart instead of being undone. TEAM_FORMAT.md now explains the member-clock limit.
- Safety (ChatGPT's second review): a team copy that decodes but is empty (such as `{}`) is rebuilt like a damaged one, and a sync that would delete every team record is held; taking access away (or turning off "contributors can add tasks") keeps earlier tasks and time; leaving again after a failed try still stops the team timer; shared work older than the team's lock is refused up front, and success is reported only when the team has it. Managers can log shared work for others without including themselves.
- Safety (from ChatGPT's review): a damaged or missing local team copy is rebuilt from the folder without sending deletions; edits that could not be written are kept and sent later; a failed move into a team keeps the project personal; leaving a team stops and sends a running timer first, and kept hours keep their role's rate; team totals count an entry across midnight once.
- Windows: the same team features, with the team key protected by Windows (DPAPI).

## 0.9.12 (2026-12-13)
From the independent review of 0.9.11.

- Attachments: a document synced before and unchanged since is no longer sent again while the sync folder shows none of its history. A Mac whose cloud service was still downloading could otherwise bring back a document removed on another Mac. Sync now reports that it is waiting. New or edited documents are still sent.
- Attachments: a gap in pre-0.9.11 history is timed from when this Mac first sees it, not from the age of the versions, so old versions seen for the first time still wait. When the wait ends without the missing version, the newest version wins, and an older version is never brought back over a newer removal: it stays in the sync folder and is reported.
- 1 new regression check covering both cases.

## Windows 0.1.0 (2026-12-14)

- First Windows desktop preview with WinUI 3, tray controls, a global timer shortcut, idle handling, sign-in launch, and text preferences.
- Track projects, budgets, rates, tags, and billing. Record diary entries and ratings, use Focus presets, and review time by day or category.
- Import CSV with column mapping and export entries or summaries. Restore local JSON snapshots.
- Sync personal records with macOS through a shared folder. Editing a note preserves the recorded seconds when the times are unchanged.
- The project team reported that all six manual OneDrive record sync checks (T1–T6) passed between Windows and macOS. This covers personal records only. The [Windows guide](docs/WINDOWS.md) explains the setup and limitations.

## 0.9.11 (2026-12-13)
From the independent review of 0.9.10. Attachment sync now keeps each document's history, so the order in which a cloud service delivers files no longer matters.

- Every encrypted version carries its history (the revisions it replaces, nearest first), and each Mac remembers the history it has verified. A version that arrives before the ones in between (V1 and V3 before V2) is placed correctly: a removal is applied instead of being mistaken for a concurrent edit that brought the document back on both Macs, and a plain edit no longer leaves a "(conflict …)" copy. Older Macs ignore the extra history and keep working.
- A document removed on another Mac is remembered as removed. If the sync folder hides that removal for a while, the older version is not brought back; the sync reports that it is waiting.
- Versions written before 0.9.11 carry no history. When two of them look concurrent because one in between is missing, nothing is merged until it arrives, or until three days have passed.
- 1 new regression check covering these cases.

## 0.9.10 (2026-12-13)
From the independent review of 0.9.9.

- Attachments: when the sync folder showed an older revision with the same content as this Mac's (history A, B, then A again, arriving in pieces), 0.9.9 remembered that older revision as its base, so the next partial view could briefly roll the document back to B, or briefly remove a document that had been put back. Now a revision is only remembered when it is newer than this Mac's. 1 new regression check covering both cases.

## 0.9.9 (2026-12-13)
Sync reliability, from the independent review of 0.9.8 (each case reproduced first, then made a regression check), and one removal.

- Record sync, reconnecting: Connect no longer forgets what this Mac already synced when it is the same folder, and it always reads the folder before sending anything. Before, a Mac that reconnected sent its old copy of every record stamped "now", which overwrote newer changes made on other devices. Records changed both here and elsewhere while apart keep the other device's newer version; Settings › Sync says how many, and this Mac's version is in the backup made when connecting.
- Attachments: each change gets its own random revision id, separate from the content. Before, returning a document to earlier content (A, B, then A again) reused A's id, so a sync folder that had not caught up could roll it back to B; a document restored after a removal could be removed again the same way.
- A removal made in TimeCraft stays pending until it is written to the sync folder, also while the folder does not show the document yet.
- Removed: direct import from Tyme 2 (and the Automation permission it needed). CSV import stays, for files from TimeCraft, spreadsheets or any other tracker.

## 0.9.8 (2026-12-13)
Fixes from the independent review of 0.9.7. ChatGPT's sync probes were reproduced on the Mac first.

- No rollback: a version from the sync folder replaces this Mac's copy only if it was made after this Mac's version (it names it as an ancestor). If the sync folder shows only older versions (not yet downloaded, or the newest is damaged), the document is kept and the sync reports "waiting for the sync folder".
- Removals waiting to be sent are stored with the sync state for one sync folder and key, so they never apply to another folder. A removal is only recorded for a document that was synced with the current folder.
- Conflict copies are sent in the same pass that creates them, so the other Macs get them on their next sync.
- 2 new regression checks; the conflict check now expects the copy after one pass.

## 0.9.7 (2026-12-13)
Fixes from the independent review of 0.9.6. All four sync scenarios from the review were reproduced first and are now regression checks.

- Attachment removals: only a document moved to the Trash in TimeCraft is removed on the other Macs (a list of pending removals is kept next to data.json). A document that is unreadable is left alone and reported; one that is missing, even a whole attachments folder, is restored from the sync folder. The 0.9.6 "more than 10 at once" rule is no longer needed and is gone.
- Every version and removal in the sync folder is decrypted and checked (AES-GCM, session, file name, content tag) before it is used. A damaged or unrecognised file is ignored and reported.
- Offline edits on two Macs: each version now names the version it replaces. Two versions replacing the same one are both kept: the newest under the file's name, the other as "name (conflict xxxxxx).ext", named the same on every Mac. File names in the sync folder gain a fourth part (the parent); 0.9.6 names are still read.
- Review/PDF: turning off Non-billable now counts as a filter for focus figures; Clear resets it.
- Packaging: the DMG is made with hdiutil create from a copy without extended attributes (makehybrid had added Finder info to every file), build.sh clears extended attributes before signing, and package-dmg.sh now checks the signature inside the image and after copying the app out.

## 0.9.6 (2026-12-13)
Fixes from the independent review of 0.9.5.

- Import: duplicate detection compared start and end to the minute and also merged rows of the same file, so two short sessions in one minute imported as one. Now only sessions already in TimeCraft are skipped, matched to the second and one for one; the preview lists the skipped rows, and "Skip sessions already in TimeCraft" can be turned off.
- Encrypted attachment sync now syncs edits and removals. Each document is a series of encrypted versions; the newest wins. Each Mac remembers the version it last synced, so a local edit or removal is told apart from one made on another Mac. Edited on both Macs: both copies are kept ("name (other Mac).ext"). Removed: the other Macs move it to the Trash, and it no longer comes back. More than 10 documents vanishing at once (most of those synced) is held, not spread. Earlier versions stay in the sync folder.
- Attachment key: reloaded when the sync folder changes, checked against the folder's key file before every sync, and a Keychain save that fails is now reported instead of shown as saved.
- Review/PDF: focus figures (intervals, ratings) follow the report's client, project, task, tag and search filter.
- Sync folder files are written whole to a hidden temporary name and then moved into place, never over an existing file. (The first 0.9.6 draft asked Foundation for both at once, which it refuses with a crash; the new tests caught it before release.)
- Tests: 6 new regression checks for these cases.

## 0.9.5 (2026-12-13)
One batch covering the planned 0.8.3 to 0.9.5 releases.

- 0.8.3 Interface: text size up to 24 pt with Command-Plus/Minus/0; Command-1…7 switch sections; accessibility labels for icon-only buttons and combined labels for summary tiles; build copies go to build/app.noindex so Spotlight and Launchpad only list the installed app.
- 0.9.0 Import: CSV import with column mapping, date-order choice, Buddhist-era years, past-midnight sessions, name matching and duplicate skipping, backup first. Experimental direct import from Tyme 2 via AppleScript (untested: Tyme 2 is not installed on the development Mac).
- 0.9.1 Tags on tasks and sessions; filters by task and tag; smart search with operators (#tag, project:, client:, task:, >1h, <30m, is:, has:, rating:, -exclude, "phrases") in Time Entries, Reports and Diary; tags in CSV/JSON exports; per-task focus preset.
- 0.9.2 Encrypted attachment sync through the sync folder (AES-256-GCM, PBKDF2-SHA256 600k passphrase key in the Keychain, hidden file names, add-only). Replaces 0.8.1's plain "Exchange attachment copies", with a button to trash old plain copies.
- 0.9.3 Review section (week/month) with comparison to the previous period, project bars, daily chart, tags, notes; A4 PDF export; Reports › Export › Report as PDF.
- 0.9.5 Distraction nudges during focus (count, notice, optional hide) and Focus insights (completion rate, distractions, streak, rating with/without focus, best hours and weekdays).
- Data: new optional fields tags (tasks, entries), focusPresetID (tasks), distractions (focus intervals), distractingApps/distractionAction (settings). Older versions ignore them, but an older version that edits a record drops its tags on sync, so update every Mac.

## 0.8.2 (2026-12-12)
Reliability release. No data format change.

- Sync no longer stalls when TimeCraft is in the background. Cause, measured on 0.8.1: macOS App Nap paused the 15-second sync check, so one of three test runs never received the other Mac's change within 4 minutes (3 of 3 passed with App Nap off). TimeCraft now asks macOS not to nap while sync is on, a timer is recording, or a focus session runs. The Mac can still sleep when idle.
- The same fix keeps focus-interval end alarms and automatic recording stops on time when TimeCraft is in the background.
- Automatic backups run in the background, so large attachments no longer freeze the window. "Back Up Now" shows when it is busy.
- A missing or unreadable attachment no longer stops the whole backup. The backup is saved without that file and TimeCraft names it in a warning.
- Measured: attachment copies in backups are APFS clones, so 30 backups of unchanged files take no extra disk space (5 copies of a 300 MB file used 0 MB).

## 0.8.1
Recovery Mode, attachment copies in backups, optional diary sync, encrypted .tcvault transfers, attachment exchange through the sync folder.

## 0.8.0
Appearance (font and size), Focus on/off, Open at Login, session review with attachments, transfer folders, reports split at midnight.

## 0.7.1
Sync safety (no pushes after a failed load, hold on mass deletions), export cancel fix, focus over sleep fix.
