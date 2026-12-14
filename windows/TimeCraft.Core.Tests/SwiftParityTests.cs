using System.Text.RegularExpressions;
using T = TimeCraft.Core.DataSchema.T;

namespace TimeCraft.Core.Tests;

/// <summary>
/// Keeps <see cref="DataSchema"/> in step with the Mac. Reads Sources/TimeCraft/Models.swift from the repository
/// and checks that every stored property of every model, settings included, has a schema field of the same
/// JSON type, that Swift optionals may be null, and that enum choices match. When the Mac adds or changes a
/// field, this fails until the Windows schema follows.
/// </summary>
public class SwiftParityTests
{
    static string ModelsSwift()
    {
        for (var dir = new DirectoryInfo(AppContext.BaseDirectory); dir is not null; dir = dir.Parent)
        {
            var path = Path.Combine(dir.FullName, "Sources", "TimeCraft", "Models.swift");
            if (File.Exists(path)) return File.ReadAllText(path);
        }
        throw new FileNotFoundException("Sources/TimeCraft/Models.swift not found above " + AppContext.BaseDirectory);
    }

    /// <summary>Stored properties of a Swift struct: name, type, optional.</summary>
    static List<(string Name, string Type, bool Optional)> Properties(string swift, string structName)
    {
        var start = Regex.Match(swift, @"^struct " + structName + @"\b[^{]*\{", RegexOptions.Multiline);
        Assert.True(start.Success, "struct " + structName + " not found in Models.swift");
        var result = new List<(string, string, bool)>();
        var depth = 1;
        var body = swift[(start.Index + start.Length)..];
        var next = Regex.Match(body, @"^(struct|enum|final class|extension) ", RegexOptions.Multiline);
        var keys = Regex.Match(next.Success ? body[..next.Index] : body, @"enum CodingKeys[^{]*\{\s*case ([^}]+)\}");
        // An explicit CodingKeys enum limits what is encoded.
        var codingKeys = keys.Success ? keys.Groups[1].Value.Split(',').Select(k => k.Trim()).ToHashSet() : null;
        foreach (var rawLine in body.Split('\n'))
        {
            var line = Regex.Replace(rawLine, @"//.*$", "").Trim();
            if (depth == 1)
            {
                var m = Regex.Match(line, @"^(?:var|let)\s+(\w+)\s*(?::\s*([^=]+?))?\s*(?:=\s*(.+))?$");
                if (m.Success && !line.StartsWith("static") && !(line.Contains('{') && !m.Groups[3].Success))
                {
                    var type = m.Groups[2].Success ? m.Groups[2].Value.Trim() : Infer(m.Groups[3].Value.Trim());
                    var optional = type.EndsWith('?');
                    result.Add((m.Groups[1].Value, type.TrimEnd('?'), optional));
                }
            }
            depth += line.Count(c => c == '{') - line.Count(c => c == '}');
            if (depth <= 0) break;
        }
        return codingKeys is null ? result : result.Where(p => codingKeys.Contains(p.Item1)).ToList();
    }

    static string Infer(string expr) => expr switch
    {
        "true" or "false" => "Bool",
        "UUID()" => "UUID",
        "Date()" => "Date",
        _ when Regex.IsMatch(expr, @"^-?\d+$") => "Int",
        _ when Regex.IsMatch(expr, @"^-?\d+\.\d+$") => "Double",
        _ when expr.Contains('"') => "String",
        _ when Regex.Match(expr, @"^(\w+)\(\)$") is { Success: true } m => m.Groups[1].Value,
        _ when Regex.Match(expr, @"^(\w+)\.defaults\(") is { Success: true } m => "[" + m.Groups[1].Value + "]",
        _ => throw new InvalidOperationException("Can't infer the Swift type of '" + expr + "': add a type annotation in the test"),
    };

    static string[]? EnumCases(string swift, string name)
    {
        var m = Regex.Match(swift, @"^enum " + name + @": String[^{]*\{\s*case ([^\n]+)", RegexOptions.Multiline);
        return m.Success ? m.Groups[1].Value.Split(',').Select(c => c.Trim()).ToArray() : null;
    }

    static T Expected(string swift, string type) => type switch
    {
        "Bool" => T.Bool,
        "Int" => T.Int,
        "Double" => T.Number,
        "String" => T.Text,
        "Date" => T.Date,
        "UUID" => T.Uuid,
        "[String]" => T.TextList,
        "[UUID]" => T.UuidList,
        "FocusSettings" or "AppSettings" => T.Object,
        "[FocusPreset]" => T.ObjectList,
        _ when EnumCases(swift, type) is not null => T.Enum,
        _ => throw new InvalidOperationException("Unknown Swift type " + type),
    };

    public static IEnumerable<object[]> Models() =>
    [
        ["Client", "clients"], ["Project", "projects"], ["TaskItem", "tasks"], ["TimeEntry", "entries"],
        ["FocusInterval", "focusIntervals"], ["AppSettings", "settings"], ["FocusSettings", "settings.focus"],
        ["FocusPreset", "settings.focus.presets"],
    ];

    static DataSchema.Field[] SchemaFor(string where) => where switch
    {
        "settings" => DataSchema.SettingsFields,
        "settings.focus" => DataSchema.FocusFields,
        "settings.focus.presets" => DataSchema.PresetFields,
        _ => DataSchema.Kinds.Single(k => k.List == where).Fields,
    };

    [Theory]
    [MemberData(nameof(Models))]
    public void Schema_matches_the_Mac_model(string swiftStruct, string where)
    {
        var swift = ModelsSwift();
        var props = Properties(swift, swiftStruct);
        var fields = SchemaFor(where);
        Assert.NotEmpty(props);
        Assert.Equal(props.Select(p => p.Name).Order(), fields.Select(f => f.Name).Order());
        foreach (var (name, type, optional) in props)
        {
            var f = fields.Single(x => x.Name == name);
            Assert.True(Expected(swift, type) == f.Type, $"{swiftStruct}.{name}: Swift {type}, schema {f.Type}");
            if (optional) Assert.True(f.Nullable, $"{swiftStruct}.{name} is optional on the Mac, so null must be allowed");
            if (f.Type == T.Enum) Assert.Equal(EnumCases(swift, type)!.Order(), f.Values!.Order());
        }
    }

    [Theory]
    [InlineData("\"currencyCode\":42")]
    [InlineData("\"focus\":\"bad\"")]
    [InlineData("\"hotkeyEnabled\":\"yes\"")]
    [InlineData("\"timeFormat\":\"workingDays\"")]
    [InlineData("\"workingDayHours\":\"8\"")]
    [InlineData("\"idleTimeoutMinutes\":2.5")]
    [InlineData("\"focus\":{\"presets\":[{\"id\":\"C1A1E000-0000-4000-8000-000000000007\",\"name\":\"x\"}]}")]
    [InlineData("\"focus\":{\"presets\":[null]}")]
    [InlineData("\"focus\":{\"presets\":{}}")]
    [InlineData("\"focus\":{\"distractingApps\":[1]}")]
    [InlineData("\"focus\":{\"distractionAction\":\"block\"}")]
    [InlineData("\"focus\":{\"alarmVolume\":true}")]
    [InlineData("\"focus\":{\"selectedPresetID\":\"x\"}")]
    public void Restore_refuses_settings_of_the_wrong_type(string setting)
    {
        var json = "{\"version\":1,\"clients\":[],\"projects\":[],\"tasks\":[],\"entries\":[],\"settings\":{" + setting + "}}";
        var e = Assert.Throws<InvalidDataException>(() => DataStore.ReadBackup(System.Text.Encoding.UTF8.GetBytes(json)));
        Assert.Contains("settings", e.Message);
    }

    [Theory]
    [InlineData("\"currencyCode\":null")]
    [InlineData("\"focus\":null")]
    [InlineData("\"focus\":{}")]
    [InlineData("\"focus\":{\"presets\":[]}")]
    [InlineData("\"someFutureSetting\":{\"anything\":[1,\"x\",null]}")]
    [InlineData("\"focus\":{\"someFutureFocusSetting\":\"x\"}")]
    public void Restore_accepts_what_the_Mac_accepts_and_keeps_unknown_settings(string setting)
    {
        var json = "{\"version\":1,\"clients\":[],\"projects\":[],\"tasks\":[],\"entries\":[],\"settings\":{" + setting + "}}";
        var data = DataStore.ReadBackup(System.Text.Encoding.UTF8.GetBytes(json));
        var s = new AppSettings(data.Settings);
        _ = (s.CurrencyCode, s.Focus.Presets, s.Focus.SelectedPreset, s.HotkeyEnabled);
        if (setting.Contains("Future")) Assert.Contains("Future", DataStore.Encode(data).Length > 0 ? System.Text.Encoding.UTF8.GetString(DataStore.Encode(data)) : "");
    }
}

public class PresetPreservationTests
{
    [Fact]
    public void Editing_a_preset_keeps_keys_from_a_newer_Mac()
    {
        const string id = "C1A1E000-0000-4000-8000-000000000007";
        var settings = (System.Text.Json.Nodes.JsonObject)System.Text.Json.Nodes.JsonNode.Parse(
            "{\"focus\":{\"presets\":[{\"id\":\"" + id + "\",\"name\":\"A\",\"workMinutes\":25,\"shortBreakMinutes\":5," +
            "\"longBreakMinutes\":15,\"intervalsBeforeLongBreak\":4,\"alarmSoundFromFutureMac\":\"Hero\"}]}}")!;
        var focus = new AppSettings(settings).Focus;
        var presets = focus.Presets;
        presets[0].Name = "B";
        presets.Add(new FocusPreset { Name = "New" });
        focus.Presets = presets;

        var stored = settings["focus"]!["presets"]!.AsArray();
        Assert.Equal("B", (string?)stored[0]!["name"]);
        Assert.Equal("Hero", (string?)stored[0]!["alarmSoundFromFutureMac"]);
        Assert.Equal("New", (string?)stored[1]!["name"]);
        Assert.Null(stored[1]!["alarmSoundFromFutureMac"]);
    }
}
