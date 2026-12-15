using System.Globalization;
using System.Text.Json;

namespace TimeCraft.Core;

/// <summary>
/// The schema of data.json and of sync records, checked field by field before anything is decoded.
/// One set of rules serves loading data.json, restoring a backup and taking records from sync, so a file
/// either passes as a whole or is refused as a whole and the person's data is never touched.
///
/// The rules mirror what the Mac's decoders (Models.swift, 0.9.12) accept, made stricter only where the
/// Windows app needs it: every record needs a unique id, and nulls are allowed only where the Mac has
/// an optional. Unknown keys are allowed (a newer app may add fields) and are kept as they are.
/// </summary>
public static class DataSchema
{
    /// <summary>A data file or record that breaks the schema. The message says what and where.</summary>
    public class DataFileException(string message) : IOException(message);

    public enum T { Uuid, Text, Number, Int, Bool, Date, Enum, TextList, UuidList, Object, ObjectList }

    /// <param name="Required">The key must be present (the Mac's decoder needs it, or it is the id).</param>
    /// <param name="Nullable">null is allowed and means "not set" (an optional on the Mac).</param>
    public sealed record Field(string Name, T Type, bool Required = false, bool Nullable = false, string[]? Values = null, Field[]? Members = null);

    static readonly string[] Rounding = ["none", "down", "up", "nearest"];
    static readonly string[] Phases = ["work", "shortBreak", "longBreak"];

    // Settings (AppSettings / FocusSettings / FocusPreset in Models.swift). The Mac decodes every settings key with
    // decodeIfPresent, so each may be missing or null; a present value must have the Mac's type. Presets use
    // Swift's synthesized decoder, so every preset key is required.
    static readonly string[] TimeFormats = ["hoursMinutes", "decimal"];
    static readonly string[] DiaryPrompts = ["always", "over5", "over15", "never"];
    static readonly string[] DistractionActions = ["off", "warn", "hide"];

    public static readonly Field[] PresetFields =
    [
        new("id", T.Uuid, Required: true),
        new("name", T.Text, Required: true),
        new("workMinutes", T.Int, Required: true),
        new("shortBreakMinutes", T.Int, Required: true),
        new("longBreakMinutes", T.Int, Required: true),
        new("intervalsBeforeLongBreak", T.Int, Required: true),
    ];

    public static readonly Field[] FocusFields =
    [
        new("presets", T.ObjectList, Nullable: true, Members: PresetFields),
        new("selectedPresetID", T.Uuid, Nullable: true),
        new("enabled", T.Bool, Nullable: true),
        new("focusOnStart", T.Bool, Nullable: true),
        new("workMinutes", T.Int, Nullable: true),
        new("shortBreakMinutes", T.Int, Nullable: true),
        new("longBreakMinutes", T.Int, Nullable: true),
        new("intervalsBeforeLongBreak", T.Int, Nullable: true),
        new("dailyTarget", T.Int, Nullable: true),
        new("autoStartBreaks", T.Bool, Nullable: true),
        new("autoStartWork", T.Bool, Nullable: true),
        new("alarmSound", T.Text, Nullable: true),
        new("alarmVolume", T.Number, Nullable: true),
        new("tickingEnabled", T.Bool, Nullable: true),
        new("tickingVolume", T.Number, Nullable: true),
        new("tickDuringBreaks", T.Bool, Nullable: true),
        new("showNotifications", T.Bool, Nullable: true),
        new("distractingApps", T.TextList, Nullable: true),
        new("distractionAction", T.Enum, Nullable: true, Values: DistractionActions),
    ];

    public static readonly Field[] SettingsFields =
    [
        new("allowSimultaneousTimers", T.Bool, Nullable: true),
        new("idleTimeoutMinutes", T.Int, Nullable: true),
        new("menuShowRunningTime", T.Bool, Nullable: true),
        new("menuShowDailyTotal", T.Bool, Nullable: true),
        new("menuShowTaskName", T.Bool, Nullable: true),
        new("currencyCode", T.Text, Nullable: true),
        new("timeFormat", T.Enum, Nullable: true, Values: TimeFormats),
        new("workingDayHours", T.Number, Nullable: true),
        new("ignoreShorterThanSeconds", T.Int, Nullable: true),
        new("hotkeyEnabled", T.Bool, Nullable: true),
        new("showRevenue", T.Bool, Nullable: true),
        new("focus", T.Object, Nullable: true, Members: FocusFields),
        new("diaryPrompt", T.Enum, Nullable: true, Values: DiaryPrompts),
    ];

    /// <summary>Record kinds by their list name in data.json, with the sync kind used in jsonl lines.</summary>
    public static readonly IReadOnlyList<(string List, string SyncKind, Field[] Fields)> Kinds =
    [
        ("clients", "client",
        [
            new("id", T.Uuid, Required: true),
            new("name", T.Text, Required: true),
            new("notes", T.Text, Required: true),
            new("teamID", T.Uuid, Nullable: true),
        ]),
        ("projects", "project",
        [
            new("id", T.Uuid, Required: true),
            new("clientID", T.Uuid, Nullable: true),
            new("name", T.Text, Required: true),
            new("colorHex", T.Text, Required: true),
            new("defaultHourlyRate", T.Number, Required: true),
            new("defaultRoundingMinutes", T.Int, Required: true),
            new("defaultRoundingMethod", T.Enum, Required: true, Values: Rounding),
            new("plannedHours", T.Number, Nullable: true),
            new("plannedBudget", T.Number, Nullable: true),
            new("startDate", T.Date, Nullable: true),
            new("dueDate", T.Date, Nullable: true),
            new("notes", T.Text, Required: true),
            new("archived", T.Bool, Required: true),
            new("createdAt", T.Date, Required: true),
            new("teamID", T.Uuid, Nullable: true),
        ]),
        ("tasks", "task",
        [
            new("id", T.Uuid, Required: true),
            new("projectID", T.Uuid, Required: true),
            new("name", T.Text),
            new("billable", T.Bool),
            new("hourlyRate", T.Number, Nullable: true),
            new("roundingMethod", T.Enum, Nullable: true, Values: Rounding),
            new("roundingMinutes", T.Int, Nullable: true),
            new("plannedHours", T.Number, Nullable: true),
            new("dueDate", T.Date, Nullable: true),
            new("completed", T.Bool),
            new("notes", T.Text),
            new("createdAt", T.Date),
            new("estimatedIntervals", T.Int, Nullable: true),
            new("tags", T.TextList),
            new("focusPresetID", T.Uuid, Nullable: true),
        ]),
        ("entries", "entry",
        [
            new("id", T.Uuid, Required: true),
            new("taskID", T.Uuid, Required: true),
            new("start", T.Date, Required: true),
            new("end", T.Date, Nullable: true),
            new("note", T.Text),
            new("billed", T.Bool),
            new("paid", T.Bool),
            new("diary", T.Text),
            new("rating", T.Int, Nullable: true),
            new("tags", T.TextList),
            new("memberID", T.Uuid, Nullable: true),
            new("roleID", T.Uuid, Nullable: true),
        ]),
        ("focusIntervals", "focus",
        [
            new("id", T.Uuid, Required: true),
            new("taskID", T.Uuid, Nullable: true),
            new("phase", T.Enum, Values: Phases),
            new("start", T.Date, Required: true),
            new("end", T.Date),
            new("completed", T.Bool),
            new("entryIDs", T.UuidList),
            new("distractions", T.Int),
        ]),
    ];

    /// <summary>Dates outside these years are refused: nothing real is recorded there, and date arithmetic near year 1 or 9999 overflows.</summary>
    public const int FirstYear = 1900, LastYear = 2200;

    /// <summary>Limits that keep durations, money and rounding arithmetic finite.</summary>
    public const double MaxNumber = 1e12;
    public const int MaxInt = 1_000_000;

    public static readonly JsonDocumentOptions DocumentOptions = new() { AllowDuplicateProperties = false, MaxDepth = 64 };

    /// <summary>Thrown for a file that is JSON but not a TimeCraft data file at all.</summary>
    public sealed class NotTimeCraftException(string message) : DataFileException(message);

    /// <summary>
    /// Checks a whole data.json. With <paramref name="asBackup"/>, the file must also look like a TimeCraft
    /// file (version and the four main lists), which is what tells a backup apart from any other JSON.
    /// </summary>
    public static void CheckDataFile(byte[] raw, bool asBackup)
    {
        JsonDocument doc;
        try { doc = JsonDocument.Parse(raw, DocumentOptions); }
        catch (Exception e) when (e is JsonException or ArgumentException)
        {
            if (asBackup) throw new NotTimeCraftException("not JSON, or a key is repeated");
            throw new DataFileException("the file is not valid JSON or repeats a key (" + e.Message + ")");
        }
        using (doc)
        {
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object) Fail(asBackup, "the file is not a JSON object");
            if (asBackup)
            {
                if (!root.TryGetProperty("version", out var v0) || v0.ValueKind != JsonValueKind.Number)
                    throw new NotTimeCraftException("no version");
                foreach (var key in new[] { "clients", "projects", "tasks", "entries" })
                    if (!root.TryGetProperty(key, out var l0) || l0.ValueKind != JsonValueKind.Array)
                        throw new NotTimeCraftException("no " + key + " list");
            }
            if (root.TryGetProperty("version", out var v))
            {
                if (v.ValueKind != JsonValueKind.Number || !v.TryGetInt32(out var version) || version < 1)
                    throw new DataFileException("\"version\" is not a whole number of 1 or more");
                if (version > DataStore.SupportedVersion)
                    throw new NewerVersionException();
            }
            foreach (var (list, _, fields) in Kinds)
            {
                if (!root.TryGetProperty(list, out var arr)) continue; // the Mac treats a missing list as empty
                if (arr.ValueKind != JsonValueKind.Array) throw new DataFileException($"\"{list}\" is not a list");
                var seen = new HashSet<Guid>();
                var i = 0;
                foreach (var item in arr.EnumerateArray())
                {
                    i++;
                    var problem = RecordProblem(item, fields);
                    if (problem is not null) throw new DataFileException($"{list} item {i}: {problem}");
                    var id = Guid.ParseExact(item.GetProperty("id").GetString()!, "D");
                    if (!seen.Add(id)) throw new DataFileException($"{list} item {i}: the id {GuidText.Upper(id)} is used twice");
                }
            }
            if (root.TryGetProperty("settings", out var s))
            {
                if (s.ValueKind != JsonValueKind.Object) throw new DataFileException("\"settings\" is not an object");
                if (RecordProblem(s, SettingsFields) is { } problem) throw new DataFileException("settings: " + problem);
            }
            if (root.TryGetProperty("lastTaskID", out var last) && last.ValueKind != JsonValueKind.Null && !IsUuid(last))
                throw new DataFileException("\"lastTaskID\" is not an id");
        }
    }

    public sealed class NewerVersionException() : DataFileException("This file was made by a newer TimeCraft. Update TimeCraft, then open it.");

    static void Fail(bool asBackup, string why)
    {
        if (asBackup) throw new NotTimeCraftException(why);
        throw new DataFileException(why);
    }

    /// <summary>Checks one record (a list item, or a sync record). Null when it is fine, else what is wrong.</summary>
    public static string? RecordProblem(JsonElement item, IReadOnlyList<Field> fields)
    {
        if (item.ValueKind != JsonValueKind.Object) return "not a record (empty, or not an object)";
        foreach (var f in fields)
        {
            if (!item.TryGetProperty(f.Name, out var value))
            {
                if (f.Required) return $"\"{f.Name}\" is missing";
                continue;
            }
            if (value.ValueKind == JsonValueKind.Null)
            {
                if (f.Nullable) continue;
                return $"\"{f.Name}\" is null";
            }
            if (f.Type == T.Object)
            {
                if (value.ValueKind != JsonValueKind.Object) return $"\"{f.Name}\" is not an object";
                if (RecordProblem(value, f.Members!) is { } inner) return $"{f.Name}: {inner}";
                continue;
            }
            if (f.Type == T.ObjectList)
            {
                if (value.ValueKind != JsonValueKind.Array) return $"\"{f.Name}\" is not a list";
                var n = 0;
                foreach (var member in value.EnumerateArray())
                {
                    n++;
                    if (RecordProblem(member, f.Members!) is { } inner) return $"{f.Name} item {n}: {inner}";
                }
                continue;
            }
            if (!Fits(value, f)) return $"\"{f.Name}\" is not a valid {Describe(f.Type)}";
        }
        return null;
    }

    public static Field[]? FieldsForSyncKind(string kind) =>
        Kinds.FirstOrDefault(k => k.SyncKind == kind).Fields;

    static bool Fits(JsonElement v, Field f) => f.Type switch
    {
        T.Uuid => IsUuid(v),
        T.Text => v.ValueKind == JsonValueKind.String,
        T.Number => v.ValueKind == JsonValueKind.Number && v.TryGetDouble(out var d) && double.IsFinite(d) && Math.Abs(d) <= MaxNumber,
        T.Int => v.ValueKind == JsonValueKind.Number && v.TryGetInt32(out var i) && Math.Abs(i) <= MaxInt,
        T.Bool => v.ValueKind is JsonValueKind.True or JsonValueKind.False,
        T.Date => IsDate(v),
        T.Enum => v.ValueKind == JsonValueKind.String && f.Values!.Contains(v.GetString(), StringComparer.Ordinal),
        T.TextList => v.ValueKind == JsonValueKind.Array && v.EnumerateArray().All(x => x.ValueKind == JsonValueKind.String),
        T.UuidList => v.ValueKind == JsonValueKind.Array && v.EnumerateArray().All(IsUuid),
        _ => false,
    };

    static bool IsUuid(JsonElement v) =>
        v.ValueKind == JsonValueKind.String && Guid.TryParseExact(v.GetString(), "D", out _);

    static bool IsDate(JsonElement v) =>
        v.ValueKind == JsonValueKind.String
        && DateTimeOffset.TryParse(v.GetString(), CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out var d)
        && d.Year is >= FirstYear and <= LastYear;

    static string Describe(T t) => t switch
    {
        T.Uuid => "id", T.Text => "text", T.Number => "number", T.Int => "whole number", T.Bool => "true/false",
        T.Date => "date", T.Enum => "choice", T.TextList => "list of text", T.UuidList => "list of ids", _ => "value",
    };
}

/// <summary>
/// A last safety net after decoding: no null where the C# model says a value is always there, and no null
/// item in any list, at any depth. The schema check should already have refused these.
/// </summary>
public static class ModelCheck
{
    static readonly System.Reflection.NullabilityInfoContext Nullability = new();

    public static void NoNulls(object root) => Walk(root, "data", 0);

    static void Walk(object value, string path, int depth)
    {
        if (depth > 16) return;
        var type = value.GetType();
        if (type.IsPrimitive || value is string or Guid or DateTimeOffset or Enum or JsonElement or System.Text.Json.Nodes.JsonNode) return;
        if (value is System.Collections.IDictionary) return; // Extra: raw JSON kept as it is
        if (value is System.Collections.IEnumerable list)
        {
            var i = 0;
            foreach (var item in list)
            {
                i++;
                if (item is null) throw new InvalidDataException($"{path} item {i} is empty");
                Walk(item, $"{path} item {i}", depth + 1);
            }
            return;
        }
        foreach (var p in type.GetProperties(System.Reflection.BindingFlags.Public | System.Reflection.BindingFlags.Instance))
        {
            if (!p.CanRead || !p.CanWrite || p.GetIndexParameters().Length > 0) continue;
            var v = p.GetValue(value);
            if (v is null)
            {
                if (!p.PropertyType.IsValueType && Nullability.Create(p).ReadState == System.Reflection.NullabilityState.NotNull)
                    throw new InvalidDataException($"{path}: \"{p.Name}\" is empty");
                continue;
            }
            Walk(v, path + "." + p.Name, depth + 1);
        }
    }
}
