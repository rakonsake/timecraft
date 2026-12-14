using System.Globalization;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;

namespace TimeCraft.Core;

/// <summary>
/// JSON settings that match what the Mac app (Swift JSONEncoder, .iso8601 dates) reads and writes:
/// UTC dates without fractional seconds, UUIDs as upper-case strings, absent keys for empty optionals,
/// enum raw values as strings. See SYNC_FORMAT.md.
/// </summary>
public static class TcJson
{
    public static readonly JsonSerializerOptions Options = Create();

    static JsonSerializerOptions Create()
    {
        var o = new JsonSerializerOptions
        {
            DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
            Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
            PropertyNameCaseInsensitive = false,
            NumberHandling = JsonNumberHandling.Strict,
        };
        o.Converters.Add(new IsoDateConverter());
        o.Converters.Add(new UpperGuidConverter());
        o.Converters.Add(new JsonStringEnumConverter(JsonNamingPolicy.CamelCase, allowIntegerValues: false));
        return o;
    }

    /// <summary>Serializes with keys sorted at every level, compact, no escaped slashes or non-ASCII.</summary>
    public static string Canonical<T>(T value)
    {
        var node = JsonSerializer.SerializeToNode(value, Options);
        return Canonical(node);
    }

    public static string Canonical(JsonNode? node)
    {
        var sb = new StringBuilder();
        Write(Sort(node), sb);
        return sb.ToString();
    }

    /// <summary>Pretty-printed, sorted keys: the shape of the Mac's data.json.</summary>
    public static string Pretty<T>(T value)
    {
        var node = Sort(JsonSerializer.SerializeToNode(value, Options));
        return node?.ToJsonString(new JsonSerializerOptions { WriteIndented = true, NewLine = "\n", Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping }) ?? "null";
    }

    static JsonNode? Sort(JsonNode? node)
    {
        switch (node)
        {
            case JsonObject obj:
                var sorted = new JsonObject();
                foreach (var kv in obj.OrderBy(k => k.Key, StringComparer.Ordinal))
                    sorted[kv.Key] = Sort(kv.Value?.DeepClone());
                return sorted;
            case JsonArray arr:
                var a = new JsonArray();
                foreach (var item in arr) a.Add(Sort(item?.DeepClone()));
                return a;
            default:
                return node?.DeepClone();
        }
    }

    static void Write(JsonNode? node, StringBuilder sb)
    {
        var json = node?.ToJsonString(new JsonSerializerOptions { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping }) ?? "null";
        sb.Append(json);
    }

    public static string FormatDate(DateTimeOffset d) =>
        d.ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture);

    /// <summary>Seconds since 1970 with exactly 3 decimals, as the Mac writes "t".</summary>
    public static string FormatStamp(double t) => t.ToString("0.000", CultureInfo.InvariantCulture);
}

/// <summary>ISO 8601 in UTC, whole seconds on write (Swift's .iso8601 decoder rejects fractions); lenient on read.</summary>
public sealed class IsoDateConverter : JsonConverter<DateTimeOffset>
{
    public override DateTimeOffset Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
    {
        var s = reader.GetString() ?? throw new JsonException("date expected");
        return DateTimeOffset.Parse(s, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal);
    }

    public override void Write(Utf8JsonWriter writer, DateTimeOffset value, JsonSerializerOptions options) =>
        writer.WriteStringValue(TcJson.FormatDate(value));
}

/// <summary>Swift encodes UUID as upper-case hyphenated text.</summary>
public sealed class UpperGuidConverter : JsonConverter<Guid>
{
    public override Guid Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options) =>
        Guid.Parse(reader.GetString() ?? throw new JsonException("uuid expected"));

    public override void Write(Utf8JsonWriter writer, Guid value, JsonSerializerOptions options) =>
        writer.WriteStringValue(value.ToString("D").ToUpperInvariant());
}

public static class GuidText
{
    public static string Upper(Guid g) => g.ToString("D").ToUpperInvariant();
    public static string Lower(Guid g) => g.ToString("D");
}
