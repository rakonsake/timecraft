# Changelog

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
