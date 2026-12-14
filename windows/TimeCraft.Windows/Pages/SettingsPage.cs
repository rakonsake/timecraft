using System.Diagnostics;
using System.Reflection;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using TimeCraft.Core;
using TimeCraft.Windows.Native;
using TimeCraft.Windows.UI;

namespace TimeCraft.Windows.Pages;

/// <summary>Settings. Shared settings use the Mac's keys in data.json; Windows-only ones live in windows-settings.json.</summary>
public sealed class SettingsPage(MainWindow window) : PageBase
{
    readonly MainWindow window = window;
    string section = "General";

    static readonly string[] Sections = ["General", "Windows", "Focus", "Sync", "Teams", "Backups", "Data", "About"];

    public override void Refresh()
    {
        var tabs = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 4 };
        foreach (var s in Sections)
        {
            var name = s;
            var b = new Microsoft.UI.Xaml.Controls.Primitives.ToggleButton { Content = s, IsChecked = s == section };
            b.Click += (_, _) => { section = name; Refresh(); };
            tabs.Children.Add(b);
        }
        FrameworkElement body = section switch
        {
            "Windows" => WindowsSection(),
            "Focus" => FocusSection(),
            "Sync" => SyncSection(),
            "Teams" => TeamsSection(),
            "Backups" => BackupsSection(),
            "Data" => DataSection(),
            "About" => AboutSection(),
            _ => GeneralSection(),
        };
        var page = Ui.Col(Ui.Heading("Settings"), new ScrollViewer { Content = tabs, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled }, body);
        page.Spacing = 14;
        page.MaxWidth = 820;
        page.HorizontalAlignment = HorizontalAlignment.Left;
        Content = Ui.Scroll(page);
    }

    void Set(Action<AppSettings> change)
    {
        if (Tr.ReadOnly) return;
        Tr.Change(_ => change(Tr.Settings));
    }

    FrameworkElement GeneralSection()
    {
        var s = Tr.Settings;
        var currency = new TextBox { Text = s.CurrencyCode, MaxLength = 3, Width = 90 };
        currency.LostFocus += (_, _) => { if (currency.Text.Trim().Length == 3 && currency.Text.Trim().ToUpperInvariant() != Tr.Settings.CurrencyCode) Set(x => x.CurrencyCode = currency.Text); };
        return Ui.Card(Ui.Col(
            Ui.Labeled("Currency (ISO code)", currency),
            Ui.Labeled("Time format", Ui.Combo(new[] { (TimeFormat.HoursMinutes, "Hours:Minutes (8:02)"), (TimeFormat.Decimal, "Decimal (8.03 h)") }, s.TimeFormat, v => Set(x => x.TimeFormat = v))),
            Ui.Labeled("Working day (hours)", Ui.Number(s.WorkingDayHours, 1, 24, v => Set(x => x.WorkingDayHours = v), 0.5)),
            Ui.Labeled("Show revenue", Ui.Toggle(s.ShowRevenue, v => Set(x => x.ShowRevenue = v))),
            Ui.Labeled("Several timers at once", Ui.Toggle(s.AllowSimultaneousTimers, v => Set(x => x.AllowSimultaneousTimers = v))),
            Ui.Labeled("Discard recordings shorter than (seconds)", Ui.Number(s.IgnoreShorterThanSeconds, 0, 3600, v => Set(x => x.IgnoreShorterThanSeconds = (int)v), 5)),
            Ui.Labeled("Ask about idle time after (minutes, 0 = never)", Ui.Number(s.IdleTimeoutMinutes, 0, 240, v => Set(x => x.IdleTimeoutMinutes = (int)v))),
            Ui.Labeled("Diary prompt", Ui.Combo(new[] { (DiaryPromptMode.Always, "After every recording"), (DiaryPromptMode.Over5, "For recordings over 5 minutes"), (DiaryPromptMode.Over15, "For recordings over 15 minutes"), (DiaryPromptMode.Never, "Never") }, s.DiaryPrompt, v => Set(x => x.DiaryPrompt = v), 280)),
            Ui.Labeled("Hotkey Ctrl+Alt+Shift+T", Ui.Toggle(s.HotkeyEnabled, v => { Set(x => x.HotkeyEnabled = v); window.ApplyHotkey(); }, "Stops the timer or restarts the last task", "Off")),
            Ui.Labeled("Tray tooltip", Ui.Col(
                Ui.Check("Running time", s.MenuShowRunningTime, v => Set(x => x.MenuShowRunningTime = v)),
                Ui.Check("Today's total", s.MenuShowDailyTotal, v => Set(x => x.MenuShowDailyTotal = v)))),
            Ui.Text("These settings are stored in your data file with the same names as on the Mac, but they are not synced between devices.", 12, secondary: true, wrap: true)));
    }

    FrameworkElement WindowsSection()
    {
        var p = App.Prefs;
        var size = new Slider { Minimum = 12, Maximum = 24, StepFrequency = 1, Value = p.FontSize, Width = 260 };
        size.ValueChanged += (_, e) => App.SetFontSize(e.NewValue);
        string?[] fonts = [null, "Segoe UI Variable Text", "Leelawadee UI", "Tahoma", "Segoe UI"];
        var fontBox = Ui.Combo(fonts.Select(f => (f, f ?? "System default")), p.FontFamily, v => { p.FontFamily = v; App.SavePrefs(); App.SetFontSize(p.FontSize); }, 240);
        return Ui.Card(Ui.Col(
            Ui.Labeled("Open TimeCraft when I sign in", Ui.Toggle(Startup.IsEnabled, v =>
            {
                try { Startup.Set(v); }
                catch (Exception e) when (e is UnauthorizedAccessException or System.Security.SecurityException or IOException) { _ = Ui.Info("Could not change startup", e.Message); }
            })),
            Ui.Labeled("Closing the window keeps TimeCraft in the tray", Ui.Toggle(p.CloseToTray, v => { p.CloseToTray = v; App.SavePrefs(); })),
            Ui.Labeled("Text size", Ui.Row(size, Ui.Text("Ctrl+Plus, Ctrl+Minus, Ctrl+0", 12, secondary: true))),
            Ui.Labeled("Font", fontBox),
            Ui.Text("Shortcuts: Ctrl+1 to Ctrl+6 switch sections, Ctrl+N adds a time entry, Ctrl+Shift+S stops all timers. Ctrl+Alt+Shift+T works from any app.", 12, secondary: true, wrap: true)));
    }

    FrameworkElement FocusSection()
    {
        var f = Tr.Settings.Focus;
        var presets = f.Presets;
        var presetList = new StackPanel { Spacing = 6 };
        void SavePresets() { if (!Tr.ReadOnly) Tr.Change(_ => Tr.Settings.Focus.Presets = presets); }
        foreach (var p in presets)
        {
            var preset = p;
            var name = new TextBox { Text = p.Name, Width = 160 };
            name.LostFocus += (_, _) => { if (name.Text.Trim().Length > 0 && name.Text.Trim() != preset.Name) { preset.Name = name.Text.Trim(); SavePresets(); } };
            NumberBox N(int v, Action<int> set, string label)
            {
                var n = new NumberBox { Value = v, Minimum = 1, Maximum = 240, Width = 110, Header = label, SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Compact };
                n.ValueChanged += (_, e) => { if (!double.IsNaN(e.NewValue) && (int)e.NewValue != v) { set((int)e.NewValue); SavePresets(); } };
                return n;
            }
            var remove = Ui.IconButton("", "Delete preset " + p.Name, () =>
            {
                if (presets.Count <= 1) return;
                presets.Remove(preset);
                SavePresets();
                Refresh();
            });
            remove.IsEnabled = presets.Count > 1;
            presetList.Children.Add(Ui.Row(name,
                N(p.WorkMinutes, v => preset.WorkMinutes = v, "Work"), N(p.ShortBreakMinutes, v => preset.ShortBreakMinutes = v, "Short break"),
                N(p.LongBreakMinutes, v => preset.LongBreakMinutes = v, "Long break"), N(p.IntervalsBeforeLongBreak, v => preset.IntervalsBeforeLongBreak = v, "Long break every"), remove));
        }
        presetList.Children.Add(Ui.Button("Add preset", () => { presets.Add(new FocusPreset { Name = "New preset" }); SavePresets(); Refresh(); }, ""));
        void SetF(Action<FocusSettings> change) { if (!Tr.ReadOnly) Tr.Change(_ => change(Tr.Settings.Focus)); }
        return Ui.Col(
            Ui.Card(Ui.Col(
                Ui.Labeled("Focus sessions", Ui.Toggle(f.Enabled, v => SetF(x => x.Enabled = v))),
                Ui.Labeled("Start focus when I press play", Ui.Toggle(f.FocusOnStart, v => SetF(x => x.FocusOnStart = v))),
                Ui.Labeled("Daily target (intervals)", Ui.Number(f.DailyTarget, 1, 50, v => SetF(x => x.DailyTarget = (int)v))),
                Ui.Labeled("Start breaks automatically", Ui.Toggle(f.AutoStartBreaks, v => SetF(x => x.AutoStartBreaks = v))),
                Ui.Labeled("Start the next interval automatically", Ui.Toggle(f.AutoStartWork, v => SetF(x => x.AutoStartWork = v))),
                Ui.Labeled("Notify me when an interval ends", Ui.Toggle(f.ShowNotifications, v => SetF(x => x.ShowNotifications = v))),
                Ui.Text("A work interval records time on its task. When it ends, recording stops and a break begins.", 12, secondary: true, wrap: true))),
            Ui.Card(Ui.Col(Ui.Subheading("Presets"), presetList)));
    }

    FrameworkElement TeamsSection()
    {
        var col = Ui.Col();
        col.Children.Add(Ui.Card(Ui.Col(
            Ui.Text("A team shares a folder in OneDrive, Dropbox or Google Drive. Everyone logs time with TimeCraft, and each project says whether it is personal or belongs to a team. Your personal sync and data stay as they are.", wrap: true),
            Ui.Row(Ui.Button("Create a Team…", async () => { await TeamDialogs.Create(); Refresh(); }, "", accent: true),
                   Ui.Button("Join a Team…", async () => { await TeamDialogs.Join(); Refresh(); }, "")))));
        foreach (var space in App.Teams.Spaces)
        {
            var s = space.Team;
            var me = space.Me is { } m && s is not null && s.Members.TryGetValue(m, out var mm) ? $"{mm.Name} · {TeamDialogs.Label(mm.Level)}" : space.WasRefused ? "Not approved" : "Waiting for approval";
            var card = Ui.Col(
                Ui.Subheading(space.Name),
                Ui.Labeled("Folder", Ui.Text(space.FolderPath, wrap: true)),
                Ui.Labeled("You", Ui.Text(me)),
                Ui.Labeled("This PC's code", Ui.Text(space.MyCode, bold: true)),
                s is null ? null : Ui.Labeled("People and devices", Ui.Text($"{Dialogs.Plural(s.Members.Values.Count(x => x.RemovedAt is null), "person", "people")} · {Dialogs.Plural(s.Devices.Values.Count(d => d.MemberId is not null && d.RevokedAt is null), "device")}")),
                space.State.LastSync is { } last ? Ui.Labeled("Last sync", Ui.Text(Ui.LocalDateTime(last))) : null,
                space.LastError is { } err ? Ui.Text(err, wrap: true) : null,
                space.HeldDeletions is { } n ? Ui.Button($"Send These {n} Deletions Anyway", () => { space.PushHeldDeletionsAnyway(); App.SyncTeams(announce: true); Refresh(); }) : null);
            foreach (var p in space.Problems()) card.Children.Add(Ui.Text(p, 12, wrap: true));
            var sp = space;
            card.Children.Add(Ui.Row(
                Ui.Button("Sync Now", () => { App.SyncTeams(announce: true); Refresh(); }, ""),
                Ui.Button("Copy Invitation", () =>
                {
                    var pkg = new global::Windows.ApplicationModel.DataTransfer.DataPackage();
                    pkg.SetText(TeamDialogs.Invitation(sp));
                    global::Windows.ApplicationModel.DataTransfer.Clipboard.SetContent(pkg);
                }, ""),
                Ui.Button("Leave Team…", async () => { await TeamDialogs.Leave(sp); window.RefreshTeamNav(); Refresh(); }, "")));
            col.Children.Add(Ui.Card(card));
        }
        return col;
    }

    FrameworkElement SyncSection()
    {
        var sync = App.Sync;
        var col = Ui.Col();
        col.Children.Add(new InfoBar
        {
            IsOpen = true, IsClosable = false, Severity = InfoBarSeverity.Warning, Title = "Test sync with sample data first",
            Message = "Record sync uses the same format as TimeCraft for Mac (SYNC_FORMAT.md). Until Mac and Windows have been tested together, use it only with a test profile or test data. Encrypted attachments are not synced on Windows yet.",
        });
        if (sync.Folder is null)
        {
            col.Children.Add(Ui.Text("Sync is off. Pick a folder that your cloud app keeps in step on every device, for example OneDrive. TimeCraft creates \"TimeCraft Sync\" inside it, or uses it if it is already there.", wrap: true));
            var defaultFolder = Environment.GetEnvironmentVariable("OneDrive");
            col.Children.Add(Ui.Row(
                Ui.Button("Choose folder…", () => _ = Connect(null), "", accent: true),
                defaultFolder is { Length: > 0 } ? Ui.Button("Use OneDrive", () => _ = Connect(defaultFolder), "") : null));
        }
        else
        {
            var status = new List<string> { "Folder: " + sync.Folder, "This PC: " + Environment.MachineName + " (" + sync.DeviceId + ")" };
            status.Add(sync.LastSync is { } t ? "Last sync: " + Ui.LocalDateTime(t) : "Not synced yet");
            var others = sync.Devices.Where(d => d.Key != sync.DeviceId).Select(d => d.Value).ToList();
            if (others.Count > 0) status.Add("Other devices: " + string.Join(", ", others));
            col.Children.Add(Ui.Text(string.Join("\n", status), wrap: true));
            if (sync.LastError is { } err)
                col.Children.Add(new InfoBar { IsOpen = true, IsClosable = false, Severity = InfoBarSeverity.Error, Message = err });
            if (sync.HeldDeletions is { } held)
                col.Children.Add(Ui.Col(
                    Ui.Text($"{held.Count} of {held.Of} records would be deleted on every device. TimeCraft held this back in case it is a mistake.", wrap: true),
                    Ui.Button($"Push These {held.Count} Deletions Anyway", async () =>
                    {
                        if (await Ui.Confirm("Delete on every device?", $"{held.Count} records are removed from all devices that use this folder.", "Push deletions")) { sync.PushHeldDeletionsAnyway(); App.SyncNow(); Refresh(); }
                    }, "")));
            col.Children.Add(Ui.Row(
                Ui.Button("Sync now", () => { var e = App.SyncNow(); Refresh(); if (e is not null) _ = Ui.Info("Sync problem", e); }, "", accent: true),
                Ui.Button("Open folder", () => Open(sync.Folder!), ""),
                Ui.Button("Stop syncing", async () =>
                {
                    if (await Ui.Confirm("Stop syncing?", "This PC stops reading and writing the sync folder. Your data stays here and in the folder.", "Stop syncing")) { sync.Disconnect(); Refresh(); }
                }, "")));
            col.Children.Add(Ui.Labeled("Sync automatically", Ui.Toggle(App.Prefs.SyncAutomatically, v => { App.Prefs.SyncAutomatically = v; App.SavePrefs(); })));
            col.Children.Add(Ui.Labeled("Share diary text and ratings", Ui.Toggle(sync.ShareDiary, v => { sync.SetDiarySharing(v); Refresh(); })));
            col.Children.Add(Ui.Text("Diary sharing is set separately on each device. When it is off, this PC never sends diary text or ratings and keeps its own.", 12, secondary: true, wrap: true));
        }
        return Ui.Card(col);
    }

    async Task Connect(string? folder)
    {
        if (Tr.ReadOnly) { await Ui.Info("Read-only", "Restore a backup before you turn on sync."); return; }
        folder ??= await Ui.PickFolder();
        if (folder is null) return;
        var target = RecordSync.SyncFolderFor(folder);
        var joining = Directory.Exists(target) && Directory.EnumerateFiles(target, "*.jsonl").Any();
        var message = joining
            ? $"\"{target}\" already has data from other devices. TimeCraft reads it first, then adds this PC's records. Where both changed the same record, the newest change wins.\n\nA backup is made first."
            : $"TimeCraft writes this PC's records to \"{target}\". A backup is made first.";
        if (!await Ui.Confirm("Turn on sync?", message, "Turn on sync")) return;
        try
        {
            App.SaveNow();
            Tr.Store.Save();
            Tr.Store.BackupNow();
            App.Sync.Connect(folder);
            var err = App.SyncNow();
            if (err is not null) await Ui.Info("Sync problem", err);
            else if (App.Sync.JoinConflicts > 0) await Ui.Info("Joined", $"{App.Sync.JoinConflicts} records changed on both sides; the newest change was kept.");
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            await Ui.Info("Could not turn on sync", e.Message);
        }
        Refresh();
    }

    FrameworkElement BackupsSection()
    {
        var store = Tr.Store;
        var col = Ui.Col(
            Ui.Text("TimeCraft keeps a copy of your data at least every 8 hours and before risky steps (import, restore, sync). The newest 30 copies are kept.", wrap: true),
            Ui.Row(
                Ui.Button("Back up now", () =>
                {
                    try { App.SaveNow(); store.Save(); store.BackupNow(); Refresh(); }
                    catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidOperationException) { _ = Ui.Info("Backup failed", e.Message); }
                }, "", accent: true),
                Ui.Button("Open backups folder", () => Open(store.BackupsFolder), ""),
                Ui.Button("Restore from a file…", async () => { if (await Ui.PickOpenFile(".json") is { } f) await Restore(f); }, "")));
        var files = Directory.Exists(store.BackupsFolder)
            ? Directory.GetFiles(store.BackupsFolder, "*.json").OrderByDescending(f => Path.GetFileName(f), StringComparer.Ordinal).ToList()
            : [];
        if (files.Count == 0) col.Children.Add(Ui.Text("No backups yet.", secondary: true));
        foreach (var f in files)
        {
            var path = f;
            var info = new FileInfo(f);
            col.Children.Add(Ui.Row(
                Ui.Text(info.LastWriteTime.ToString("g") + $" · {info.Length / 1024.0:0} KB", wrap: false),
                Ui.Button("Restore", () => _ = Restore(path), "")));
        }
        return Ui.Card(col);
    }

    async Task Restore(string path)
    {
        AppData backup;
        try
        {
            backup = DataStore.ReadBackup(await File.ReadAllBytesAsync(path)); // check it is ours before touching anything
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidDataException)
        {
            await Ui.Info("Could not restore", e.Message);
            return;
        }
        var summary = $"This backup has {Dialogs.Plural(backup.Clients.Count, "client")}, {Dialogs.Plural(backup.Projects.Count, "project")}, " +
                      $"{Dialogs.Plural(backup.Tasks.Count, "task")} and {Dialogs.Plural(backup.Entries.Count, "time entry", "time entries")}.";
        if (!await Ui.Confirm("Restore this backup?", summary + " Your current data is backed up first, then replaced by this copy. Running timers stop.", "Restore")) return;
        try
        {
            if (!Tr.ReadOnly) { App.Timers.StopAll(); App.SaveNow(); }
            App.Restore(path);
            await Ui.Info("Restored", "Your data was restored.");
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Text.Json.JsonException or InvalidDataException or InvalidOperationException or ArgumentException)
        {
            await Ui.Info("Could not restore", e.Message);
        }
        Refresh();
    }

    FrameworkElement DataSection()
    {
        var store = Tr.Store;
        return Ui.Card(Ui.Col(
            Ui.Text("Your data is a single file, data.json, in the same format as TimeCraft for Mac. You can copy it to a Mac's TimeCraft folder (Application Support/TimeCraft) and back.", wrap: true),
            Ui.Text(store.FilePath, 12, secondary: true, wrap: true),
            Ui.Row(
                Ui.Button("Open data folder", () => Open(store.Folder), ""),
                Ui.Button("Import CSV…", () => _ = Dialogs.ImportCsv(), ""),
                Ui.Button("Save a copy of data.json…", async () =>
                {
                    App.SaveNow();
                    if (File.Exists(store.FilePath)) await Ui.SaveBytes("TimeCraft-data", "JSON", ".json", await File.ReadAllBytesAsync(store.FilePath));
                }, ""))));
    }

    FrameworkElement AboutSection()
    {
        var version = Assembly.GetExecutingAssembly().GetName().Version?.ToString(3) ?? "0.2.0";
        return Ui.Card(Ui.Col(
            Ui.Subheading("TimeCraft for Windows " + version),
            Ui.Text("A time tracker with focus sessions and a diary. Shares its data format with TimeCraft for Mac.", wrap: true),
            Ui.Text("Not in this version yet: session file attachments and their encrypted sync, PDF reviews, distraction warnings, and .tcvault transfers.", wrap: true, secondary: true),
            Ui.Row(
                Ui.Button("Source code", () => Open("https://github.com/rakonsake/timecraft"), ""),
                Ui.Button("Error log", () => Open(Path.Combine(Tr.Store.Folder, "errors.log")), ""))));
    }

    static void Open(string target)
    {
        try { Process.Start(new ProcessStartInfo(target) { UseShellExecute = true }); }
        catch (Exception e) when (e is System.ComponentModel.Win32Exception or InvalidOperationException or FileNotFoundException) { _ = Ui.Info("Could not open", e.Message); }
    }
}
