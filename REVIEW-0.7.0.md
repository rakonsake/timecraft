# TimeCraft 0.7.0 review · 12 December 2026

The installed copy in /Applications is 0.5.1. The workspace bundle is 0.7.0, ad-hoc signed for Apple silicon and requires macOS 14+. README.md still says 13. The project has no Git history here. Preserve a separate copy of the source and data before upgrading.

## Findings in priority order

These are code paths found by inspection. The examples are suggested regression tests using disposable records.

1. **Critical – failed startup load can propagate deletions.** Store.swift lines 64–80 treats a missing or unreadable file as empty. On decode failure even the recovery copy can fail silently. backupNow() saves the empty model before copying it (lines 125–134). TimeCraftApp.swift lines 57–62 starts sync regardless. Sync.swift lines 148–191 pushes before pulling and treats previously synced records absent from memory as deleted. Block writes, rotation and sync until loading succeeds or the user explicitly recovers. Test missing, inaccessible and malformed data with an existing sync state. Expect no file replacement or outgoing deletions.
2. **High – billing changes after cancellation or failure.** ReportsView.swift lines 227–238 marks finished entries billed when the option is enabled. Support.swift lines 107–120 returns no success status. Return a success flag and only mark the exported IDs on success. Test Cancel, write failure and successful CSV and JSON saves.
3. **High – delayed focus completion can inflate tracked time.** Focus.swift lines 155–187 and 206–209 cap focus history at the deadline but stop the linked task using the current time. Simulate sleep during a 25-minute session and wake after 40 minutes with idle handling disabled. Both records should end at 25 minutes.
4. **Medium – midnight boundaries disagree.** Store.swift lines 241–255 clips today's live total but filters reports by start time. ReportCharts.swift lines 70–78 places all duration into the starting bucket. With rounding off, 23:30 to 00:30 yields 30 minutes in today's counter and zero in today's report. Split overlaps for summaries and charts while retaining one source entry for billing.
5. **Privacy – diary text travels with sync.** ReportsView.swift omits the diary from standard entry exports. Sync.swift lines 265–280 serializes whole entries, including diary and rating, to readable change logs. Full backups and explicit Markdown exports also contain diary text. Use a private sync folder and disclose this in sync settings. Old change logs can retain earlier text after edits.

## Feature inventory from source

| Area | Implemented | Gaps or limits |
|---|---|---|
| Projects | Clients, projects, tasks, colors, dates, notes, estimates, planned budgets, rates, rounding, billable flag, completion and archive | No subtasks, daily rates, recurring budgets, fixed fees, expenses or mileage |
| Tracking | Menu bar controls and display options, recent tasks, concurrent timers, start adjustments, idle choices, short-entry minimum, quit prompt, login launch, global Control–Option–Command–T | No start-note dialog, cluster mode or global window/menu/note shortcuts |
| Entries | Manual entry, edit, duplicate, delete, bulk billing, paid status, period/client/project/billing filters | Note search is in Diary. No general record undo/redo |
| Focus | Editable Pomodoro and Deep work presets, optional task, work and short/long breaks, pause/resume/skip/stop, auto transitions, targets, task estimates, sounds, notifications, menu countdown, 14-day chart and daily log | Shift–Command–F is an app command. No saved preset per task, tags, blocking, interval CSV or Shortcuts actions |
| Diary | Queued prompts, duration thresholds, work note, diary, 1–5 rating, search, editing, Markdown export | A taskless focus session creates no entry to prompt on. Pause and stop-on-quit suppress prompts |
| Reports | Time, revenue and billing totals, client/project/task/day tables, donut and stacked bars, day/month/year bar buckets, hover details, working-day line, CSV/JSON entries and summary CSV | Day grouping charts use project slices. No PDF/HTML timesheet, overtime or forecasting |
| Storage | Local JSON, backup checks at startup and hourly with an eight-hour threshold, 30 retained backups, restore, optional shared-folder Mac sync including focus history | Settings stay local. No Tyme2 or mapped CSV import, calendar sync, deadline/budget reminders or DMG in this workspace |

The original FEATURES.md also excludes team services, mobile/watch apps, geofencing and partner integrations. The [current Tyme overview](https://www.tyme-app.com/en/) describes broader team and cross-device features. The older Tyme2 comparison relies on the local feature inventory. The Claude artifact was inaccessible and Tyme2 was not located in the standard Applications folders.

## Verification scope

The package has no Swift test target. tests/sync_test.sh launches two GUI instances and prints results without assertions. It was not run against the user's desktop. UI interactions, live sync, migration, and restore remain unverified. No application code or user data was changed.

A clean release build succeeded in a temporary copy using bash build.sh and macOS SDK 26.5. Plain swift build -c release failed with the default SDK 27.2 because the SwiftUIMacros plugin was missing. Use the project script on this Mac.
