# TimeCraft for Windows 0.1.0

[Platform comparison](../FEATURES.md) · [Mac guide](../USER-GUIDE.md) · [Windows architecture](WINDOWS_ARCHITECTURE.md)

## Install the x64 preview

1. Sign in to GitHub and open [Windows Core CI](https://github.com/rakonsake/timecraft/actions/workflows/windows.yml). Choose a successful run on the **main** branch. Use a run that includes **Windows app (build, smoke test, ZIP)**.
2. Download **TimeCraft-Windows-x64** from **Artifacts**. Extract the outer archive to find the application ZIP and its SHA-256 file. Downloads are retained for 30 days. If no artifact is available, [build from source](../CONTRIBUTING.md#build-and-test-on-windows).
3. From that folder, open PowerShell and compare the two values below. Stop if they differ. The checksum detects a corrupted download. It does not establish the publisher's identity.

```powershell
(Get-FileHash -Algorithm SHA256 .\TimeCraft-Windows-0.1.0-x64.zip).Hash
Get-Content .\TimeCraft-Windows-0.1.0-x64.zip.sha256
```

4. Extract the inner ZIP into a separate programs folder such as `%LOCALAPPDATA%\Programs`. Keep the DLLs and resources beside **TimeCraft.exe**. The ZIP includes the .NET and Windows App SDK runtimes. The preview is unsigned and Windows may display a warning. Only run builds you trust.

## First session

- In **Projects**, choose **New Project**, add a task, then press play. For existing records use **Import CSV**. Review the column mapping and dates before importing.
- **Ctrl+Alt+Shift+T** stops the running timer or resumes the last task when the hotkey is enabled. Right-click the tray icon for recent tasks and Quit. Closing the window can leave the app running.
- In **Settings → General**, choose your time format, currency, idle prompt, diary prompt, and whether multiple timers can run. In **Settings → Windows**, adjust sign-in, tray behavior, font, and text size. Use **Ctrl+Plus**, **Ctrl+Minus**, or **Ctrl+0** for text size.
- Set work and break presets in **Settings → Focus**. In **Focus**, pause or skip a phase, check today's intervals, and view weekly completions and your most active hours.
- In **Time Entries**, edit a record or mark it billed or paid. Use **Diary** to revisit notes and ratings. **Reports** shows time by client, project, task, day, or tag and exports entry CSV, entry JSON, or summary CSV.

## Sync a PC and Mac

1. Back up both devices. Start with sample records in separate test profiles. A new shared folder can receive all records in a connected profile.
2. Make a private folder in OneDrive and wait until it is visible locally on both devices. Use the same folder on both computers. Keep the live application data folders outside OneDrive.
3. In **Settings → Sync** on Mac, review **Sync diary text and ratings**. On a fresh Windows profile sharing defaults to off. Windows shows **Share diary text and ratings** after connecting. On a PC that previously shared a diary, disable sharing before switching folders. Work notes are included in readable record logs even when diary sharing is off.
4. Choose the shared folder on the first device. Wait for its **TimeCraft Sync** directory to arrive, then choose the same parent on the second device. Windows also offers **Use OneDrive** when detected. For a custom subfolder use **Choose folder…** on both devices.
5. Select **Sync now** on Windows and **Sync Now** on Mac after the cloud client finishes downloading. Check that a test task appears on both. Start a timer on one device and confirm the same running entry on the other. Stop it once and check that the end time arrives.

Windows checks about once a minute when automatic sync is enabled and the app is running. Cloud delivery can take longer. If an entry is missing, check folder selection, cloud status, system clocks, and sync warnings before editing it again. Record conflicts use the newest change to the whole record. Deletions propagate. **Stop syncing** disconnects the device but leaves the files in place.

Windows 0.1.0 does not exchange session attachments or import Mac encrypted vaults. Leave the Mac's encrypted attachment directory intact. See [format notes](../SYNC_FORMAT.md).

## Backup, recovery, and updates

**Settings → Backups** offers **Back up now**, a backup list, and **Restore from a file…** for JSON backups. The app retains up to 30 snapshots. A restore replaces records and stops running timers. Check sync before restoring because changes can reach other devices. If loading fails, restore a known good backup before resuming work.

**Settings → Data** opens the data folder and can save a copy of `data.json`. This copy contains private records. Keep it outside the repository and shared sync folder.

Before an update, stop timers, make a backup, disable sign-in launch if the path will change, and quit from the tray. Extract the new app into a fresh folder, open it, verify the records, and re-enable sign-in launch if needed. To uninstall, disable sign-in launch, quit, and remove only the extracted program folder. Keep `%LOCALAPPDATA%\TimeCraft` to retain your data.
