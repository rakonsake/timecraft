using System.Globalization;
using System.Text;

namespace TimeCraft.Core;

/// <summary>CSV import with column mapping, date order, Buddhist-era years and duplicate skipping (Importer.swift).</summary>
public enum ImportField { Ignore, Date, Start, End, Duration, Client, Project, Task, Note, Billed, Paid, Tags, Rate, Billable }
public enum DateOrder { Ymd, Dmy, Mdy }

public sealed class ImportRow
{
    public string Client { get; set; } = "";
    public string Project { get; set; } = "";
    public string Task { get; set; } = "";
    public DateTimeOffset Start { get; set; }
    public DateTimeOffset End { get; set; }
    public string Note { get; set; } = "";
    public bool Billed { get; set; }
    public bool Paid { get; set; }
    public List<string> Tags { get; set; } = [];
    public double? HourlyRate { get; set; }
    public bool? Billable { get; set; }
}

public sealed class ImportPlan
{
    public List<Client> Clients { get; } = [];
    public List<Project> Projects { get; } = [];
    public List<TaskItem> Tasks { get; } = [];
    public List<TimeEntry> Entries { get; } = [];
    public int Duplicates { get; set; }

    public string Summary
    {
        get
        {
            var parts = new List<string> { $"{Entries.Count} sessions" };
            if (Clients.Count > 0) parts.Add($"{Clients.Count} new clients");
            if (Projects.Count > 0) parts.Add($"{Projects.Count} new projects");
            if (Tasks.Count > 0) parts.Add($"{Tasks.Count} new tasks");
            if (Duplicates > 0) parts.Add($"{Duplicates} already in TimeCraft, skipped");
            return string.Join(", ", parts);
        }
    }
}

public static class Csv
{
    /// <summary>RFC 4180 parsing; the separator (comma, semicolon or tab) is detected from the first line.</summary>
    public static List<List<string>> Parse(string text)
    {
        var s = text.TrimStart('﻿');
        var firstEnd = s.IndexOfAny(['\r', '\n']);
        var first = firstEnd < 0 ? s : s[..firstEnd];
        var sep = new[] { ',', ';', '\t' }.OrderByDescending(c => first.Count(x => x == c)).First();
        var rows = new List<List<string>>();
        var row = new List<string>();
        var field = new StringBuilder();
        var quoted = false;
        s += "\n";
        for (var i = 0; i < s.Length; i++)
        {
            var ch = s[i];
            if (quoted)
            {
                if (ch == '"')
                {
                    if (i + 1 < s.Length && s[i + 1] == '"') { field.Append('"'); i++; } else quoted = false;
                }
                else field.Append(ch);
            }
            else if (ch == '"') quoted = true;
            else if (ch == sep) { row.Add(field.ToString()); field.Clear(); }
            else if (ch is '\n' or '\r')
            {
                if (ch == '\r' && i + 1 < s.Length && s[i + 1] == '\n') i++;
                row.Add(field.ToString()); field.Clear();
                if (!(row.Count == 1 && row[0].Length == 0)) rows.Add(row);
                row = [];
            }
            else field.Append(ch);
        }
        return rows;
    }
}

public static class CsvMapper
{
    public static string Label(ImportField f) => f switch
    {
        ImportField.Start => "Start (time or date & time)", ImportField.End => "End (time or date & time)",
        ImportField.Client => "Client / Category", ImportField.Rate => "Hourly rate", _ => f.ToString(),
    };

    /// <summary>Best guess from a column header (TimeCraft, other trackers' exports and common English/Thai names).</summary>
    public static ImportField Guess(string header)
    {
        var h = header.Trim().ToLowerInvariant();
        bool Any(params string[] words) => words.Any(w => h == w || (w.Length >= 5 && h.StartsWith(w, StringComparison.Ordinal)));
        if (Any("duration (h:mm)", "duration", "dauer", "ระยะเวลา", "time spent") && !h.Contains("hours)")) return ImportField.Duration;
        if (Any("date", "day", "datum", "วันที่")) return ImportField.Date;
        if (Any("start", "from", "begin", "time start", "timestart", "เริ่ม")) return ImportField.Start;
        if (Any("end", "end time", "end date", "to", "stop", "finish", "time end", "timeend", "สิ้นสุด")) return ImportField.End;
        if (Any("client", "customer", "category", "kunde", "ลูกค้า")) return ImportField.Client;
        if (Any("project", "projekt", "โปรเจ")) return ImportField.Project;
        if (Any("task", "aufgabe", "งาน")) return ImportField.Task;
        if (Any("note", "notes", "comment", "description", "บันทึก")) return ImportField.Note;
        if (Any("billed", "invoiced")) return ImportField.Billed;
        if (Any("paid")) return ImportField.Paid;
        if (Any("tags", "tag")) return ImportField.Tags;
        if (Any("hourly rate", "rate", "stundensatz")) return ImportField.Rate;
        if (Any("billable")) return ImportField.Billable;
        return ImportField.Ignore;
    }

    static readonly CultureInfo Inv = CultureInfo.InvariantCulture;

    static List<string> Formats(DateOrder order)
    {
        string[] dates = order switch
        {
            DateOrder.Ymd => ["yyyy-MM-dd", "yyyy/MM/dd", "yyyy.MM.dd"],
            DateOrder.Dmy => ["dd/MM/yyyy", "d/M/yyyy", "dd.MM.yyyy", "d.M.yyyy", "dd-MM-yyyy", "d MMM yyyy", "dd/MM/yy", "d/M/yy"],
            _ => ["MM/dd/yyyy", "M/d/yyyy", "MM-dd-yyyy", "MMM d, yyyy", "MM/dd/yy", "M/d/yy"],
        };
        string[] times = ["HH:mm:ss", "HH:mm", "H:mm", "h:mm tt", "h:mm:ss tt"];
        var result = new List<string> { "yyyy-MM-dd'T'HH:mm:sszzz", "yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm" };
        foreach (var d in dates) foreach (var t in times) { result.Add(d + " " + t); result.Add(d + ", " + t); }
        result.AddRange(dates);
        return result;
    }

    /// <summary>Parses in local time with the Gregorian calendar; Buddhist-era years (2569 = 2026) move back 543 years.</summary>
    public static DateTimeOffset? ParseDate(string s, DateOrder order)
    {
        var t = s.Trim();
        if (t.Length == 0) return null;
        foreach (var f in Formats(order))
        {
            if (!DateTime.TryParseExact(t, f, Inv, DateTimeStyles.AllowWhiteSpaces, out var d)) continue;
            if (f.Contains("zzz") || f.EndsWith("'Z'", StringComparison.Ordinal) || f.EndsWith("ssZ", StringComparison.Ordinal))
                return FixEra(DateTimeOffset.ParseExact(t, f, Inv, DateTimeStyles.AssumeUniversal));
            if (d.Year > 2400) d = d.AddYears(-543);
            d = DateTime.SpecifyKind(d, DateTimeKind.Unspecified);
            return new DateTimeOffset(d, TimeZoneInfo.Local.GetUtcOffset(d));
        }
        return null;
    }

    static DateTimeOffset FixEra(DateTimeOffset d) => d.Year > 2400 ? d.AddYears(-543) : d;

    public static TimeSpan? ParseTime(string s)
    {
        var t = s.Trim();
        foreach (var f in new[] { "HH:mm:ss", "HH:mm", "h:mm tt", "h:mm:ss tt", "H:mm", "H:mm:ss" })
            if (DateTime.TryParseExact(t, f, Inv, DateTimeStyles.None, out var d)) return d.TimeOfDay;
        return null;
    }

    public static bool Bool(string s) =>
        new[] { "yes", "y", "true", "1", "x", "ja", "billed", "paid", "ใช่" }.Contains(s.Trim().ToLowerInvariant());

    /// <summary>"1.234,50", "1,234.50", "12,5", "฿350" → number.</summary>
    public static double? Number(string s)
    {
        var cleaned = new string(s.Where(c => "0123456789.,-".Contains(c)).ToArray());
        if (cleaned.Length == 0) return null;
        int comma = cleaned.LastIndexOf(','), dot = cleaned.LastIndexOf('.');
        string normalized = comma >= 0 && dot >= 0
            ? comma > dot ? cleaned.Replace(".", "").Replace(',', '.') : cleaned.Replace(",", "")
            : cleaned.Replace(',', '.');
        return double.TryParse(normalized, NumberStyles.Float, Inv, out var v) ? v : null;
    }

    public static (List<ImportRow> Rows, List<string> Problems) Rows(List<List<string>> table, IReadOnlyList<ImportField> mapping, DateOrder order, bool hasHeader)
    {
        var result = new List<ImportRow>();
        var problems = new List<string>();
        for (var n = 0; n < table.Count; n++)
        {
            if (hasHeader && n == 0) continue;
            var cells = table[n];
            string? V(ImportField f)
            {
                var i = mapping.ToList().IndexOf(f);
                if (i < 0 || i >= cells.Count) return null;
                var v = cells[i].Trim();
                return v.Length == 0 ? null : v;
            }
            var line = n + 1;
            var day = V(ImportField.Date) is { } ds ? ParseDate(ds, order) : null;
            DateTimeOffset? Moment(string? s)
            {
                if (s is null) return null;
                if (ParseDate(s, order) is { } full && (s.Contains(':') || day is null)) return full;
                if (day is { } dd && ParseTime(s) is { } t)
                {
                    var local = DateTime.SpecifyKind(dd.LocalDateTime.Date + t, DateTimeKind.Unspecified);
                    return new DateTimeOffset(local, TimeZoneInfo.Local.GetUtcOffset(local));
                }
                return ParseDate(s, order);
            }
            var start = Moment(V(ImportField.Start));
            var end = Moment(V(ImportField.End));
            var duration = V(ImportField.Duration) is { } du ? Tracker.ParseDuration(du) : null;
            if (start is null && day is { } d0 && duration is { } dur0) { start = d0; end = d0.AddSeconds(dur0); }
            if (start is { } s1 && end is null && duration is { } dur1) end = s1.AddSeconds(dur1);
            if (start is { } s2 && end is { } e2 && e2 < s2 && e2.AddDays(1) > s2) end = e2.AddDays(1); // past midnight
            if (start is not { } s || end is not { } e || e < s) { problems.Add($"Line {line}: no readable start and end or duration"); continue; }
            if ((e - s).TotalDays > 7) { problems.Add($"Line {line}: longer than 7 days, skipped"); continue; }
            result.Add(new ImportRow
            {
                Start = Tracker.WholeSeconds(s), End = Tracker.WholeSeconds(e),
                Client = V(ImportField.Client) ?? "", Project = V(ImportField.Project) ?? "", Task = V(ImportField.Task) ?? "",
                Note = V(ImportField.Note) ?? "",
                Billed = V(ImportField.Billed) is { } b && Bool(b), Paid = V(ImportField.Paid) is { } p && Bool(p),
                Tags = V(ImportField.Tags) is { } tg ? Core.Tags.Parse(tg.Replace(';', ',')) : [],
                HourlyRate = V(ImportField.Rate) is { } r ? Number(r) : null,
                Billable = V(ImportField.Billable) is { } bl ? Bool(bl) : null,
            });
        }
        return (result, problems);
    }
}

public static class ImportEngine
{
    static string Key(string s) => s.Trim().ToLowerInvariant();

    /// <summary>
    /// Matches clients, projects and tasks by name (ignoring case), creates the missing ones, and skips
    /// sessions that already exist (same task, start and end to the second). Rows in the file are never merged with each other.
    /// </summary>
    public static ImportPlan Plan(IEnumerable<ImportRow> rows, AppData data, bool skipExisting = true)
    {
        var plan = new ImportPlan();
        var clients = new Dictionary<string, Guid>();
        foreach (var c in data.Clients) clients.TryAdd(Key(c.Name), c.Id);
        var projects = new Dictionary<string, Guid>();
        foreach (var p in data.Projects)
            projects.TryAdd(Key(data.Clients.FirstOrDefault(c => c.Id == p.ClientId)?.Name ?? "") + "|" + Key(p.Name), p.Id);
        var tasks = new Dictionary<string, Guid>();
        foreach (var t in data.Tasks) tasks.TryAdd(t.ProjectId + "|" + Key(t.Name), t.Id);
        var existing = new Dictionary<string, int>();
        static string Sig(Guid task, DateTimeOffset s, DateTimeOffset e) => $"{task}|{s.ToUnixTimeSeconds()}|{e.ToUnixTimeSeconds()}";
        foreach (var e in data.Entries) if (e.End is { } end) existing[Sig(e.TaskId, e.Start, end)] = existing.GetValueOrDefault(Sig(e.TaskId, e.Start, end)) + 1;
        var colorIndex = data.Projects.Count;

        foreach (var r in rows)
        {
            var clientName = r.Client.Trim();
            Guid? clientId = null;
            if (clientName.Length > 0)
            {
                if (clients.TryGetValue(Key(clientName), out var cid)) clientId = cid;
                else
                {
                    var c = new Client { Name = clientName };
                    plan.Clients.Add(c);
                    clients[Key(clientName)] = c.Id;
                    clientId = c.Id;
                }
            }
            var projectName = r.Project.Trim().Length == 0 ? "Imported" : r.Project.Trim();
            var pKey = Key(clientName) + "|" + Key(projectName);
            if (!projects.TryGetValue(pKey, out var projectId))
            {
                var p = new Project { ClientId = clientId, Name = projectName, ColorHex = Tracker.ProjectColors[colorIndex++ % Tracker.ProjectColors.Length] };
                if (r.HourlyRate is { } rate) p.DefaultHourlyRate = rate;
                plan.Projects.Add(p);
                projects[pKey] = projectId = p.Id;
            }
            var taskName = r.Task.Trim().Length == 0 ? projectName : r.Task.Trim();
            var tKey = projectId + "|" + Key(taskName);
            if (!tasks.TryGetValue(tKey, out var taskId))
            {
                var t = new TaskItem { ProjectId = projectId, Name = taskName, Billable = r.Billable ?? true };
                if (r.HourlyRate is { } rate && plan.Projects.FirstOrDefault(p => p.Id == projectId)?.DefaultHourlyRate != rate) t.HourlyRate = rate;
                plan.Tasks.Add(t);
                tasks[tKey] = taskId = t.Id;
            }
            var sig = Sig(taskId, r.Start, r.End);
            if (skipExisting && existing.TryGetValue(sig, out var n) && n > 0)
            {
                existing[sig] = n - 1;
                plan.Duplicates++;
                continue;
            }
            plan.Entries.Add(new TimeEntry
            {
                TaskId = taskId, Start = r.Start, End = r.End, Note = r.Note,
                Billed = r.Billed || r.Paid, Paid = r.Paid, Tags = r.Tags,
            });
        }
        return plan;
    }

    /// <summary>Applies a plan in one change, after a backup. Returns the backup's path.</summary>
    public static string Apply(ImportPlan plan, Tracker tr)
    {
        tr.Store.Save(); // so the backup holds everything up to now
        var backup = tr.Store.BackupNow();
        tr.Change(d =>
        {
            d.Clients.AddRange(plan.Clients);
            d.Projects.AddRange(plan.Projects);
            d.Tasks.AddRange(plan.Tasks);
            d.Entries.AddRange(plan.Entries);
        });
        return backup;
    }
}
