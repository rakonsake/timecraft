using System.Text;
using System.Text.Json.Nodes;

namespace TimeCraft.Core.Tests;

/// <summary>
/// Mutation tests for data.json and sync records. Every value in a valid Mac-shaped file is replaced, removed,
/// nulled or wrapped in turn, and every list gets null, foreign and repeated members. For each mutation:
/// - Load either refuses the file (read-only, file on disk untouched, nothing saved) or loads it and the
///   whole app logic runs over it without an exception, and it saves and reloads.
/// - Restore either refuses it (current data and data.json untouched, no backup made) or the same as above.
/// - As a sync record, it is either skipped or applied, and then the app logic runs without an exception.
/// </summary>
public class SchemaFuzzTests
{
    const string Client = "C1A1E000-0000-4000-8000-000000000001";
    const string Project = "C1A1E000-0000-4000-8000-000000000002";
    const string Task = "C1A1E000-0000-4000-8000-000000000003";
    const string Entry = "C1A1E000-0000-4000-8000-000000000004";
    const string Running = "C1A1E000-0000-4000-8000-000000000005";
    const string Focus = "C1A1E000-0000-4000-8000-000000000006";
    const string Preset = "C1A1E000-0000-4000-8000-000000000007";

    /// <summary>A file with every record kind and every field the Mac writes.</summary>
    static readonly string Seed = $$$"""
    {
      "version": 1,
      "clients": [{"id": "{{{Client}}}", "name": "ลูกค้า", "notes": "n"}],
      "projects": [{"id": "{{{Project}}}", "clientID": "{{{Client}}}", "name": "Website", "colorHex": "#10B981",
        "defaultHourlyRate": 1200, "defaultRoundingMinutes": 15, "defaultRoundingMethod": "up", "plannedHours": 40,
        "plannedBudget": 48000, "startDate": "2026-12-01T00:00:00Z", "dueDate": "2026-12-31T00:00:00Z",
        "notes": "", "archived": false, "createdAt": "2026-12-01T09:00:00Z"}],
      "tasks": [{"id": "{{{Task}}}", "projectID": "{{{Project}}}", "name": "Design", "billable": true, "hourlyRate": 1500,
        "roundingMethod": "nearest", "roundingMinutes": 5, "plannedHours": 10, "dueDate": "2026-12-20T00:00:00Z",
        "completed": false, "notes": "", "createdAt": "2026-12-01T09:00:00Z", "estimatedIntervals": 4,
        "tags": ["ui", "งาน"], "focusPresetID": "{{{Preset}}}"}],
      "entries": [
        {"id": "{{{Entry}}}", "taskID": "{{{Task}}}", "start": "2026-12-13T22:30:00Z", "end": "2026-12-14T01:10:00Z",
         "note": "late", "billed": true, "paid": false, "diary": "ok", "rating": 4, "tags": ["night"]},
        {"id": "{{{Running}}}", "taskID": "{{{Task}}}", "start": "2026-12-14T08:00:00Z", "note": "", "billed": false,
         "paid": false, "diary": "", "tags": []}],
      "focusIntervals": [{"id": "{{{Focus}}}", "taskID": "{{{Task}}}", "phase": "work", "start": "2026-12-14T08:00:00Z",
        "end": "2026-12-14T08:25:00Z", "completed": true, "entryIDs": ["{{{Running}}}"], "distractions": 1}],
      "lastTaskID": "{{{Task}}}",
      "settings": {"currencyCode": "THB", "timeFormat": "decimal", "idleTimeoutMinutes": 5, "workingDayHours": 7.5,
        "diaryPrompt": "over5", "allowSimultaneousTimers": true, "hotkeyEnabled": true, "showRevenue": false,
        "menuShowRunningTime": true, "ignoreShorterThanSeconds": 10, "macOnlyFutureKey": {"a": [1]},
        "focus": {"enabled": true, "dailyTarget": 6, "selectedPresetID": "{{{Preset}}}", "alarmSound": "Glass",
          "alarmVolume": 0.8, "distractingApps": ["com.example.game"], "distractionAction": "warn", "workMinutes": 25,
          "presets": [{"id": "{{{Preset}}}", "name": "Short", "workMinutes": 20, "shortBreakMinutes": 5,
                       "longBreakMinutes": 15, "intervalsBeforeLongBreak": 4}]}}
    }
    """;

    static readonly JsonNode?[] Replacements =
    [
        null, 0, -1, 1.5, 2147483648L, 1e300, true, "", "x", "not-a-uuid", "0001-01-01T00:00:00Z",
        "9999-12-31T23:59:59Z", "{C1A1E000-0000-4000-8000-000000000003}", "C1A1E00000004000800000000000000 3",
        new JsonObject(), new JsonArray(), new JsonArray((JsonNode?)null), new JsonArray(1), new JsonArray("a", null),
    ];

    /// <summary>Every mutation of a document: one change at one place.</summary>
    static IEnumerable<(string What, string Json)> Mutations(string seed)
    {
        var root = JsonNode.Parse(seed)!;
        var paths = new List<List<object>>();
        Collect(root, [], paths);
        foreach (var path in paths)
        {
            var label = "/" + string.Join("/", path);
            if (path.Count > 0)
            {
                foreach (var r in Replacements)
                {
                    var doc = root.DeepClone();
                    Set(doc, path, r?.DeepClone());
                    yield return ($"{label} = {r?.ToJsonString() ?? "null"}", doc.ToJsonString());
                }
                if (path[^1] is string)
                {
                    var doc = root.DeepClone();
                    ((JsonObject)At(doc, path[..^1])!).Remove((string)path[^1]);
                    yield return ($"{label} removed", doc.ToJsonString());
                }
            }
            if (At(root, path) is JsonArray arr)
            {
                foreach (var extra in new JsonNode?[] { null, 1, "x", new JsonObject(), arr.Count > 0 ? arr[0]?.DeepClone() : null })
                {
                    var doc = root.DeepClone();
                    ((JsonArray)At(doc, path)!).Add(extra);
                    yield return ($"{label} + {extra?.ToJsonString() ?? "null"}", doc.ToJsonString());
                }
            }
            if (At(root, path) is JsonObject obj && obj.Count > 0)
            {
                // A repeated key, written as text because JsonObject can't hold one.
                var first = obj.First();
                var text = obj.ToJsonString();
                var dup = "{" + System.Text.Json.JsonSerializer.Serialize(first.Key) + ":" + (first.Value?.ToJsonString() ?? "null") + "," + text[1..];
                var doc = root.DeepClone();
                const string marker = "\"__fuzz_marker__\"";
                if (path.Count == 0) yield return ($"{label} repeats \"{first.Key}\"", dup);
                else
                {
                    Set(doc, path, "__fuzz_marker__");
                    yield return ($"{label} repeats \"{first.Key}\"", doc.ToJsonString().Replace(marker, dup));
                }
            }
        }
    }

    static void Collect(JsonNode? node, List<object> path, List<List<object>> into)
    {
        into.Add(path);
        if (node is JsonObject o) foreach (var kv in o) Collect(kv.Value, [.. path, kv.Key], into);
        if (node is JsonArray a) for (var i = 0; i < a.Count; i++) Collect(a[i], [.. path, i], into);
    }

    static JsonNode? At(JsonNode? node, List<object> path)
    {
        foreach (var step in path) node = step is string k ? node![k] : node![(int)step];
        return node;
    }

    static void Set(JsonNode doc, List<object> path, JsonNode? value)
    {
        var parent = At(doc, path[..^1])!;
        if (path[^1] is string k) parent[k] = value; else parent[(int)path[^1]] = value;
    }

    /// <summary>Runs the app's logic over loaded data the way the pages, tray and reports do.</summary>
    static void Exercise(DataStore store)
    {
        var tr = new Tracker(store);
        var focus = new FocusEngine(tr);
        var timers = new TimerControl(tr, focus);
        var s = tr.Settings;
        _ = (s.CurrencyCode, s.TimeFormat, s.IdleTimeoutMinutes, s.WorkingDayHours, s.DiaryPromptMinimumSeconds, s.AllowSimultaneousTimers);
        _ = (s.Focus.Presets, s.Focus.SelectedPreset, s.Focus.DailyTarget, s.Focus.Preset(Guid.NewGuid()));
        foreach (var t in store.Data.Tasks.ToList())
        {
            _ = (tr.Path(t.Id), tr.ClientName(t.Id), tr.ColorHex(t.Id), tr.Rate(t), tr.RoundingFor(t), tr.TasksFor(t.ProjectId).ToList());
            _ = (tr.ProjectTotals(t.ProjectId), tr.EntryCount(t.ProjectId));
        }
        foreach (var e in store.Data.Entries.ToList())
            _ = (tr.Duration(e), tr.Amount(e), tr.IsBillable(e), tr.TagsFor(e), tr.Format(tr.Duration(e)), tr.Money(tr.Amount(e)));
        _ = (tr.AllTags(), tr.RunningEntries, tr.CompletedFocusCount(DateTime.Today));
        foreach (RangePreset range in Enum.GetValues<RangePreset>())
        {
            var filter = new EntryFilter { Range = new RangeSelection { Preset = range } };
            var list = tr.Filtered(filter, includeOverlaps: true);
            var q = new SmartQuery("ui #night >1h client:ลูกค้า");
            _ = list.Where(e => tr.Matches(e, q, includeDiary: true)).ToList();
            var days = tr.ReportDays(list, filter.Range.Interval());
            foreach (ReportGrouping g in Enum.GetValues<ReportGrouping>())
                _ = Exporter.SummaryCsv(tr.BuildRows(days, g), g);
            _ = Reports.DayTotals(days, filter.Range.Interval());
            _ = (Exporter.Csv(tr, list), Exporter.Json(tr, list));
        }
        _ = RecordSync.Records(store.Data, shareDiary: true).ToList();
        focus.Tick();
        if (store.Data.Tasks.FirstOrDefault() is { } task)
        {
            timers.Start(task.Id, withFocus: true);
            focus.Tick();
            timers.StopAll();
        }
        timers.ToggleLast();
        timers.StopAll();
    }

    static void AssertLoadsSafely(string what, string json)
    {
        using var tmp = new Fixtures.TempDir();
        var raw = Encoding.UTF8.GetBytes(json);
        var file = Path.Combine(tmp.Path, "data.json");
        File.WriteAllBytes(file, raw);
        var store = new DataStore(tmp.Path);
        try
        {
            store.Load();
            if (store.LoadFailed)
            {
                Assert.Equal(raw, File.ReadAllBytes(file));
                Assert.Throws<InvalidOperationException>(store.Save);
                return;
            }
            Exercise(store);
            store.Save();
            var again = new DataStore(tmp.Path);
            again.Load();
            Assert.False(again.LoadFailed, again.LoadError);
        }
        catch (Exception e) when (e is not Xunit.Sdk.XunitException)
        {
            Assert.Fail($"Load of mutation [{what}] threw {e.GetType().Name}: {e.Message}\n{e.StackTrace}");
        }
    }

    static void AssertRestoresSafely(string what, string json)
    {
        using var tmp = new Fixtures.TempDir();
        var store = new DataStore(tmp.Path);
        store.Load();
        store.Data.Clients.Add(new Client { Name = "current" });
        store.Save();
        var before = File.ReadAllBytes(store.FilePath);
        var file = Path.Combine(tmp.Path, "pick.json");
        File.WriteAllText(file, json);
        try
        {
            try { store.Restore(file); }
            catch (InvalidDataException)
            {
                Assert.Equal(before, File.ReadAllBytes(store.FilePath));
                Assert.Equal("current", Assert.Single(store.Data.Clients).Name);
                Assert.Empty(Directory.GetFiles(store.BackupsFolder));
                return;
            }
            Exercise(store);
            store.Save();
        }
        catch (Exception e) when (e is not Xunit.Sdk.XunitException)
        {
            Assert.Fail($"Restore of mutation [{what}] threw {e.GetType().Name}: {e.Message}\n{e.StackTrace}");
        }
    }

    public static IEnumerable<object[]> Seeds() => [[Seed], [File.ReadAllText(Fixtures.DataJson)]];

    [Fact]
    public void The_seed_is_valid_and_survives_everything()
    {
        Assert.Null(Xunit.Record.Exception(() => DataStore.ReadBackup(Encoding.UTF8.GetBytes(Seed))));
        AssertLoadsSafely("seed", Seed);
    }

    [Theory]
    [MemberData(nameof(Seeds))]
    public void Every_mutation_of_data_json_either_loads_safely_or_is_refused_untouched(string seed)
    {
        var n = 0;
        foreach (var (what, json) in Mutations(seed)) { AssertLoadsSafely(what, json); n++; }
        Assert.True(n > 100, $"only {n} mutations");
    }

    [Theory]
    [MemberData(nameof(Seeds))]
    public void Every_mutation_either_restores_safely_or_is_refused_untouched(string seed)
    {
        foreach (var (what, json) in Mutations(seed)) AssertRestoresSafely(what, json);
    }

    [Fact]
    public void Every_mutated_sync_record_is_skipped_or_applied_safely()
    {
        var root = JsonNode.Parse(Seed)!.AsObject();
        foreach (var (list, kind, _) in DataSchema.Kinds)
        {
            foreach (var item in root[list]!.AsArray())
            {
                var id = (string)item!["id"]!;
                var line = new JsonObject { ["d"] = "OTHER-DEVICE", ["id"] = id.ToLowerInvariant(), ["k"] = kind, ["t"] = 1797000000.0, ["rec"] = item.DeepClone() };
                foreach (var (what, json) in Mutations(line.ToJsonString()))
                {
                    using var tmp = new Fixtures.TempDir();
                    File.WriteAllText(Path.Combine(tmp.Path, "data.json"), Seed);
                    var store = new DataStore(tmp.Path);
                    store.Load();
                    try
                    {
                        if (RecordSync.ReadLine(json) is { Rec: { } rec, Kind: { } k })
                            RecordSync.Put(k, rec, store.Data, shareDiary: true);
                        Exercise(store);
                        store.Save();
                    }
                    catch (Exception e) when (e is not Xunit.Sdk.XunitException)
                    {
                        Assert.Fail($"Sync line [{kind} {what}] threw {e.GetType().Name}: {e.Message}\n{e.StackTrace}");
                    }
                }
            }
        }
    }
}
