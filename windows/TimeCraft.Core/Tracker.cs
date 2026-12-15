using System.Globalization;

namespace TimeCraft.Core;

/// <summary>
/// Time tracking operations on the loaded data, matching the Mac's Store (Store.swift).
/// Every change goes through <see cref="Change"/>, which raises <see cref="Changed"/>; the app saves and syncs from there.
/// Times are whole seconds, like the Mac's ISO 8601 dates, so records hash the same on both platforms.
/// </summary>
public sealed class Tracker(DataStore store)
{
    public DataStore Store { get; } = store;
    public AppData Data => Store.Data;
    public AppSettings Settings => new(Data.Settings);
    public bool ReadOnly => Store.LoadFailed;

    /// <summary>Raised after every change to the data.</summary>
    public event Action? Changed;
    /// <summary>Raised when a recording ends normally (the app may ask for a diary note).</summary>
    public event Action<TimeEntry>? EntryFinished;

    /// <summary>The teams on this computer (set by the app); null when there are none.</summary>
    public ITeamInfo? Teams { get; set; }

    public Guid? TeamOfTask(Guid taskId) => Task(taskId) is { } t ? Project(t.ProjectId)?.TeamId : null;

    public static readonly string[] ProjectColors = ["#3B82F6", "#10B981", "#F59E0B", "#EF4444", "#8B5CF6", "#EC4899", "#14B8A6", "#64748B"];

    public void Change(Action<AppData> change)
    {
        if (ReadOnly) throw new InvalidOperationException(Store.LoadError ?? "Data is read-only.");
        change(Data);
        Changed?.Invoke();
    }

    /// <summary>Tells listeners the data was replaced (load, restore, sync pull).</summary>
    public void NotifyReplaced() => Changed?.Invoke();

    // MARK: Lookups

    public Client? Client(Guid? id) => id is { } g ? Data.Clients.FirstOrDefault(c => c.Id == g) : null;
    public Project? Project(Guid? id) => id is { } g ? Data.Projects.FirstOrDefault(p => p.Id == g) : null;
    public TaskItem? Task(Guid? id) => id is { } g ? Data.Tasks.FirstOrDefault(t => t.Id == g) : null;
    public TimeEntry? Entry(Guid id) => Data.Entries.FirstOrDefault(e => e.Id == id);

    public IEnumerable<TaskItem> TasksFor(Guid projectId) =>
        Data.Tasks.Where(t => t.ProjectId == projectId).OrderBy(t => t.Completed).ThenBy(t => t.Name, StringComparer.CurrentCultureIgnoreCase);

    public string ProjectName(Guid taskId) => Project(Task(taskId)?.ProjectId)?.Name ?? "";
    public string ClientName(Guid taskId) => Client(Project(Task(taskId)?.ProjectId)?.ClientId)?.Name ?? "";

    /// <summary>"Client › Project › Task", skipping missing parts.</summary>
    public string Path(Guid taskId)
    {
        var t = Task(taskId);
        var p = Project(t?.ProjectId);
        var c = Client(p?.ClientId);
        return string.Join(" › ", new[] { c?.Name, p?.Name, t?.Name }.Where(s => !string.IsNullOrEmpty(s)));
    }

    public string ColorHex(Guid taskId) => Project(Task(taskId)?.ProjectId)?.ColorHex ?? "#888888";

    /// <summary>Tasks that can be picked for a timer: open tasks of active projects, plus <paramref name="including"/>.</summary>
    public List<TaskItem> TaskChoices(Guid? including = null) =>
        Data.Tasks.Where(t => t.Id == including || (!t.Completed && Project(t.ProjectId) is { Archived: false }))
            .OrderBy(t => Path(t.Id), StringComparer.CurrentCultureIgnoreCase).ToList();

    // MARK: Money and durations

    public double Rate(TaskItem t) => t.HourlyRate ?? Project(t.ProjectId)?.DefaultHourlyRate ?? 0;

    public (int Minutes, RoundingMethod Method) RoundingFor(TaskItem t)
    {
        if (t.RoundingMethod is { } m) return (t.RoundingMinutes ?? 0, m);
        var p = Project(t.ProjectId);
        return (p?.DefaultRoundingMinutes ?? 0, p?.DefaultRoundingMethod ?? RoundingMethod.None);
    }

    public static double Round(double seconds, int minutes, RoundingMethod method)
    {
        if (minutes <= 0 || method == RoundingMethod.None) return seconds;
        var unit = minutes * 60.0;
        var q = seconds / unit;
        return method switch
        {
            RoundingMethod.Down => Math.Floor(q) * unit,
            RoundingMethod.Up => Math.Ceiling(q) * unit,
            RoundingMethod.Nearest => Math.Round(q, MidpointRounding.AwayFromZero) * unit,
            _ => seconds,
        };
    }

    public static double RawSeconds(TimeEntry e, DateTimeOffset now) => Math.Max(0, ((e.End ?? now) - e.Start).TotalSeconds);

    /// <summary>Duration after the task's rounding rule. Running timers are not rounded.</summary>
    public double Duration(TimeEntry e, DateTimeOffset? now = null)
    {
        var raw = RawSeconds(e, now ?? Clock.Now());
        if (e.IsRunning || Task(e.TaskId) is not { } t) return raw;
        var r = RoundingFor(t);
        return Round(raw, r.Minutes, r.Method);
    }

    public bool IsBillable(TimeEntry e) => Task(e.TaskId)?.Billable ?? false;

    public double Amount(TimeEntry e, DateTimeOffset? now = null) =>
        Task(e.TaskId) is { Billable: true } t ? Duration(e, now) / 3600 * (RoleRate(e) ?? Rate(t)) : 0;

    /// <summary>On a team project, a role with its own hourly rate wins over the task's rate (as in the team's reports).</summary>
    public double? RoleRate(TimeEntry e) =>
        e.RoleId is { } role && TeamOfTask(e.TaskId) is { } team ? Teams?.Role(team, role)?.HourlyRate : null;

    public double TotalSeconds(Guid taskId) => Data.Entries.Where(e => e.TaskId == taskId).Sum(e => Duration(e));

    public (double Seconds, double Amount) ProjectTotals(Guid projectId)
    {
        var ids = Data.Tasks.Where(t => t.ProjectId == projectId).Select(t => t.Id).ToHashSet();
        double d = 0, a = 0;
        foreach (var e in Data.Entries.Where(e => ids.Contains(e.TaskId))) { d += Duration(e); a += Amount(e); }
        return (d, a);
    }

    /// <summary>Time recorded today (local time), counting only the part of each session after midnight.</summary>
    public double TodaySeconds(DateTimeOffset? now = null)
    {
        var n = now ?? Clock.Now();
        var dayStart = new DateTimeOffset(n.ToLocalTime().Date, n.ToLocalTime().Offset);
        double total = 0;
        foreach (var e in Data.Entries)
        {
            var end = e.End ?? n;
            if (end <= dayStart) continue;
            var from = e.Start > dayStart ? e.Start : dayStart;
            var to = end < n ? end : n;
            total += Math.Max(0, (to - from).TotalSeconds);
        }
        return total;
    }

    public string Format(double seconds, bool withSeconds = false) => FormatDuration(seconds, Settings.TimeFormat, withSeconds);

    public static string FormatDuration(double seconds, TimeFormat format, bool withSeconds = false)
    {
        var total = (long)Math.Floor(Math.Max(0, seconds));
        long h = total / 3600, m = total % 3600 / 60, s = total % 60;
        if (withSeconds) return string.Create(CultureInfo.InvariantCulture, $"{h}:{m:00}:{s:00}");
        return format == TimeFormat.Decimal
            ? (Math.Max(0, seconds) / 3600).ToString("0.00", CultureInfo.InvariantCulture) + " h"
            : string.Create(CultureInfo.InvariantCulture, $"{h}:{m:00}");
    }

    /// <summary>Parses "1:30", "1.5", "90m", "2h" into seconds.</summary>
    public static double? ParseDuration(string text)
    {
        var s = text.Trim().ToLowerInvariant().Replace(',', '.');
        if (s.Length == 0) return null;
        static double? Num(string v) => double.TryParse(v, NumberStyles.Float, CultureInfo.InvariantCulture, out var d) && d >= 0 ? d : null;
        if (s.Contains(':'))
        {
            var parts = s.Split(':').Select(Num).ToList();
            if (parts.Count < 2 || parts.Any(p => p is null)) return null;
            return parts[0]!.Value * 3600 + parts[1]!.Value * 60 + (parts.Count > 2 ? parts[2]!.Value : 0);
        }
        if (s.EndsWith('m') && Num(s[..^1]) is { } m) return m * 60;
        if (s.EndsWith('h') && Num(s[..^1]) is { } h) return h * 3600;
        return Num(s) is { } x ? x * 3600 : null;
    }

    public string Money(double value)
    {
        var code = Settings.CurrencyCode;
        if (string.IsNullOrEmpty(code)) code = "USD";
        try
        {
            if (new RegionInfo(CultureInfo.CurrentCulture.Name).ISOCurrencySymbol == code)
                return value.ToString("C", CultureInfo.CurrentCulture);
        }
        catch (ArgumentException) { }
        return value.ToString("N2", CultureInfo.CurrentCulture) + " " + code;
    }

    // MARK: Timers

    public List<TimeEntry> RunningEntries => Data.Entries.Where(e => e.IsRunning).OrderBy(e => e.Start).ToList();
    public TimeEntry? RunningEntry(Guid taskId) => Data.Entries.FirstOrDefault(e => e.TaskId == taskId && e.IsRunning);

    public TimeEntry? Start(Guid taskId, DateTimeOffset? at = null)
    {
        if (ReadOnly || Task(taskId) is null || RunningEntry(taskId) is not null) return null;
        var when = at ?? Clock.NowWholeSeconds();
        if (!Settings.AllowSimultaneousTimers) StopAll(when);
        var e = new TimeEntry { TaskId = taskId, Start = WholeSeconds(when) };
        if (TeamOfTask(taskId) is { } team && Teams?.Defaults(team, Task(taskId)!.ProjectId) is { } who)
        {
            e.MemberId = who.Member;
            e.RoleId = who.Role;
        }
        Change(d => { d.Entries.Add(e); d.LastTaskId = taskId; });
        return e;
    }

    /// <summary>Stops a running entry. Recordings shorter than the "ignore" setting are discarded. Returns the stopped entry, or null.</summary>
    public TimeEntry? Stop(Guid entryId, DateTimeOffset? at = null, bool prompt = true)
    {
        var e = Entry(entryId);
        if (e is null || !e.IsRunning || ReadOnly) return null;
        var end = WholeSeconds(at ?? Clock.NowWholeSeconds());
        if (end < e.Start) end = e.Start;
        var minimum = Settings.IgnoreShorterThanSeconds;
        if (minimum > 0 && (end - e.Start).TotalSeconds < minimum)
        {
            Change(d => d.Entries.Remove(e));
            return null;
        }
        Change(_ => e.End = end);
        if (prompt) EntryFinished?.Invoke(e);
        return e;
    }

    public void StopAll(DateTimeOffset? at = null, bool prompt = true)
    {
        foreach (var e in RunningEntries) Stop(e.Id, at, prompt);
    }

    public void Toggle(Guid taskId)
    {
        if (RunningEntry(taskId) is { } r) Stop(r.Id); else Start(taskId);
    }

    /// <summary>The task the hotkey restarts: the last one started, or the newest entry's task.</summary>
    public Guid? LastTaskId =>
        Data.LastTaskId is { } l && Task(l) is not null ? l
        : Data.Entries.OrderByDescending(e => e.Start).Select(e => (Guid?)e.TaskId).FirstOrDefault(id => Task(id) is not null);

    public void MoveStart(Guid entryId, double seconds)
    {
        if (Entry(entryId) is not { } e) return;
        Change(_ =>
        {
            var s = e.Start.AddSeconds(seconds);
            var limit = e.End ?? Clock.NowWholeSeconds();
            e.Start = s < limit ? s : limit;
        });
    }

    public List<TaskItem> RecentTasks(int limit = 6)
    {
        var seen = new HashSet<Guid>();
        var result = new List<TaskItem>();
        foreach (var e in Data.Entries.OrderByDescending(e => e.Start))
        {
            if (!seen.Add(e.TaskId) || Task(e.TaskId) is not { Completed: false } t || Project(t.ProjectId) is not { Archived: false }) continue;
            result.Add(t);
            if (result.Count == limit) break;
        }
        return result;
    }

    public static DateTimeOffset WholeSeconds(DateTimeOffset d)
    {
        var u = d.ToUniversalTime();
        return new DateTimeOffset(u.Ticks - u.Ticks % TimeSpan.TicksPerSecond, TimeSpan.Zero);
    }

    // MARK: Editing

    public void Upsert(Client c) => Change(d => Replace(d.Clients, c));
    public void Upsert(Project p) => Change(d => Replace(d.Projects, p));
    public void Upsert(TaskItem t) => Change(d => Replace(d.Tasks, t));
    public void Upsert(TimeEntry e)
    {
        e.Start = WholeSeconds(e.Start);
        if (e.End is { } end) e.End = WholeSeconds(end < e.Start ? e.Start : end);
        Change(d => Replace(d.Entries, e));
    }

    static void Replace<T>(List<T> list, T item) where T : Record
    {
        var i = list.FindIndex(x => x.Id == item.Id);
        if (i >= 0) list[i] = item; else list.Add(item);
    }

    public void DeleteClient(Guid id) => Change(d =>
    {
        d.Clients.RemoveAll(c => c.Id == id);
        foreach (var p in d.Projects.Where(p => p.ClientId == id)) p.ClientId = null;
    });

    public void DeleteProject(Guid id) => Change(d =>
    {
        var taskIds = d.Tasks.Where(t => t.ProjectId == id).Select(t => t.Id).ToHashSet();
        d.Entries.RemoveAll(e => taskIds.Contains(e.TaskId));
        d.FocusIntervals.RemoveAll(f => f.TaskId is { } t && taskIds.Contains(t));
        d.Tasks.RemoveAll(t => t.ProjectId == id);
        d.Projects.RemoveAll(p => p.Id == id);
    });

    public void DeleteTask(Guid id) => Change(d =>
    {
        d.Entries.RemoveAll(e => e.TaskId == id);
        d.FocusIntervals.RemoveAll(f => f.TaskId == id);
        d.Tasks.RemoveAll(t => t.Id == id);
    });

    /// <summary>Deletes time entries and the focus work intervals they were recorded in.</summary>
    public void DeleteEntries(IReadOnlyCollection<Guid> ids) => Change(d =>
    {
        var set = ids.ToHashSet();
        var removed = d.Entries.Where(e => set.Contains(e.Id)).ToList();
        d.Entries.RemoveAll(e => set.Contains(e.Id));
        var now = Clock.Now();
        d.FocusIntervals.RemoveAll(i =>
        {
            if (i.Phase != FocusPhase.Work) return false;
            if (i.EntryIds.Any(set.Contains)) return true;
            if (i.EntryIds.Count > 0) return false;
            return removed.Any(e => e.TaskId == i.TaskId && e.Start < i.End.AddSeconds(1) && (e.End ?? now) > i.Start.AddSeconds(-1));
        });
    });

    public void UpdateEntries(IEnumerable<Guid> ids, Action<TimeEntry> change)
    {
        var set = ids.ToHashSet();
        Change(d => { foreach (var e in d.Entries.Where(e => set.Contains(e.Id))) change(e); });
    }

    public void SetArchived(Guid projectId, bool archived)
    {
        if (Project(projectId) is not { } p) return;
        if (archived)
        {
            var taskIds = Data.Tasks.Where(t => t.ProjectId == projectId).Select(t => t.Id).ToHashSet();
            foreach (var e in RunningEntries.Where(e => taskIds.Contains(e.TaskId))) Stop(e.Id);
        }
        Change(_ => p.Archived = archived);
    }

    public int CompletedFocusCount(DateTime localDay, Guid? taskId = null) =>
        Data.FocusIntervals.Count(f => f.Phase == FocusPhase.Work && f.Completed && f.Start.ToLocalTime().Date == localDay.Date && (taskId is null || f.TaskId == taskId));

    public int CompletedFocusCount(Guid taskId) =>
        Data.FocusIntervals.Count(f => f.Phase == FocusPhase.Work && f.Completed && f.TaskId == taskId);

    public int EntryCount(Guid projectId)
    {
        var ids = Data.Tasks.Where(t => t.ProjectId == projectId).Select(t => t.Id).ToHashSet();
        return Data.Entries.Count(e => ids.Contains(e.TaskId));
    }

    /// <summary>The entry's own tags plus its task's tags, without duplicates (case-insensitive).</summary>
    public List<string> TagsFor(TimeEntry e) => Tags.Parse(Tags.Text([.. e.Tags, .. Task(e.TaskId)?.Tags ?? []]));

    public List<string> AllTags()
    {
        var seen = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        foreach (var t in Data.Tasks) foreach (var tag in t.Tags) seen.TryAdd(tag, tag);
        foreach (var e in Data.Entries) foreach (var tag in e.Tags) seen.TryAdd(tag, tag);
        return seen.Values.OrderBy(s => s, StringComparer.CurrentCultureIgnoreCase).ToList();
    }

    /// <summary>A new manual entry: the hour ending at the last 5-minute mark.</summary>
    public static TimeEntry Manual(Guid taskId)
    {
        var now = Clock.NowWholeSeconds().ToLocalTime();
        var end = now.AddSeconds(-now.Second).AddMinutes(-(now.Minute % 5));
        return new TimeEntry { TaskId = taskId, Start = end.AddHours(-1).ToUniversalTime(), End = end.ToUniversalTime() };
    }
}

public static class Tags
{
    /// <summary>"Meeting, #research,  meeting" → ["Meeting", "research"]. Commas separate tags.</summary>
    public static List<string> Parse(string text)
    {
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var result = new List<string>();
        foreach (var raw in text.Split(','))
        {
            var t = raw.Trim().TrimStart('#').Trim();
            if (t.Length > 0 && seen.Add(t)) result.Add(t);
        }
        return result;
    }

    public static string Text(IEnumerable<string> tags) => string.Join(", ", tags);
}

/// <summary>What the core needs to know about teams: names, roles and who this person is in each.</summary>
public interface ITeamInfo
{
    string? TeamName(Guid team);
    /// <summary>This person's member id and default role on a team project.</summary>
    (Guid Member, Guid? Role)? Defaults(Guid team, Guid projectId);
    TeamRole? Role(Guid team, Guid roleId);
    IReadOnlyList<TeamRole> Roles(Guid team);
}
