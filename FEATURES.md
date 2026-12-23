# What you can do with TimeCraft

[Windows guide](docs/WINDOWS.md) · [Mac guide](USER-GUIDE.md) · [Changelog](CHANGELOG.md)

## Platform comparison

| Workflow | Windows 0.1.0 | macOS 0.9.12 |
| --- | --- | --- |
| Clients, projects, tasks, tags, budgets, and due dates | Yes | Yes |
| Manual entries, timers, parallel timers, and idle handling | System tray | Menu bar |
| Start or stop from another app | Ctrl+Alt+Shift+T | Control+Option+Command+T |
| Rates, rounding, billable time, billed and paid status | Yes | Yes |
| Focus presets, work intervals, breaks, daily goals, and history | Yes | Yes |
| Diary prompts, notes, ratings, and search | Yes | Yes |
| Time reports and charts | Daily bars and grouped totals | Bar and donut charts |
| CSV import with date mapping and duplicate checks | Yes | Yes |
| Entry CSV and JSON, summary CSV | Yes | Yes |
| Weekly and monthly Review with PDF export | Unavailable | Yes |
| Alarm sounds when an interval ends | Windows sound | TimeCraft sounds, macOS sounds, or your own file; keeps ringing |
| Distraction alerts and app hiding during Focus | Unavailable | Yes |
| Font, text size, and launch at login | Yes | Yes |
| Personal record sync via a shared folder | PC and Mac | PC and Mac |
| Backups and recovery | JSON snapshots | Snapshots with session files |
| Attach copies and sync encrypted documents | Unavailable | Mac to Mac |
| Encrypted vault and folder transfers | Unavailable | Yes |

The sections below describe shared workflows and Mac-specific controls. See the [Windows guide](docs/WINDOWS.md) for PC shortcuts and setup.

## Track client work

- Organize work by client, project, and task. Start a timer from a task or add a time entry manually.
- On Mac, use the menu bar for quick controls. Press **Control–Option–Command–T** from another app to stop the current timer or restart the last task.
- Track billable time and mark entries as billed or paid. Filter reports before exporting them.
- Import CSV files with column mapping, date format selection, Buddhist Era year conversion, and a duplicate preview.

## Focus and reflect

Choose work and break intervals, set a daily target, or give a task its own Focus preset. On macOS, during a work interval, TimeCraft can warn you when a selected app comes to the foreground and optionally hide it. It does not block websites.

Review completed intervals, distractions, and focus patterns by hour or weekday. Add a rating and diary text to record how the session went.

## Find a session

Task tags carry over to sessions. Add session tags for details that apply only to one entry. Combine filters and search terms in Time Entries, Reports, or Diary.

| Search | What it finds |
| --- | --- |
| `#ux project:web >1h` | Longer UX sessions on matching projects |
| `client:studio is:unbilled` | Unbilled work for matching clients |
| `has:diary rating:4` | Entries with diary text and a rating of at least four |

## Work as a team

- Share a team folder in your cloud drive. Each project is personal or belongs to a team.
- See who worked on what, in which role, and for how long: by person, role or project, with who is working now and CSV export.
- Owner and Admin roles for the team. Manager, Contributor and Viewer for each project. Roles can carry their own hourly rate.
- Devices are approved by checking a code, and every change is signed. Changes from people without permission are refused.
- Reports group by role or by source, and lists filter by source (personal or a team).
- Log shared work (a meeting, an event, an errand) once for everyone on a project or the people chosen; it becomes each person's own entry.
- Optional: contributors can add tasks to their projects.

## Decide what to share

Session files and PDF reviews are Mac features. Work notes and diary settings apply on both platforms.

| Information | How TimeCraft handles it |
| --- | --- |
| Work notes | Included in entry CSV and JSON exports and in record sync |
| Diary text and ratings | Excluded from entry CSV and JSON reports and never sent to a team. Check diary sharing separately on each Mac. |
| Team entries | Times, roles and notes go to the team folder. Admins can hide notes from the team. |
| Session files | Attached as copies. Editing the original does not change the attached document. |
| Weekly or monthly reviews | Export a PDF with project, day, tag, and Focus summaries. Diary text is optional. |

Daily charts split a session at local midnight. With rounding off, a session from 23:30 to 00:30 contributes 30 minutes to each day. Entry exports and billing assign the whole session to its start date. Choose Summary CSV for daily allocations.

## Adapt the Mac interface

Choose a font and a base size from 12 to 24 points. Use **Command–Plus**, **Command–Minus**, and **Command–0** to adjust or reset text size. **Command–1** through **Command–7** switch sections. Some system controls and charts have independent sizing.
