using System.Globalization;
using System.Text;
using System.Text.Json.Nodes;

namespace TimeCraft.Core;

public enum ReportGrouping { Client, Project, Task, Day, Tag, Role, Source }

public sealed class ReportRow
{
    public string Key { get; init; } = "";
    public string Name { get; init; } = "";
    public string ColorHex { get; init; } = "#888888";
    public string SortKey { get; init; } = "";
    public double Seconds { get; set; }
    public double BillableSeconds { get; set; }
    public double Amount { get; set; }
    public double UnbilledAmount { get; set; }
}

/// <summary>A piece of a session that falls on one local day, with its share of the rounded total.</summary>
public sealed record DayPart(TimeEntry Entry, DateTimeOffset Start, DateTimeOffset End, double Seconds)
{
    public DateTime LocalDay => Start.ToLocalTime().Date;
}

public static class Reports
{
    /// <summary>Personal, or the team a session's project belongs to (the Mac's sourceSlice).</summary>
    public static (string Key, string Name, string Color) SourceSlice(this Tracker tr, TimeEntry e) =>
        tr.TeamOfTask(e.TaskId) is { } team
            ? (GuidText.Lower(team), tr.Teams?.TeamName(team) ?? "Team", "#4338CA")
            : ("personal", "Personal", "#0E9F9A");

    public static (string Key, string Name, string Color) RoleSlice(this Tracker tr, TimeEntry e)
    {
        var team = tr.TeamOfTask(e.TaskId);
        if (team is { } t && e.RoleId is { } r && tr.Teams?.Role(t, r) is { } role) return (GuidText.Lower(role.Id), role.Name, role.ColorHex);
        return ("none", team is null ? "Personal (no role)" : "No role", "#888888");
    }

    /// <summary>Groupings that make sense with the data at hand: Role and Source only once there is a team.</summary>
    public static IEnumerable<ReportGrouping> Available(Tracker tr) =>
        Enum.GetValues<ReportGrouping>().Where(g => g is not (ReportGrouping.Role or ReportGrouping.Source) || tr.Data.Projects.Any(p => p.TeamId is not null));

    /// <summary>
    /// Splits sessions at local midnight and clips them to the range, allocating each session's rounded
    /// duration in proportion (Store.reportDays on the Mac). Only for summaries and charts.
    /// </summary>
    public static List<DayPart> ReportDays(this Tracker tr, IEnumerable<TimeEntry> sessions,
        (DateTimeOffset Start, DateTimeOffset End)? range, DateTimeOffset? now = null)
    {
        var n = now ?? Clock.Now();
        var result = new List<DayPart>();
        foreach (var s in sessions)
        {
            var end = s.End ?? n;
            var cursor = range is { } r1 && r1.Start > s.Start ? r1.Start : s.Start;
            var limit = range is { } r2 && r2.End < end ? r2.End : end;
            if (cursor >= limit) continue;
            var raw = (end - s.Start).TotalSeconds;
            var ratio = raw > 0 ? tr.Duration(s, n) / raw : 0;
            while (cursor < limit)
            {
                var local = cursor.ToLocalTime();
                var nextMidnight = local.Date.AddDays(1);
                var dayEnd = new DateTimeOffset(nextMidnight, TimeZoneInfo.Local.GetUtcOffset(nextMidnight));
                var partEnd = dayEnd < limit ? dayEnd : limit;
                if (partEnd <= cursor) break;
                result.Add(new DayPart(s, cursor, partEnd, (partEnd - cursor).TotalSeconds * ratio));
                cursor = partEnd;
            }
        }
        return result;
    }

    public static List<ReportRow> BuildRows(this Tracker tr, IEnumerable<DayPart> parts, ReportGrouping grouping)
    {
        var rows = new Dictionary<string, ReportRow>();
        void Add(string key, Func<ReportRow> make, DayPart part, TaskItem t)
        {
            if (!rows.TryGetValue(key, out var row)) rows[key] = row = make();
            row.Seconds += part.Seconds;
            if (t.Billable) row.BillableSeconds += part.Seconds;
            var amount = t.Billable ? part.Seconds / 3600 * tr.Rate(t) : 0;
            row.Amount += amount;
            if (!part.Entry.Billed && !part.Entry.Paid) row.UnbilledAmount += amount;
        }
        foreach (var part in parts)
        {
            if (tr.Task(part.Entry.TaskId) is not { } t) continue;
            var p = tr.Project(t.ProjectId);
            var c = tr.Client(p?.ClientId);
            switch (grouping)
            {
                case ReportGrouping.Client:
                    var cn = c?.Name ?? "No client";
                    Add(c?.Id.ToString() ?? "none", () => new ReportRow { Key = c?.Id.ToString() ?? "none", Name = cn, SortKey = cn.ToLowerInvariant() }, part, t);
                    break;
                case ReportGrouping.Project:
                    var pn = string.Join(" › ", new[] { c?.Name, p?.Name }.Where(x => !string.IsNullOrEmpty(x)));
                    Add(p?.Id.ToString() ?? "none", () => new ReportRow { Key = p?.Id.ToString() ?? "none", Name = pn, ColorHex = p?.ColorHex ?? "#888888", SortKey = pn.ToLowerInvariant() }, part, t);
                    break;
                case ReportGrouping.Task:
                    var tn = tr.Path(t.Id);
                    Add(t.Id.ToString(), () => new ReportRow { Key = t.Id.ToString(), Name = tn, ColorHex = p?.ColorHex ?? "#888888", SortKey = tn.ToLowerInvariant() }, part, t);
                    break;
                case ReportGrouping.Day:
                    var key = part.LocalDay.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
                    Add(key, () => new ReportRow { Key = key, Name = part.LocalDay.ToString("D", CultureInfo.CurrentCulture), ColorHex = "#3B82F6", SortKey = key }, part, t);
                    break;
                case ReportGrouping.Role:
                    var role = tr.RoleSlice(part.Entry);
                    Add(role.Key, () => new ReportRow { Key = role.Key, Name = role.Name, ColorHex = role.Color, SortKey = role.Name.ToLowerInvariant() }, part, t);
                    break;
                case ReportGrouping.Source:
                    var src = tr.SourceSlice(part.Entry);
                    Add(src.Key, () => new ReportRow { Key = src.Key, Name = src.Name, ColorHex = src.Color, SortKey = (src.Key == "personal" ? "0" : "1") + src.Name.ToLowerInvariant() }, part, t);
                    break;
                case ReportGrouping.Tag:
                    var tags = tr.TagsFor(part.Entry);
                    if (tags.Count == 0) tags = ["(no tag)"];
                    foreach (var tag in tags)
                        Add(tag.ToLowerInvariant(), () => new ReportRow { Key = tag.ToLowerInvariant(), Name = tag, ColorHex = "#8B5CF6", SortKey = tag.ToLowerInvariant() }, part, t);
                    break;
            }
        }
        var sorted = rows.Values.OrderBy(r => r.SortKey, StringComparer.Ordinal).ToList();
        if (grouping == ReportGrouping.Day) sorted.Reverse();
        return sorted;
    }

    /// <summary>Hours per local day, oldest first, including empty days in the range.</summary>
    public static List<(DateTime Day, double Hours)> DayTotals(IEnumerable<DayPart> parts, (DateTimeOffset Start, DateTimeOffset End)? range)
    {
        var byDay = parts.GroupBy(p => p.LocalDay).ToDictionary(g => g.Key, g => g.Sum(p => p.Seconds) / 3600);
        if (byDay.Count == 0 && range is null) return [];
        var first = range?.Start.LocalDateTime.Date ?? byDay.Keys.Min();
        var last = range is { } r ? r.End.AddSeconds(-1).LocalDateTime.Date : byDay.Keys.Max();
        if (byDay.Count > 0 && byDay.Keys.Max() < last && range is null) last = byDay.Keys.Max();
        var result = new List<(DateTime, double)>();
        if ((last - first).TotalDays > 400) first = last.AddDays(-400);
        for (var d = first; d <= last; d = d.AddDays(1)) result.Add((d, byDay.GetValueOrDefault(d)));
        return result;
    }
}

/// <summary>CSV and JSON exports in the Mac's columns (Exporter in ReportsView.swift).</summary>
public static class Exporter
{
    public static string CsvField(string s) =>
        s.IndexOfAny([',', '"', '\n', '\r']) >= 0 ? "\"" + s.Replace("\"", "\"\"") + "\"" : s;

    static string F2(double v) => v.ToString("0.00", CultureInfo.InvariantCulture);

    /// <summary>Entries as CSV with a UTF-8 BOM (so Excel reads Thai correctly) and CRLF lines.</summary>
    public static byte[] Csv(Tracker tr, IEnumerable<TimeEntry> entries)
    {
        string[] header = ["Date", "Start", "End", "Duration (h:mm)", "Duration (hours)", "Client", "Project", "Task",
            "Billable", "Hourly Rate", "Amount", "Currency", "Billed", "Paid", "Note", "Tags"];
        var lines = new List<string> { string.Join(",", header.Select(CsvField)) };
        var inv = CultureInfo.InvariantCulture;
        foreach (var e in entries)
        {
            var t = tr.Task(e.TaskId);
            var d = tr.Duration(e);
            var start = e.Start.ToLocalTime();
            string[] fields =
            [
                start.ToString("yyyy-MM-dd", inv), start.ToString("HH:mm", inv), e.End?.ToLocalTime().ToString("HH:mm", inv) ?? "",
                Tracker.FormatDuration(d, TimeFormat.HoursMinutes), F2(d / 3600), tr.ClientName(e.TaskId), tr.ProjectName(e.TaskId),
                t?.Name ?? "", t?.Billable == true ? "yes" : "no", t is null ? "" : F2(tr.Rate(t)), F2(tr.Amount(e)),
                tr.Settings.CurrencyCode, e.Billed ? "yes" : "no", e.Paid ? "yes" : "no", e.Note, Tags.Text(tr.TagsFor(e)),
            ];
            lines.Add(string.Join(",", fields.Select(CsvField)));
        }
        return [0xEF, 0xBB, 0xBF, .. Encoding.UTF8.GetBytes(string.Join("\r\n", lines) + "\r\n")];
    }

    public static byte[] SummaryCsv(IEnumerable<ReportRow> rows, ReportGrouping grouping)
    {
        var lines = new List<string> { string.Join(",", new[] { grouping.ToString(), "Hours", "Billable Hours", "Revenue", "Unbilled" }.Select(CsvField)) };
        foreach (var r in rows)
            lines.Add(string.Join(",", new[] { r.Name, F2(r.Seconds / 3600), F2(r.BillableSeconds / 3600), F2(r.Amount), F2(r.UnbilledAmount) }.Select(CsvField)));
        return Encoding.UTF8.GetBytes(string.Join("\r\n", lines) + "\r\n");
    }

    /// <summary>Entries as JSON. Diary text and ratings are never included.</summary>
    public static byte[] Json(Tracker tr, IEnumerable<TimeEntry> entries)
    {
        var arr = new JsonArray();
        foreach (var e in entries)
        {
            var t = tr.Task(e.TaskId);
            var o = new JsonObject
            {
                ["id"] = GuidText.Upper(e.Id),
                ["start"] = TcJson.FormatDate(e.Start),
                ["durationSeconds"] = (int)tr.Duration(e),
                ["client"] = tr.ClientName(e.TaskId),
                ["project"] = tr.ProjectName(e.TaskId),
                ["task"] = t?.Name ?? "",
                ["billable"] = t?.Billable ?? false,
                ["hourlyRate"] = t is null ? 0 : tr.Rate(t),
                ["amount"] = tr.Amount(e),
                ["currency"] = tr.Settings.CurrencyCode,
                ["billed"] = e.Billed,
                ["paid"] = e.Paid,
                ["note"] = e.Note,
                ["tags"] = new JsonArray(tr.TagsFor(e).Select(x => (JsonNode?)x).ToArray()),
            };
            if (e.End is { } end) o["end"] = TcJson.FormatDate(end);
            arr.Add(o);
        }
        return Encoding.UTF8.GetBytes(TcJson.Pretty(arr));
    }
}
