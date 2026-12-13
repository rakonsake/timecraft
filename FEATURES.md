# TimeCraft feature inventory

Sources: the Tyme website (all-features page, read 2026-12-09) and the Tyme2 app installed on your Mac
(version 2019.21: its menus, settings screens, text strings and AppleScript dictionary).
Tyme today (Tyme 3, subscription) has more than your Tyme2. Rows marked **T3** exist only in the current subscription app.

Status: ✅ in v0.1 · 🔜 planned next · 💤 later / optional · ✖️ not planned (needs a server, phone or paid partner)

## Structure
| Feature | In Tyme2 | Status |
|---|---|---|
| Clients (Tyme calls them categories) → Projects → Tasks | yes | ✅ |
| Sub-tasks | yes | 🔜 |
| Project color, notes, start and due date | yes | ✅ |
| Default hourly rate per project, inherited by tasks | yes | ✅ |
| Custom hourly rate per task | yes | ✅ |
| Daily rate instead of hourly | yes | 💤 |
| Billable / non-billable tasks | yes | ✅ |
| Rounding (down / up / nearest, 1–60 min), per project or per task | yes | ✅ |
| Planned time and planned budget with progress | yes | ✅ |
| Recurring budgets (monthly retainers) | T3 | 💤 |
| Mark task complete, archive project | yes | ✅ |
| Fixed-rate items and expenses | yes | 🔜 |
| Mileage tasks | yes (iPhone only) | ✖️ |

## Timers
| Feature | In Tyme2 | Status |
|---|---|---|
| Start/stop timer per task | yes | ✅ |
| Running timer always visible in the menu bar | yes | ✅ |
| Menu bar shows running time, today's total, task name (each optional) | yes | ✅ |
| Menu bar popup: recent tasks, start any task, stop | yes | ✅ |
| Several timers at once (optional) | yes | ✅ |
| Turn back start time of a running timer | yes | ✅ (5 or 15 min) |
| Note on a running timer | yes | ✅ |
| Note dialog when starting/stopping | yes | 🔜 |
| Idle detection: stop at idle time, stop and restart, or keep | yes | ✅ |
| Ask before quitting with a running timer | yes | ✅ |
| Ignore very short entries | T3 | ✅ |
| Global hotkey: start/stop last task | yes | ✅ (⌃⌥⌘T) |
| Global hotkeys: show/hide app, open menu, edit note | yes | 🔜 |
| Cluster mode (one total per task per day) | yes | 💤 |

## Entries and billing
| Feature | In Tyme2 | Status |
|---|---|---|
| Manual time entries (start/end or duration) | yes | ✅ |
| Edit, duplicate, delete entries | yes | ✅ |
| Billing state: unbilled / billed / paid, bulk marking | yes | ✅ |
| Filter by period, client, project, billing state | yes | ✅ |
| Search projects and tasks | yes | ✅ |
| Search inside notes | yes | 🔜 |
| Undo / redo | T3 | 🔜 |

## Reports and export
| Feature | In Tyme2 | Status |
|---|---|---|
| Totals: time, billable, non-billable, revenue, unbilled | yes | ✅ |
| Group by client, project, task or day | yes | ✅ |
| Hours-per-day chart with working-day line | yes | ✅ |
| CSV export of entries (opens in Excel/Numbers) | yes | ✅ |
| JSON export | yes | ✅ |
| Summary CSV | — | ✅ |
| Mark exported entries as billed | yes | ✅ |
| PDF / HTML timesheet | yes | 🔜 |
| Statistics: breaks, overtime, longest day, forecast | yes | 🔜 |
| Working-day length setting | yes | ✅ |

## Data
| Feature | In Tyme2 | Status |
|---|---|---|
| Local storage, no account, no subscription | — | ✅ (JSON file in Application Support) |
| Automatic backups, restore from backup | yes | ✅ (every 8 h, keeps 30) |
| Import existing time data | — | ✅ CSV import with column mapping (0.9.0). Direct Tyme 2 import was removed in 0.9.9: TimeCraft stays independent of Tyme. |
| CSV import with column mapping | yes | 🔜 |
| iCloud sync with iPhone/iPad | yes | 💤 (no iPhone app planned) |
| Calendar sync | yes | 💤 |
| Reminders: no timer today, still working, deadline, budget | yes | 🔜 |
| Launch at login | yes | ✅ |
| Light/dark mode | yes | ✅ (follows macOS) |

## Focus sessions (from Be Focused Pro)
| Feature | In Be Focused Pro | Status |
|---|---|---|
| Work / short break / long break intervals, adjustable lengths | yes | ✅ |
| Long break after N intervals | yes | ✅ |
| Daily target of intervals, with progress dots | yes | ✅ |
| Start, pause, skip, end; auto-start breaks and next interval | yes | ✅ |
| Focus on a task: work intervals record time to that task | — (TimeCraft idea) | ✅ |
| Estimated intervals per task, done vs. estimate | yes | ✅ |
| Alarm sounds with volume, optional ticking with volume, silence during breaks | yes | ✅ |
| Notifications when an interval ends | yes | ✅ |
| Countdown in the menu bar, controls in the popup | — | ✅ |
| Chart of intervals per day (last 14 days), today's interval log | yes | ✅ |
| Different timer settings per task | yes (2.0) | 🔜 |
| Tags on tasks, filter stats by tag | yes | 🔜 |
| Export intervals to CSV | yes | 🔜 |
| Block distracting apps and websites | yes | 💤 |
| Shortcuts app actions | yes | 💤 |

## Work diary
| Feature | Status |
|---|---|
| Popup after every finished recording: what you worked on, a private diary, a 1–5 focus rating | ✅ |
| Choose when it appears: always, over 5 min, over 15 min, never | ✅ |
| Several finished recordings are asked about one after another | ✅ |
| Diary screen: sessions grouped by day, search, double-click to edit | ✅ |
| Export the diary as Markdown | ✅ |
| Diary text stays private: not in CSV/JSON exports | ✅ |

## Not planned
Team accounts and team server, iPhone/Watch apps, geofencing, invoicing partner exports
(Lexware, sevdesk, GrandTotal), AI/MCP server, Siri shortcuts. Each can be revisited if you want it.
