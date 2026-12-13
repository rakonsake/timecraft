# Changelog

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
