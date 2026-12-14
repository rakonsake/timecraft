TimeCraft for Windows 0.1.0
===========================

Install
1. Unzip this folder anywhere you like, for example to
   %LOCALAPPDATA%\Programs\TimeCraft
2. Run TimeCraft.exe. Nothing else needs to be installed (the .NET and
   Windows App SDK runtimes are included).
3. Windows may show "Windows protected your PC" because the app is not
   signed yet: choose "More info", then "Run anyway".

Your data
- Stored in %LOCALAPPDATA%\TimeCraft\data.json, in the same format as
  TimeCraft for Mac. Backups are in the Backups folder beside it.
- Uninstall: quit TimeCraft from its tray icon, turn off "Open TimeCraft
  when I sign in" first if you turned it on, then delete the app folder.
  Delete %LOCALAPPDATA%\TimeCraft only if you also want to remove your data.

Use
- Press play on a task in Projects to start its timer.
- Ctrl+Alt+Shift+T from any app stops the timer or restarts the last task.
- Closing the window keeps TimeCraft in the tray (notification area).
  Right-click the tray icon to start recent tasks or quit.

Sync
- Off until you turn it on in Settings > Sync. Test it with sample data
  before using it with your real data.

Source: https://github.com/rakonsake/timecraft
