using System.Globalization;
using System.Text;

namespace TimeCraft.Core;

public enum TeamPeriod { Today, Week, Month }
public enum TeamGrouping { People, Roles, Projects }

/// <summary>The team dashboard's numbers (TeamViews.swift on the Mac), computed from the folded team state.</summary>
public static class TeamReports
{
    public static string Label(TeamPeriod p) => p switch { TeamPeriod.Today => "Today", TeamPeriod.Week => "This Week", _ => "This Month" };

    public static (DateTimeOffset Start, DateTimeOffset End) Interval(TeamPeriod p, DateTimeOffset now, DayOfWeek firstDay)
    {
        var local = now.ToLocalTime().Date;
        DateTime start = p switch
        {
            TeamPeriod.Today => local,
            TeamPeriod.Week => local.AddDays(-(((int)local.DayOfWeek - (int)firstDay + 7) % 7)),
            _ => new DateTime(local.Year, local.Month, 1),
        };
        var end = p switch { TeamPeriod.Today => start.AddDays(1), TeamPeriod.Week => start.AddDays(7), _ => start.AddMonths(1) };
        DateTimeOffset At(DateTime d) => new(d, TimeZoneInfo.Local.GetUtcOffset(d));
        return (At(start), At(end));
    }

    /// <summary>
    /// Rounded duration of a team entry, using the team's own tasks and projects. With a range, only the part
    /// inside it: an entry across midnight (or a week or month boundary) is split between the periods, and its
    /// rounding is shared between the parts in proportion, so it is counted once.
    /// </summary>
    public static double Duration(TimeEntry e, TeamState s, DateTimeOffset now, (DateTimeOffset Start, DateTimeOffset End)? range = null)
    {
        var end = e.End ?? now;
        var raw = Math.Max(0, (end - e.Start).TotalSeconds);
        var total = raw;
        if (!e.IsRunning && s.Tasks.TryGetValue(e.TaskId, out var t))
        {
            s.Projects.TryGetValue(t.ProjectId, out var p);
            var method = t.RoundingMethod ?? p?.DefaultRoundingMethod ?? RoundingMethod.None;
            var minutes = t.RoundingMethod is not null ? t.RoundingMinutes ?? 0 : p?.DefaultRoundingMinutes ?? 0;
            total = Tracker.Round(raw, minutes, method);
        }
        if (range is not { } r) return total;
        if (raw <= 0) return 0;
        var overlap = Math.Max(0, ((end < r.End ? end : r.End) - (e.Start > r.Start ? e.Start : r.Start)).TotalSeconds);
        return total * overlap / raw;
    }

    /// <summary>The role's rate wins over the task's and the project's.</summary>
    public static double Amount(TimeEntry e, TeamState s, DateTimeOffset now, (DateTimeOffset Start, DateTimeOffset End)? range = null)
    {
        if (!s.Tasks.TryGetValue(e.TaskId, out var t) || !t.Billable) return 0;
        var rate = s.RoleRate(e) ?? t.HourlyRate ?? (s.Projects.TryGetValue(t.ProjectId, out var p) ? p.DefaultHourlyRate : 0);
        return Duration(e, s, now, range) / 3600 * rate;
    }

    public static List<TimeEntry> InRange(TeamState s, Guid me, (DateTimeOffset Start, DateTimeOffset End) r, DateTimeOffset now) =>
        s.VisibleEntries(me).Where(e => e.Start < r.End && (e.End ?? now) > r.Start).ToList();

    /// <summary>Running timers of people who show them to the team.</summary>
    public static List<TimeEntry> Live(TeamState s, Guid me) =>
        s.VisibleEntries(me).Where(e => e.IsRunning && e.MemberId is { } m && s.Members.TryGetValue(m, out var x) && x.ShareLive)
            .OrderBy(e => e.Start).ToList();

    public sealed record Row(string Key, string Name, string Color, double Seconds);

    public static List<Row> Rows(IEnumerable<TimeEntry> entries, TeamState s, TeamGrouping g, DateTimeOffset now, (DateTimeOffset Start, DateTimeOffset End)? range = null)
    {
        var rows = new Dictionary<string, Row>();
        foreach (var e in entries)
        {
            var d = Duration(e, s, now, range);
            Row r;
            switch (g)
            {
                case TeamGrouping.People:
                    var m = e.MemberId is { } mid && s.Members.TryGetValue(mid, out var mm) ? mm : null;
                    r = new Row(m is null ? "?" : GuidText.Lower(m.Id), m?.Name ?? "?", m?.ColorHex ?? "#64748B", 0);
                    break;
                case TeamGrouping.Roles:
                    var role = e.RoleId is { } rid && s.Roles.TryGetValue(rid, out var rr) ? rr : null;
                    r = new Row(role is null ? "none" : GuidText.Lower(role.Id), role?.Name ?? "No role", role?.ColorHex ?? "#94A3B8", 0);
                    break;
                default:
                    var p = s.ProjectOfTask(e.TaskId) is { } pid && s.Projects.TryGetValue(pid, out var pp) ? pp : null;
                    r = new Row(p is null ? "?" : GuidText.Lower(p.Id), p?.Name ?? "—", p?.ColorHex ?? "#888888", 0);
                    break;
            }
            rows[r.Key] = rows.TryGetValue(r.Key, out var old) ? old with { Seconds = old.Seconds + d } : r with { Seconds = d };
        }
        return rows.Values.OrderByDescending(r => r.Seconds).ThenBy(r => r.Name, StringComparer.CurrentCulture).ToList();
    }

    /// <summary>Hours per person on the busiest projects (up to six).</summary>
    public static (List<Project> Projects, List<(TeamMember Member, double[] Seconds)> People) Matrix(IReadOnlyList<TimeEntry> entries, TeamState s, DateTimeOffset now, (DateTimeOffset Start, DateTimeOffset End)? range = null)
    {
        var projects = entries.GroupBy(e => s.ProjectOfTask(e.TaskId))
            .Select(g => (Id: g.Key, Total: g.Sum(e => Duration(e, s, now, range))))
            .Where(x => x.Id is { } id && s.Projects.ContainsKey(id))
            .OrderByDescending(x => x.Total).Take(6).Select(x => s.Projects[x.Id!.Value]).ToList();
        var people = entries.Select(e => e.MemberId).OfType<Guid>().Distinct()
            .Where(s.Members.ContainsKey).Select(m => s.Members[m]).OrderBy(m => m.Name, StringComparer.CurrentCulture)
            .Select(m => (m, projects.Select(p => entries.Where(e => e.MemberId == m.Id && s.ProjectOfTask(e.TaskId) == p.Id).Sum(e => Duration(e, s, now, range))).ToArray()))
            .ToList();
        return (projects, people);
    }

    /// <summary>Hours and Amount count only the part of each entry inside the range (Start/End are the whole entry), so an entry across midnight is never billed twice by two exports.</summary>
    public static byte[] Csv(IEnumerable<TimeEntry> entries, TeamState s, Guid? me, string teamName, DateTimeOffset now, (DateTimeOffset Start, DateTimeOffset End)? range = null)
    {
        static string F2(double v) => v.ToString("0.00", CultureInfo.InvariantCulture);
        var sb = new StringBuilder("Member,Role,Source,Client,Project,Task,Start,End,Hours,Amount,Note\n");
        foreach (var e in entries.OrderBy(e => e.Start))
        {
            s.Tasks.TryGetValue(e.TaskId, out var t);
            var p = t is not null && s.Projects.TryGetValue(t.ProjectId, out var pp) ? pp : null;
            var c = p?.ClientId is { } cid && s.Clients.TryGetValue(cid, out var cc) ? cc : null;
            var note = s.Settings.NotesVisible || e.MemberId == me ? e.Note : "";
            string[] fields =
            [
                e.MemberId is { } m && s.Members.TryGetValue(m, out var mm) ? mm.Name : "",
                e.RoleId is { } r && s.Roles.TryGetValue(r, out var rr) ? rr.Name : "",
                teamName, c?.Name ?? "", p?.Name ?? "", t?.Name ?? "", TcJson.FormatDate(e.Start), e.End is { } end ? TcJson.FormatDate(end) : "",
                F2(Duration(e, s, now, range) / 3600), F2(Amount(e, s, now, range)), note,
            ];
            sb.Append(string.Join(",", fields.Select(Exporter.CsvField))).Append('\n');
        }
        return Encoding.UTF8.GetBytes(sb.ToString());
    }
}
