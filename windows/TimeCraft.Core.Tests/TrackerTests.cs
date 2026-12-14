using System.Globalization;
using System.Text;
using System.Text.Json.Nodes;

namespace TimeCraft.Core.Tests;

/// <summary>App logic ported from the Mac's Store, Search, Reports, Importer and Focus code.</summary>
public class TrackerTests : IDisposable
{
    readonly Fixtures.TempDir tmp = new();
    readonly Tracker tr;
    readonly TaskItem design, admin;
    DateTimeOffset now = new(2026, 12, 14, 9, 0, 0, TimeSpan.Zero);

    public TrackerTests()
    {
        Clock.Now = () => now;
        var store = new DataStore(tmp.Path);
        store.Load();
        tr = new Tracker(store);
        var client = new Client { Name = "Studio" };
        var project = new Project { ClientId = client.Id, Name = "Web", DefaultHourlyRate = 1000, DefaultRoundingMinutes = 15, DefaultRoundingMethod = RoundingMethod.Up };
        design = new TaskItem { ProjectId = project.Id, Name = "Design", Tags = ["ux"] };
        admin = new TaskItem { ProjectId = project.Id, Name = "Admin", Billable = false };
        tr.Upsert(client);
        tr.Upsert(project);
        tr.Upsert(design);
        tr.Upsert(admin);
    }

    public void Dispose()
    {
        Clock.Now = () => DateTimeOffset.UtcNow;
        tmp.Dispose();
    }

    void Advance(double seconds) => now = now.AddSeconds(seconds);

    [Fact]
    public void Start_stop_and_rounding()
    {
        var e = tr.Start(design.Id)!;
        Advance(20 * 60 + 0.7);
        Assert.Equal(1200.7, tr.Duration(e), 3); // running: not rounded
        tr.Stop(e.Id);
        Assert.Equal(TimeSpan.FromSeconds(1200), e.End - e.Start); // whole seconds
        Assert.Equal(30 * 60, tr.Duration(e)); // rounded up to 15 minutes
        Assert.Equal(500, tr.Amount(e), 6);
        Assert.Equal(design.Id, tr.Data.LastTaskId);
    }

    [Fact]
    public void Starting_another_task_stops_the_first_unless_simultaneous()
    {
        var a = tr.Start(design.Id)!;
        Advance(60);
        tr.Start(admin.Id);
        Assert.False(a.IsRunning);
        Assert.Single(tr.RunningEntries);

        tr.Settings.AllowSimultaneousTimers = true;
        tr.Start(design.Id);
        Assert.Equal(2, tr.RunningEntries.Count);
    }

    [Fact]
    public void Short_recordings_are_discarded_when_asked()
    {
        tr.Settings.IgnoreShorterThanSeconds = 60;
        var e = tr.Start(design.Id)!;
        Advance(30);
        Assert.Null(tr.Stop(e.Id));
        Assert.Empty(tr.Data.Entries);
    }

    [Fact]
    public void Hotkey_toggles_the_last_task()
    {
        var timers = new TimerControl(tr, new FocusEngine(tr));
        timers.Start(admin.Id);
        timers.ToggleLast();
        Assert.Empty(tr.RunningEntries);
        Advance(60);
        timers.ToggleLast();
        Assert.Equal(admin.Id, Assert.Single(tr.RunningEntries).TaskId);
    }

    [Fact]
    public void Diary_prompt_fires_on_normal_stop_only()
    {
        var finished = new List<TimeEntry>();
        tr.EntryFinished += finished.Add;
        var e = tr.Start(design.Id)!;
        Advance(600);
        tr.Stop(e.Id, prompt: false);
        Assert.Empty(finished);
        var f = tr.Start(design.Id)!;
        Advance(600);
        tr.Stop(f.Id);
        Assert.Same(f, Assert.Single(finished));
    }

    [Fact]
    public void Deleting_a_task_removes_its_entries_and_focus()
    {
        var e = tr.Start(design.Id)!;
        Advance(60);
        tr.Stop(e.Id);
        tr.Change(d => d.FocusIntervals.Add(new FocusInterval { TaskId = design.Id, Start = e.Start, End = e.End!.Value, EntryIds = [e.Id] }));
        tr.DeleteTask(design.Id);
        Assert.Empty(tr.Data.Entries);
        Assert.Empty(tr.Data.FocusIntervals);
        Assert.Single(tr.Data.Tasks);
    }

    [Fact]
    public void Today_counts_only_time_after_midnight()
    {
        TimeZoneInfo.ClearCachedData();
        var localMidnight = new DateTimeOffset(DateTime.Today, TimeZoneInfo.Local.GetUtcOffset(DateTime.Today));
        now = localMidnight.AddHours(1);
        tr.Upsert(new TimeEntry { TaskId = design.Id, Start = localMidnight.AddMinutes(-30), End = localMidnight.AddMinutes(30) });
        Assert.Equal(1800, tr.TodaySeconds(now), 0);
    }

    [Theory]
    [InlineData(4920, TimeFormat.HoursMinutes, false, "1:22")]
    [InlineData(4920, TimeFormat.Decimal, false, "1.37 h")]
    [InlineData(4925, TimeFormat.Decimal, true, "1:22:05")]
    public void Durations_format_like_the_Mac(double seconds, TimeFormat format, bool withSeconds, string expected) =>
        Assert.Equal(expected, Tracker.FormatDuration(seconds, format, withSeconds));

    [Theory]
    [InlineData("1:30", 5400.0)]
    [InlineData("1.5", 5400.0)]
    [InlineData("1.5", 5400.0)]
    [InlineData("90m", 5400.0)]
    [InlineData("2h", 7200.0)]
    [InlineData("abc", null)]
    public void Durations_parse_like_the_Mac(string text, double? expected) => Assert.Equal(expected, Tracker.ParseDuration(text));

    [Fact]
    public void Settings_use_the_Mac_keys_and_keep_unknown_ones()
    {
        tr.Data.Settings["alarmSound"] = "Glass";
        tr.Data.Settings["focus"] = new JsonObject { ["distractionAction"] = "hide", ["workMinutes"] = 30 };
        var s = tr.Settings;
        Assert.Equal(TimeFormat.HoursMinutes, s.TimeFormat);
        s.TimeFormat = TimeFormat.Decimal;
        s.DiaryPrompt = DiaryPromptMode.Over15;
        Assert.Equal("decimal", (string?)tr.Data.Settings["timeFormat"]);
        Assert.Equal("over15", (string?)tr.Data.Settings["diaryPrompt"]);
        var presets = s.Focus.Presets;
        Assert.Equal(30, presets[0].WorkMinutes); // legacy single-preset fields become the first preset
        Assert.Equal(presets[0].Id, s.Focus.Presets[0].Id); // stable ids once stored
        Assert.Equal("hide", (string?)tr.Data.Settings["focus"]!["distractionAction"]);
        Assert.Equal("Glass", (string?)tr.Data.Settings["alarmSound"]);
    }

    [Fact]
    public void Smart_search_matches_the_Mac_operators()
    {
        var e = new TimeEntry { TaskId = design.Id, Start = now.AddHours(-2), End = now, Note = "Café review", Tags = ["client call"], Diary = "went well", Rating = 4 };
        tr.Upsert(e);
        bool M(string q, bool diary = false) => tr.Matches(e, new SmartQuery(q), diary);
        Assert.True(M("cafe"));
        Assert.True(M("#ux"));            // task tag
        Assert.True(M("#\"client call\""));
        Assert.True(M("project:we client:stu task:des"));
        Assert.True(M(">1h <3h"));
        Assert.False(M(">3h"));
        Assert.True(M("is:unbilled is:billable"));
        Assert.False(M("is:paid"));
        Assert.True(M("has:diary rating:4"));
        Assert.False(M("rating>4"));
        Assert.False(M("well"));
        Assert.True(M("well", diary: true));
        Assert.False(M("-café"));
    }

    [Fact]
    public void Ranges_follow_local_weeks_and_months()
    {
        var r = new RangeSelection { Preset = RangePreset.LastMonth };
        var i = r.Interval(new DateTime(2026, 3, 15))!.Value;
        Assert.Equal(new DateTime(2026, 2, 1), i.Start.DateTime);
        Assert.Equal(new DateTime(2026, 3, 1), i.End.DateTime);
        Assert.Null(new RangeSelection { Preset = RangePreset.All }.Interval());
        var custom = new RangeSelection { Preset = RangePreset.Custom, CustomStart = new DateTime(2026, 1, 1), CustomEnd = new DateTime(2026, 1, 31) };
        Assert.Equal("2026-01-01_to_2026-01-31", custom.FileLabel());
    }

    [Fact]
    public void Reports_split_sessions_at_midnight_and_keep_the_rounded_total()
    {
        var start = new DateTimeOffset(new DateTime(2026, 12, 10, 23, 30, 0), TimeZoneInfo.Local.GetUtcOffset(new DateTime(2026, 12, 10)));
        var e = new TimeEntry { TaskId = design.Id, Start = start, End = start.AddMinutes(50) }; // rounds up to 60
        tr.Upsert(e);
        var parts = tr.ReportDays([e], null, now);
        Assert.Equal(2, parts.Count);
        Assert.Equal(3600, parts.Sum(p => p.Seconds), 6);
        Assert.Equal(30.0 / 50 * 3600, parts[0].Seconds, 6);
        var rows = tr.BuildRows(parts, ReportGrouping.Day);
        Assert.Equal(2, rows.Count);
        Assert.True(string.CompareOrdinal(rows[0].Key, rows[1].Key) > 0); // newest day first
        var byProject = Assert.Single(tr.BuildRows(parts, ReportGrouping.Project));
        Assert.Equal("Studio › Web", byProject.Name);
        Assert.Equal(1000, byProject.Amount, 6);
        Assert.Equal(1000, byProject.UnbilledAmount, 6);
    }

    [Fact]
    public void Csv_export_has_the_Mac_columns_and_a_BOM()
    {
        tr.Upsert(new TimeEntry { TaskId = design.Id, Start = now.AddHours(-1), End = now, Note = "ไทย, \"quoted\"" });
        var bytes = Exporter.Csv(tr, tr.Data.Entries);
        Assert.Equal([0xEF, 0xBB, 0xBF], bytes[..3]);
        var text = Encoding.UTF8.GetString(bytes[3..]);
        Assert.StartsWith("Date,Start,End,Duration (h:mm),Duration (hours),Client,Project,Task,Billable,Hourly Rate,Amount,Currency,Billed,Paid,Note,Tags\r\n", text);
        Assert.Contains(",1:00,1.00,Studio,Web,Design,yes,1000.00,1000.00,", text);
        Assert.Contains("\"ไทย, \"\"quoted\"\"\",ux\r\n", text);
        var json = JsonNode.Parse(Exporter.Json(tr, tr.Data.Entries))!.AsArray();
        Assert.False(json[0]!.AsObject().ContainsKey("diary"));
    }

    [Fact]
    public void Csv_import_maps_columns_converts_Buddhist_years_and_skips_duplicates()
    {
        const string csv = "﻿วันที่;Start;End;Client;Project;Task;Note;Tags;Rate\n14/12/2569;09:00;10:30;Studio;Web;Design;\"a; b\";x;1.234,50\n14/12/2569;23:30;00:15;New;App;;night;;\n";
        var table = Csv.Parse(csv);
        Assert.Equal(3, table.Count);
        var mapping = table[0].Select(CsvMapper.Guess).ToList();
        Assert.Equal([ImportField.Date, ImportField.Start, ImportField.End, ImportField.Client, ImportField.Project, ImportField.Task, ImportField.Note, ImportField.Tags, ImportField.Rate], mapping);
        var (rows, problems) = CsvMapper.Rows(table, mapping, DateOrder.Dmy, hasHeader: true);
        Assert.Empty(problems);
        Assert.Equal(2026, rows[0].Start.LocalDateTime.Year);
        Assert.Equal(5400, (rows[0].End - rows[0].Start).TotalSeconds);
        Assert.Equal(1234.5, rows[0].HourlyRate);
        Assert.Equal(2700, (rows[1].End - rows[1].Start).TotalSeconds); // past midnight

        var plan = ImportEngine.Plan(rows, tr.Data);
        Assert.Equal(2, plan.Entries.Count);
        Assert.Single(plan.Clients);   // "New"; "Studio" exists
        Assert.Single(plan.Projects);  // "App"
        Assert.Single(plan.Tasks);     // "App" (task defaults to the project name)
        ImportEngine.Apply(plan, tr);
        Assert.Single(Directory.GetFiles(tr.Store.BackupsFolder));
        var again = ImportEngine.Plan(rows, tr.Data);
        Assert.Empty(again.Entries);
        Assert.Equal(2, again.Duplicates);
    }

    [Fact]
    public void Focus_interval_records_time_then_starts_a_break()
    {
        var focus = new FocusEngine(tr);
        var alarms = new List<string>();
        focus.Alarm += (t, _) => alarms.Add(t);
        var timers = new TimerControl(tr, focus);
        timers.Start(design.Id, withFocus: true);
        Assert.True(focus.IsWorking);
        var e = Assert.Single(tr.RunningEntries);
        Advance(25 * 60 + 3); // the PC was asleep past the end
        focus.Tick();
        Assert.False(e.IsRunning);
        Assert.Equal(25 * 60, (e.End!.Value - e.Start).TotalSeconds); // stopped at the planned end
        Assert.Equal(FocusPhase.ShortBreak, focus.Phase);
        Assert.Equal(["Focus interval done"], alarms);
        var interval = Assert.Single(tr.Data.FocusIntervals);
        Assert.True(interval.Completed);
        Assert.Equal([e.Id], interval.EntryIds);
        Assert.Equal(1, tr.CompletedFocusCount(now.LocalDateTime.Date));

        Advance(5 * 60);
        focus.Tick();
        Assert.Equal(FocusPhase.Work, focus.Phase);
        Assert.True(focus.IsReady); // autoStartWork is off by default
        Assert.Empty(tr.RunningEntries);
        focus.Resume();
        Assert.Single(tr.RunningEntries);
        timers.StopAll();
        Assert.False(focus.IsActive);
        Assert.Empty(tr.RunningEntries);
    }

    [Fact]
    public void Idle_time_can_be_kept_discarded_or_split()
    {
        var timers = new TimerControl(tr, new FocusEngine(tr));
        var idle = new IdleMonitor();
        DateTimeOffset? returnedFrom = null;
        idle.Returned += t => returnedFrom = t;
        var e = timers.Tracker.Start(design.Id)!;
        Advance(600);
        idle.Update(300, thresholdMinutes: 5, timerRunning: true);
        Assert.True(idle.IsIdle);
        Advance(1200);
        idle.Update(1500, 5, true);
        Assert.Null(returnedFrom);
        idle.Update(0, 5, true);
        Assert.Equal(e.Start.AddSeconds(300), returnedFrom);

        IdleMonitor.Apply(IdleChoice.DiscardAndContinue, returnedFrom!.Value, timers);
        Assert.Equal(300, (e.End!.Value - e.Start).TotalSeconds);
        var resumed = Assert.Single(tr.RunningEntries);
        Assert.Equal(now, resumed.Start);
    }
}
