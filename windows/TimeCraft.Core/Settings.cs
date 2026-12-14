using System.Globalization;
using System.Text.Json.Nodes;

namespace TimeCraft.Core;

public enum TimeFormat { HoursMinutes, Decimal }
public enum DiaryPromptMode { Always, Over5, Over15, Never }

public sealed class FocusPreset
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Name { get; set; } = "Pomodoro";
    public int WorkMinutes { get; set; } = 25;
    public int ShortBreakMinutes { get; set; } = 5;
    public int LongBreakMinutes { get; set; } = 15;
    public int IntervalsBeforeLongBreak { get; set; } = 4;

    public string Summary => $"{WorkMinutes}/{ShortBreakMinutes} min";
    public override string ToString() => $"{Name} ({Summary})";

    public static List<FocusPreset> Defaults() =>
    [
        new() { Name = "Pomodoro" },
        new() { Name = "Deep work", WorkMinutes = 50, ShortBreakMinutes = 10, LongBreakMinutes = 20, IntervalsBeforeLongBreak = 3 },
    ];
}

/// <summary>
/// A typed view of data.json's "settings" object, using the Mac's keys and defaults (AppSettings in Models.swift).
/// Unknown keys (Mac-only settings such as alarm sounds or distracting apps) are left untouched.
/// Settings never sync between devices.
/// </summary>
public sealed class AppSettings(JsonObject o)
{
    public JsonObject Raw => o;

    static JsonObject Child(JsonObject parent, string key)
    {
        if (parent[key] is JsonObject child) return child;
        var created = new JsonObject();
        parent[key] = created;
        return created;
    }

    static T Get<T>(JsonObject obj, string key, T fallback)
    {
        try { return obj[key] is JsonValue v && v.TryGetValue<T>(out var r) ? r : fallback; }
        catch (InvalidOperationException) { return fallback; }
    }

    static int GetInt(JsonObject obj, string key, int fallback) =>
        obj[key] is JsonValue v && (v.TryGetValue<int>(out var i) ? (int?)i : v.TryGetValue<double>(out var d) ? (int)d : null) is { } r ? r : fallback;

    static double GetDouble(JsonObject obj, string key, double fallback) =>
        obj[key] is JsonValue v && (v.TryGetValue<double>(out var d) ? (double?)d : v.TryGetValue<int>(out var i) ? i : null) is { } r ? r : fallback;

    public bool AllowSimultaneousTimers { get => Get(o, "allowSimultaneousTimers", false); set => o["allowSimultaneousTimers"] = value; }
    /// <summary>0 = never ask about idle time.</summary>
    public int IdleTimeoutMinutes { get => GetInt(o, "idleTimeoutMinutes", 0); set => o["idleTimeoutMinutes"] = value; }
    public bool MenuShowRunningTime { get => Get(o, "menuShowRunningTime", true); set => o["menuShowRunningTime"] = value; }
    public bool MenuShowDailyTotal { get => Get(o, "menuShowDailyTotal", false); set => o["menuShowDailyTotal"] = value; }
    public bool MenuShowTaskName { get => Get(o, "menuShowTaskName", false); set => o["menuShowTaskName"] = value; }
    public string CurrencyCode
    {
        get => Get(o, "currencyCode", DefaultCurrency());
        set => o["currencyCode"] = value.Trim().ToUpperInvariant();
    }
    public TimeFormat TimeFormat
    {
        get => Get(o, "timeFormat", "hoursMinutes") == "decimal" ? TimeFormat.Decimal : TimeFormat.HoursMinutes;
        set => o["timeFormat"] = value == TimeFormat.Decimal ? "decimal" : "hoursMinutes";
    }
    public double WorkingDayHours { get => GetDouble(o, "workingDayHours", 8); set => o["workingDayHours"] = value; }
    public int IgnoreShorterThanSeconds { get => GetInt(o, "ignoreShorterThanSeconds", 0); set => o["ignoreShorterThanSeconds"] = value; }
    public bool HotkeyEnabled { get => Get(o, "hotkeyEnabled", true); set => o["hotkeyEnabled"] = value; }
    public bool ShowRevenue { get => Get(o, "showRevenue", true); set => o["showRevenue"] = value; }
    public DiaryPromptMode DiaryPrompt
    {
        get => Get(o, "diaryPrompt", "always") switch { "over5" => DiaryPromptMode.Over5, "over15" => DiaryPromptMode.Over15, "never" => DiaryPromptMode.Never, _ => DiaryPromptMode.Always };
        set => o["diaryPrompt"] = value switch { DiaryPromptMode.Over5 => "over5", DiaryPromptMode.Over15 => "over15", DiaryPromptMode.Never => "never", _ => "always" };
    }

    /// <summary>Minimum length of a recording that asks for a diary note; null = never.</summary>
    public double? DiaryPromptMinimumSeconds => DiaryPrompt switch
    {
        DiaryPromptMode.Always => 0, DiaryPromptMode.Over5 => 300, DiaryPromptMode.Over15 => 900, _ => null,
    };

    public FocusSettings Focus => new(Child(o, "focus"));

    static string DefaultCurrency()
    {
        try { return new RegionInfo(CultureInfo.CurrentCulture.Name).ISOCurrencySymbol; }
        catch (ArgumentException) { return "USD"; }
    }
}

public sealed class FocusSettings(JsonObject o)
{
    static T Get<T>(string key, T fallback, JsonObject obj)
    {
        try { return obj[key] is JsonValue v && v.TryGetValue<T>(out var r) ? r : fallback; }
        catch (InvalidOperationException) { return fallback; }
    }

    static int Int(JsonObject obj, string key, int fallback) =>
        obj[key] is JsonValue v && (v.TryGetValue<int>(out var i) ? (int?)i : v.TryGetValue<double>(out var d) ? (int)d : null) is { } r ? r : fallback;

    /// <summary>The text of a JSON string value; null for anything else (settings are never trusted to have the right types).</summary>
    static string? Str(JsonNode? n) => n is JsonValue v && v.TryGetValue<string>(out var s) ? s : null;

    public bool Enabled { get => Get("enabled", true, o); set => o["enabled"] = value; }
    public bool FocusOnStart { get => Get("focusOnStart", false, o); set => o["focusOnStart"] = value; }
    public int DailyTarget { get => Int(o, "dailyTarget", 8); set => o["dailyTarget"] = value; }
    public bool AutoStartBreaks { get => Get("autoStartBreaks", true, o); set => o["autoStartBreaks"] = value; }
    public bool AutoStartWork { get => Get("autoStartWork", false, o); set => o["autoStartWork"] = value; }
    public bool ShowNotifications { get => Get("showNotifications", true, o); set => o["showNotifications"] = value; }

    public Guid? SelectedPresetId
    {
        get => Get<string?>("selectedPresetID", null, o) is { } s && Guid.TryParse(s, out var g) ? g : null;
        set { if (value is { } g) o["selectedPresetID"] = GuidText.Upper(g); else o.Remove("selectedPresetID"); }
    }

    /// <summary>Presets as stored; the Mac's defaults (built from the legacy single-preset fields) when none are.</summary>
    public List<FocusPreset> Presets
    {
        get
        {
            var list = new List<FocusPreset>();
            if (o["presets"] is JsonArray arr)
                foreach (var n in arr)
                {
                    if (n is not JsonObject p || !Guid.TryParse(Str(p["id"]), out var id)) continue;
                    list.Add(new FocusPreset
                    {
                        Id = id,
                        Name = Str(p["name"]) ?? "Preset",
                        WorkMinutes = Int(p, "workMinutes", 25),
                        ShortBreakMinutes = Int(p, "shortBreakMinutes", 5),
                        LongBreakMinutes = Int(p, "longBreakMinutes", 15),
                        IntervalsBeforeLongBreak = Int(p, "intervalsBeforeLongBreak", 4),
                    });
                }
            if (list.Count > 0) return list;
            var d = FocusPreset.Defaults();
            d[0].WorkMinutes = Int(o, "workMinutes", 25);
            d[0].ShortBreakMinutes = Int(o, "shortBreakMinutes", 5);
            d[0].LongBreakMinutes = Int(o, "longBreakMinutes", 15);
            d[0].IntervalsBeforeLongBreak = Int(o, "intervalsBeforeLongBreak", 4);
            // Store them so their ids stay stable (tasks refer to presets by id).
            Presets = d;
            return d;
        }
        set
        {
            // Start from each preset's stored object (matched by id) so keys this app doesn't know,
            // written by a newer Mac, survive an edit here.
            var stored = new Dictionary<Guid, JsonObject>();
            if (o["presets"] is JsonArray old)
                foreach (var n in old)
                    if (n is JsonObject po && Guid.TryParse(Str(po["id"]), out var oid))
                        stored.TryAdd(oid, (JsonObject)po.DeepClone());
            var arr = new JsonArray();
            foreach (var p in value)
            {
                var obj = stored.TryGetValue(p.Id, out var kept) ? kept : new JsonObject();
                obj["id"] = GuidText.Upper(p.Id);
                obj["name"] = p.Name;
                obj["workMinutes"] = p.WorkMinutes;
                obj["shortBreakMinutes"] = p.ShortBreakMinutes;
                obj["longBreakMinutes"] = p.LongBreakMinutes;
                obj["intervalsBeforeLongBreak"] = p.IntervalsBeforeLongBreak;
                arr.Add(obj);
            }
            o["presets"] = arr;
        }
    }

    public FocusPreset SelectedPreset
    {
        get
        {
            var all = Presets;
            return all.FirstOrDefault(p => p.Id == SelectedPresetId) ?? all.FirstOrDefault() ?? new FocusPreset();
        }
    }

    public FocusPreset Preset(Guid? id) => Presets.FirstOrDefault(p => p.Id == id) ?? SelectedPreset;
}
