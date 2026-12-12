# TimeCraft 0.8.0 for Mac

Open Settings with Command–Comma. In General, Open at Login reflects the system registration on this Mac. If macOS requires approval, use Open Login Items. Enable this only for the installed copy.

## Focus and readability

In Focus, turn on Enable Focus to show the sidebar, task checkboxes and Shift–Command–F. End an active focus session before disabling the feature. Start Focus with task timers shares its value with the task checkbox. Leave it off for ordinary time tracking.

In Appearance, choose an installed font and a base size of 13–20 points. Small labels use two points less. Restore defaults returns to System at 14 points. These preferences stay on this Mac. System menus, some native controls, chart axes and the large countdown have independent sizing.

## Reviewing work

In Reports, choose a period, expand Sessions · comments and files and select Review. The work note appears in CSV and JSON entry reports. Diary text and the optional rating stay out of those reports. Diary text travels with record sync, full transfers, backups and explicit diary exports. Save commits text and rating edits. Skip discards those edits.

Use Attach copies for documents such as TXT, Markdown, Word, PowerPoint, spreadsheets, PDF and images. Select a filename to reveal the copy in Finder. Attaching and moving copies to Trash take effect immediately, even if you skip text edits. A session cannot hold two files of the same name.

Copies live under ~/Library/Application Support/TimeCraft/Attachments/<session UUID>/. Moving the original is safe. Changes to the original do not update the copy. Deleting a session leaves copies available for recovery from a database backup. Remove unwanted files before deleting a session to reclaim space.

Daily summaries and charts split time at local midnight, allocating rounding once across all days. A 23:30–00:30 session contributes half an hour to each day with rounding off. Entry CSV, entry JSON and billing use the whole session on its start date. Use Summary CSV for daily allocations.

## Moving to another Mac

1. Stop timers. In Settings › Data select Export Folder and choose a destination outside the live data and sync folders.
2. Move the entire new TimeCraft-… folder to the other Mac. Keep it private. The folder is unencrypted. The JSON manifest contains a complete database snapshot, including diary and settings, and SHA-256 file checksums. Only documents for existing entries are included.
3. In TimeCraft 0.8.0 choose Settings › Data › Import Folder and select that folder. Check the new session count before confirming. Verify a few sessions and files before disposing of the source copy.

Import adds missing clients, projects, tasks, entries and focus history by ID. Matching local records and preferences win. Names alone do not identify duplicates. A differently edited file with the same name in the same session stops the import. The importer checks file contents and saves a database snapshot first. Only import trusted folders. On a connected Mac the new records can then sync. Attachments require a folder transfer on each Mac.

Automatic JSON backups cover records only. Keep separate copies of transfer folders to protect documents. Large transfers may temporarily pause the interface. This format is for TimeCraft. Tyme2 exports require a separate importer.
