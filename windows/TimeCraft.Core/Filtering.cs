using System.Globalization;

namespace TimeCraft.Core;

public enum RangePreset { Today, Yesterday, ThisWeek, LastWeek, ThisMonth, LastMonth, Last30, ThisYear, All, Custom }
/// <summary>As on the Mac: Billed means billed and not yet paid.</summary>
public enum BillingFilter { All, Unbilled, Billed, Paid }

/// <summary>A local-time date range. Weeks start on the culture's first day of the week, as on the Mac.</summary>
public sealed class RangeSelection
{
    public RangePreset Preset { get; set; } = RangePreset.ThisWeek;
    public DateTime CustomStart { get; set; } = DateTime.Today.AddDays(-6);
    public DateTime CustomEnd { get; set; } = DateTime.Today;

    public static string Label(RangePreset p) => p switch
    {
        RangePreset.Today => "Today", RangePreset.Yesterday => "Yesterday", RangePreset.ThisWeek => "This Week",
        RangePreset.LastWeek => "Last Week", RangePreset.ThisMonth => "This Month", RangePreset.LastMonth => "Last Month",
        RangePreset.Last30 => "Last 30 Days", RangePreset.ThisYear => "This Year", RangePreset.All => "All Time", _ => "Custom",
    };

    /// <summary>[Start, End) in local time, or null for all time.</summary>
    public (DateTimeOffset Start, DateTimeOffset End)? Interval(DateTime? todayLocal = null)
    {
        var today = (todayLocal ?? Clock.Now().LocalDateTime).Date;
        var first = CultureInfo.CurrentCulture.DateTimeFormat.FirstDayOfWeek;
        DateTime weekStart = today.AddDays(-(((int)today.DayOfWeek - (int)first + 7) % 7));
        DateTime monthStart = new(today.Year, today.Month, 1);
        (DateTime s, DateTime e)? r = Preset switch
        {
            RangePreset.Today => (today, today.AddDays(1)),
            RangePreset.Yesterday => (today.AddDays(-1), today),
            RangePreset.ThisWeek => (weekStart, weekStart.AddDays(7)),
            RangePreset.LastWeek => (weekStart.AddDays(-7), weekStart),
            RangePreset.ThisMonth => (monthStart, monthStart.AddMonths(1)),
            RangePreset.LastMonth => (monthStart.AddMonths(-1), monthStart),
            RangePreset.Last30 => (today.AddDays(-29), today.AddDays(1)),
            RangePreset.ThisYear => (new DateTime(today.Year, 1, 1), new DateTime(today.Year + 1, 1, 1)),
            RangePreset.Custom => (CustomStart.Date, CustomEnd.Date < CustomStart.Date ? CustomStart.Date.AddDays(1) : CustomEnd.Date.AddDays(1)),
            _ => null,
        };
        return r is { } x ? (Local(x.s), Local(x.e)) : null;
    }

    static DateTimeOffset Local(DateTime d) => new(DateTime.SpecifyKind(d, DateTimeKind.Unspecified), TimeZoneInfo.Local.GetUtcOffset(d));

    public string FileLabel()
    {
        if (Interval() is not { } i) return "all-time";
        return i.Start.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) + "_to_" + i.End.AddSeconds(-1).ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
    }
}

public sealed class EntryFilter
{
    public RangeSelection Range { get; set; } = new();
    public Guid? ClientId { get; set; }
    public Guid? ProjectId { get; set; }
    public Guid? TaskId { get; set; }
    public string? Tag { get; set; }
    /// <summary>null = everything, "personal", or a team id in lower case.</summary>
    public string? Source { get; set; }
    public BillingFilter Billing { get; set; } = BillingFilter.All;
    public bool IncludeNonBillable { get; set; } = true;
    public string Query { get; set; } = "";
    /// <summary>The Diary searches diary text too; other lists do not.</summary>
    public bool SearchDiary { get; set; }

    public static string Label(BillingFilter f) => f switch
    {
        BillingFilter.Unbilled => "Unbilled", BillingFilter.Billed => "Billed, not paid", BillingFilter.Paid => "Paid", _ => "Any billing status",
    };

    public static bool Matches(BillingFilter f, TimeEntry e) => f switch
    {
        BillingFilter.Unbilled => !e.Billed && !e.Paid,
        BillingFilter.Billed => e.Billed && !e.Paid,
        BillingFilter.Paid => e.Paid,
        _ => true,
    };
}

/// <summary>
/// Search text with operators, all combined with AND (SmartQuery in Search.swift):
/// words, "exact phrase", -exclude, #tag, project:/p:, client:/c:, task:/t:, &gt;1h &lt;30m,
/// is:billed|paid|unbilled|running|billable|nonbillable, has:diary|note|tags|rating, rating:4.
/// </summary>
public sealed class SmartQuery
{
    public List<string> Words { get; } = [];
    public List<string> Excluded { get; } = [];
    public List<string> TagNames { get; } = [];
    public List<string> Project { get; } = [];
    public List<string> Client { get; } = [];
    public List<string> TaskNames { get; } = [];
    public double? MinSeconds { get; private set; }
    public double? MaxSeconds { get; private set; }
    public HashSet<string> Flags { get; } = [];
    public HashSet<string> Has { get; } = [];
    public int? MinRating { get; private set; }

    public const string Help = "Words search notes, tasks, projects, clients and tags. Combine with:\n#tag · project:name · client:name · task:name · \"exact phrase\" · -exclude\n>1h · <30m · is:billed · is:paid · is:unbilled · is:running · has:diary · has:note · rating:4";

    public bool IsEmpty => Words.Count + Excluded.Count + TagNames.Count + Project.Count + Client.Count + TaskNames.Count + Flags.Count + Has.Count == 0
        && MinSeconds is null && MaxSeconds is null && MinRating is null;

    public SmartQuery(string text)
    {
        foreach (var token in Tokenize(text))
        {
            var lower = token.ToLowerInvariant();
            string? After(params string[] prefixes)
            {
                foreach (var p in prefixes)
                    if (lower.StartsWith(p, StringComparison.Ordinal)) return token.Length > p.Length ? token[p.Length..] : null;
                return null;
            }
            if (token.StartsWith('#') && token.Length > 1) TagNames.Add(token[1..]);
            else if (token.StartsWith('-') && token.Length > 1) Excluded.Add(token[1..]);
            else if (After("project:", "p:") is { } p) Project.Add(p);
            else if (After("client:", "c:") is { } c) Client.Add(c);
            else if (After("task:", "t:") is { } t) TaskNames.Add(t);
            else if (After("is:") is { } f) Flags.Add(f.ToLowerInvariant());
            else if (After("has:") is { } h) Has.Add(h.ToLowerInvariant());
            else if (After("rating>=", "rating:", "rating>") is { } r && int.TryParse(r, NumberStyles.Integer, CultureInfo.InvariantCulture, out var n))
                MinRating = lower.StartsWith("rating>", StringComparison.Ordinal) && !lower.StartsWith("rating>=", StringComparison.Ordinal) ? n + 1 : n;
            else if (DurationBound(lower) is { } d) { if (d.Min) MinSeconds = d.Seconds; else MaxSeconds = d.Seconds; }
            else Words.Add(token);
        }
    }

    public static List<string> Tokenize(string text)
    {
        var result = new List<string>();
        var current = new System.Text.StringBuilder();
        var quoted = false;
        foreach (var ch in text)
        {
            if (ch is '"' or '“' or '”') quoted = !quoted;
            else if (char.IsWhiteSpace(ch) && !quoted) { if (current.Length > 0) { result.Add(current.ToString()); current.Clear(); } }
            else current.Append(ch);
        }
        if (current.Length > 0) result.Add(current.ToString());
        return result;
    }

    /// <summary>"&gt;1h", "&gt;=90m", "&lt;1.5h", "&lt;45" (minutes) → bound in seconds.</summary>
    public static (bool Min, double Seconds)? DurationBound(string token)
    {
        bool min;
        string t;
        if (token.StartsWith(">=", StringComparison.Ordinal)) { min = true; t = token[2..]; }
        else if (token.StartsWith("<=", StringComparison.Ordinal)) { min = false; t = token[2..]; }
        else if (token.StartsWith('>')) { min = true; t = token[1..]; }
        else if (token.StartsWith('<')) { min = false; t = token[1..]; }
        else return null;
        double unit = 60;
        if (t.EndsWith('h')) { unit = 3600; t = t[..^1]; }
        else if (t.EndsWith("min", StringComparison.Ordinal)) t = t[..^3];
        else if (t.EndsWith('m')) t = t[..^1];
        return double.TryParse(t, NumberStyles.Float, CultureInfo.InvariantCulture, out var n) && n >= 0 ? (min, n * unit) : null;
    }
}

public static class EntrySearch
{
    static readonly CompareInfo Compare = CultureInfo.InvariantCulture.CompareInfo;
    const CompareOptions Loose = CompareOptions.IgnoreCase | CompareOptions.IgnoreNonSpace;

    static bool Contains(string text, string needle) => Compare.IndexOf(text, needle, Loose) >= 0;
    static bool Same(string a, string b) => Compare.Compare(a, b, Loose) == 0;

    public static bool Matches(this Tracker tr, TimeEntry e, SmartQuery q, bool includeDiary = false)
    {
        if (q.IsEmpty) return true;
        var t = tr.Task(e.TaskId);
        var p = tr.Project(t?.ProjectId);
        var c = tr.Client(p?.ClientId);
        var tags = tr.TagsFor(e);
        var hay = new List<string> { e.Note, t?.Name ?? "", p?.Name ?? "", c?.Name ?? "" };
        hay.AddRange(tags);
        if (includeDiary) hay.Add(e.Diary);
        var text = string.Join("\n", hay);
        if (q.Words.Any(w => !Contains(text, w))) return false;
        if (q.Excluded.Any(w => Contains(text, w))) return false;
        if (q.TagNames.Any(tag => !tags.Any(x => Same(x, tag)))) return false;
        if (q.Project.Any(v => !Contains(p?.Name ?? "", v))) return false;
        if (q.Client.Any(v => !Contains(c?.Name ?? "", v))) return false;
        if (q.TaskNames.Any(v => !Contains(t?.Name ?? "", v))) return false;
        var seconds = tr.Duration(e);
        if (q.MinSeconds is { } mn && seconds < mn) return false;
        if (q.MaxSeconds is { } mx && seconds > mx) return false;
        foreach (var f in q.Flags)
        {
            var ok = f switch
            {
                "billed" => e.Billed,
                "paid" => e.Paid,
                "unbilled" or "open" => !e.Billed && !e.Paid,
                "running" => e.IsRunning,
                "billable" => t?.Billable ?? false,
                "nonbillable" or "non-billable" => !(t?.Billable ?? false),
                _ => true,
            };
            if (!ok) return false;
        }
        foreach (var h in q.Has)
        {
            var ok = h switch
            {
                "diary" => e.Diary.Length > 0,
                "note" or "notes" => e.Note.Length > 0,
                "tag" or "tags" => tags.Count > 0,
                "rating" => e.Rating is not null,
                _ => true,
            };
            if (!ok) return false;
        }
        return q.MinRating is not { } r || (e.Rating ?? 0) >= r;
    }

    /// <summary>Entries matching the filter, newest first. With <paramref name="includeOverlaps"/>, sessions that started before the range but run into it count too.</summary>
    /// <summary>A team this computer has left no longer narrows the list (its choice is gone from the filter bar too).</summary>
    static bool SourceStillExists(Tracker tr, string src) =>
        src == "personal" || !Guid.TryParse(src, out var team) || tr.Teams?.TeamName(team) is not null;

    public static List<TimeEntry> Filtered(this Tracker tr, EntryFilter f, bool includeOverlaps = false)
    {
        var range = f.Range.Interval();
        var q = new SmartQuery(f.Query);
        var now = Clock.Now();
        return tr.Data.Entries.Where(e =>
        {
            if (range is { } r)
            {
                if (e.Start >= r.End) return false;
                if (e.Start < r.Start && !(includeOverlaps && (e.End ?? now) > r.Start)) return false;
            }
            if (tr.Task(e.TaskId) is not { } t) return false;
            if (f.ProjectId is { } pid && t.ProjectId != pid) return false;
            if (f.ClientId is { } cid && tr.Project(t.ProjectId)?.ClientId != cid) return false;
            if (!f.IncludeNonBillable && !t.Billable) return false;
            if (f.TaskId is { } tid && e.TaskId != tid) return false;
            if (f.Source is { } src && SourceStillExists(tr, src) && tr.SourceSlice(e).Key != src) return false;
            if (f.Tag is { } tag && !tr.TagsFor(e).Any(x => string.Equals(x, tag, StringComparison.OrdinalIgnoreCase))) return false;
            if (!EntryFilter.Matches(f.Billing, e)) return false;
            return q.IsEmpty || tr.Matches(e, q, f.SearchDiary);
        }).OrderByDescending(e => e.Start).ToList();
    }
}
