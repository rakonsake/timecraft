using Microsoft.UI.Dispatching;
using Microsoft.Win32;
using TimeCraft.Core;

namespace TimeCraft.Windows;

/// <summary>
/// The app's single source of truth: data store, tracker, focus engine, sync and timers,
/// all used on the UI thread. Pages listen to <see cref="DataChanged"/> and <see cref="Ticked"/>.
/// </summary>
public sealed class AppState
{
    public static AppState Current { get; private set; } = null!;

    public DataStore Store { get; }
    public Tracker Tracker { get; }
    public FocusEngine Focus { get; }
    public TimerControl Timers { get; }
    public RecordSync Sync { get; }
    public TeamManager Teams { get; }
    public IdleMonitor Idle { get; } = new();
    public Prefs Prefs { get; }
    public string? LastError { get; set; }

    /// <summary>Data changed (debounced a little): refresh lists.</summary>
    public event Action? DataChanged;
    /// <summary>Once a second: refresh running times.</summary>
    public event Action? Ticked;
    /// <summary>Prefs that affect the whole window changed (font size).</summary>
    public event Action? AppearanceChanged;
    /// <summary>A notification for the person: title, message.</summary>
    public event Action<string, string>? Notify;
    /// <summary>A recording ended and wants a diary note.</summary>
    public event Action<TimeEntry>? DiaryRequested;
    /// <summary>The person came back after idle time while a timer ran.</summary>
    public event Action<DateTimeOffset>? IdleReturned;

    readonly DispatcherQueue queue;
    readonly DispatcherQueueTimer saveTimer, changedTimer, tickTimer, syncTimer, slowTimer, teamTimer;
    bool dirty;

    AppState(DispatcherQueue queue)
    {
        this.queue = queue;
        Store = new DataStore(DataStore.DefaultFolder());
        Store.Load();
        Prefs = Prefs.Load(Store.Folder);
        Tracker = new Tracker(Store);
        Focus = new FocusEngine(Tracker);
        Timers = new TimerControl(Tracker, Focus);
        Sync = new RecordSync(Store, Environment.MachineName, MachineId());
        Teams = new TeamManager(Store, new Native.DpapiKeyProtector(), MachineId());
        Tracker.Teams = Teams;

        saveTimer = Timer(TimeSpan.FromSeconds(1.5), repeat: false, SaveNow);
        changedTimer = Timer(TimeSpan.FromMilliseconds(80), repeat: false, () => DataChanged?.Invoke());
        tickTimer = Timer(TimeSpan.FromSeconds(1), repeat: true, OnTick);
        syncTimer = Timer(TimeSpan.FromSeconds(60), repeat: true, () => SyncNow(quiet: true));
        slowTimer = Timer(TimeSpan.FromMinutes(30), repeat: true, BackupIfNeeded);
        teamTimer = Timer(TimeSpan.FromSeconds(15), repeat: true, () => SyncTeams());

        Tracker.Changed += () =>
        {
            dirty = true;
            saveTimer.Stop(); saveTimer.Start();
            changedTimer.Stop(); changedTimer.Start();
        };
        Tracker.EntryFinished += e =>
        {
            if (Tracker.Settings.DiaryPromptMinimumSeconds is { } min && Tracker.Duration(e) >= min) DiaryRequested?.Invoke(e);
        };
        Focus.Alarm += (title, body) =>
        {
            Native.Win32.MessageBeep(0x40);
            if (Tracker.Settings.Focus.ShowNotifications) Notify?.Invoke(title, body);
        };
        Focus.StateChanged += () => { changedTimer.Stop(); changedTimer.Start(); };
        Idle.Returned += since => IdleReturned?.Invoke(since);
    }

    public static AppState Create(DispatcherQueue queue)
    {
        Current = new AppState(queue);
        Current.Start();
        return Current;
    }

    DispatcherQueueTimer Timer(TimeSpan interval, bool repeat, Action action)
    {
        var t = queue.CreateTimer();
        t.Interval = interval;
        t.IsRepeating = repeat;
        t.Tick += (_, _) =>
        {
            try { action(); }
            catch (Exception e) { LastError = e.Message; }
        };
        return t;
    }

    void Start()
    {
        tickTimer.Start();
        syncTimer.Start();
        slowTimer.Start();
        teamTimer.Start();
        BackupIfNeeded();
        if (Teams.Spaces.Count > 0) queue.TryEnqueue(() => SyncTeams());
        if (Sync.Folder is not null && Prefs.SyncAutomatically) queue.TryEnqueue(() => SyncNow(quiet: true));
    }

    int idleCheck;
    void OnTick()
    {
        Focus.Tick();
        if (++idleCheck % 5 == 0)
            Idle.Update(Native.Win32.IdleSeconds(), Tracker.Settings.IdleTimeoutMinutes, Tracker.RunningEntries.Count > 0);
        Ticked?.Invoke();
    }

    public void SaveNow()
    {
        saveTimer.Stop();
        if (!dirty || Store.LoadFailed) return;
        try
        {
            Store.Save();
            dirty = false;
            if (Teams.Spaces.Count > 0) queue.TryEnqueue(DispatcherQueuePriority.Low, () => SyncTeams());
            if (Sync.Folder is not null && Prefs.SyncAutomatically)
            {
                syncTimer.Stop();
                syncTimer.Start();
                queue.TryEnqueue(DispatcherQueuePriority.Low, () => SyncNow(quiet: true));
            }
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidOperationException)
        {
            LastError = "Could not save: " + e.Message;
            Notify?.Invoke("TimeCraft could not save", e.Message);
        }
    }

    /// <summary>Runs one sync round on the UI thread. Returns the error, if any.</summary>
    public string? SyncNow(bool quiet = false)
    {
        if (Sync.Folder is null) return null;
        if (quiet && !Prefs.SyncAutomatically) return null;
        var before = Store.Data;
        Sync.SyncNow();
        if (!ReferenceEquals(before, Store.Data)) Tracker.NotifyReplaced();
        if (!quiet || Sync.HeldDeletions is not null) DataChanged?.Invoke();
        return Sync.LastError;
    }

    /// <summary>One round with every team folder: sends this PC's changes, reads everyone else's.</summary>
    public void SyncTeams(bool announce = false)
    {
        if (Teams.Spaces.Count == 0 || Store.LoadFailed) return;
        if (dirty) SaveNow();
        var before = Teams.Spaces.ToDictionary(s => s.Id, s => (s.Team?.Members.Count, s.OpenRequests.Count(), s.Team?.Entries.Count, s.Me));
        var data = TcJson.Canonical(TeamSlices.AllTeams(Store.Data));
        foreach (var s in Teams.Spaces.ToList())
        {
            try
            {
                s.SyncNow();
                // The person is usually on another page when a change is undone: tell them.
                if (s.LastReverted > 0) Notify?.Invoke("Team change undone", s.LastError ?? "");
                if (s.RecoveryNotice is { } rn && recoveryNotified.Add(s.Id)) Notify?.Invoke(s.Name + ": team copy rebuilt", rn);
                var shownShared = sharedNotified.TryGetValue(s.Id, out var n) ? n : 0;
                if (s.SharedAdded.Count > shownShared)
                    Notify?.Invoke(s.Name + ": time added for you", string.Join("\n", s.SharedAdded.Skip(shownShared).Select(w => SharedWorkLine(s, w))));
                sharedNotified[s.Id] = s.SharedAdded.Count;
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidOperationException) { s.LastError = e.Message; }
        }
        var changed = data != TcJson.Canonical(TeamSlices.AllTeams(Store.Data));
        if (changed) Tracker.NotifyReplaced();
        var after = Teams.Spaces.ToDictionary(s => s.Id, s => (s.Team?.Members.Count, s.OpenRequests.Count(), s.Team?.Entries.Count, s.Me));
        if (announce || changed || !before.SequenceEqual(after)) { TeamsChanged?.Invoke(); DataChanged?.Invoke(); }
    }

    readonly Dictionary<Guid, int> sharedNotified = [];
    readonly HashSet<Guid> recoveryNotified = [];

    /// <summary>"Nok: Website › Site visit, 14 Dec 09:00–12:00 — note".</summary>
    public static string SharedWorkLine(TeamSpace space, TeamSharedWork w)
    {
        var s = space.Team;
        var who = s is not null && s.Members.TryGetValue(w.Organizer, out var m) ? m.Name : "Someone";
        var task = s is not null && s.Tasks.TryGetValue(w.TaskId, out var t)
            ? (s.Projects.TryGetValue(t.ProjectId, out var p) ? p.Name : "") + " › " + t.Name : "—";
        var start = DateTimeOffset.UnixEpoch.AddSeconds(w.Start);
        var end = DateTimeOffset.UnixEpoch.AddSeconds(w.End);
        return $"{who}: {task}, {UI.Ui.LocalDateTime(start)}–{UI.Ui.LocalTime(end)}" + (w.Note.Length > 0 ? " — " + w.Note : "");
    }

    /// <summary>Team membership, requests or team hours changed.</summary>
    public event Action? TeamsChanged;

    public void BackupIfNeeded()
    {
        if (Store.LoadFailed || !File.Exists(Store.FilePath)) return;
        var newest = Directory.Exists(Store.BackupsFolder)
            ? Directory.GetFiles(Store.BackupsFolder, "*.json").Select(File.GetLastWriteTimeUtc).DefaultIfEmpty(DateTime.MinValue).Max()
            : DateTime.MinValue;
        if (DateTime.UtcNow - newest < TimeSpan.FromHours(8)) return;
        SaveNow();
        try { Store.BackupNow(); }
        catch (IOException e) { LastError = "Backup failed: " + e.Message; }
    }

    public void SetFontSize(double size)
    {
        Prefs.FontSize = Math.Clamp(size, 12, 24);
        Prefs.Save(Store.Folder);
        AppearanceChanged?.Invoke();
    }

    public void SavePrefs() => Prefs.Save(Store.Folder);

    /// <summary>Restores a backup file and tells every page.</summary>
    public void Restore(string path)
    {
        Focus.Reset();
        Store.Restore(path);
        dirty = false;
        Tracker.NotifyReplaced();
        DataChanged?.Invoke();
    }

    public void Shutdown()
    {
        tickTimer.Stop();
        syncTimer.Stop();
        slowTimer.Stop();
        teamTimer.Stop();
        dirty = true;
        SaveNow();
        foreach (var s in Teams.Spaces)
        {
            try { s.SyncNow(); } catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidOperationException) { }
        }
        if (Sync.Folder is not null && Prefs.SyncAutomatically && !Store.LoadFailed)
        {
            try { Sync.SyncNow(); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        }
    }

    /// <summary>A stable id for this PC, so a copied profile on another PC gets its own sync device id.</summary>
    public static string MachineId()
    {
        try
        {
            using var k = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine, RegistryView.Registry64).OpenSubKey(@"SOFTWARE\Microsoft\Cryptography");
            if (k?.GetValue("MachineGuid") is string g && g.Length > 0) return g;
        }
        catch (Exception e) when (e is UnauthorizedAccessException or System.Security.SecurityException or IOException) { }
        return Environment.MachineName;
    }
}
