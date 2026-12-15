using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;

namespace TimeCraft.Core;

// Mirrors Sources/TimeCraft/Models.swift (macOS 0.9.12). Rules that keep both apps compatible:
// - Every non-optional Swift property is always written (Swift's synthesized decoders require the key).
// - Optional Swift properties are nullable here and left out when null.
// - Keys this app does not know are kept in Extra and written back unchanged.

public enum RoundingMethod { None, Down, Up, Nearest }
public enum FocusPhase { Work, ShortBreak, LongBreak }

public abstract class Record
{
    [JsonPropertyName("id")] public Guid Id { get; set; } = Guid.NewGuid();

    /// <summary>Fields written by a newer or different app version. Never dropped.</summary>
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }
}

public sealed class Client : Record
{
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("notes")] public string Notes { get; set; } = "";
    /// <summary>Set when the client belongs to a team. Never stored in data.json.</summary>
    [JsonPropertyName("teamID")] public Guid? TeamId { get; set; }
}

public sealed class Project : Record
{
    [JsonPropertyName("clientID")] public Guid? ClientId { get; set; }
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("colorHex")] public string ColorHex { get; set; } = "#3B82F6";
    [JsonPropertyName("defaultHourlyRate")] public double DefaultHourlyRate { get; set; }
    [JsonPropertyName("defaultRoundingMinutes")] public int DefaultRoundingMinutes { get; set; }
    [JsonPropertyName("defaultRoundingMethod")] public RoundingMethod DefaultRoundingMethod { get; set; } = RoundingMethod.None;
    [JsonPropertyName("plannedHours")] public double? PlannedHours { get; set; }
    [JsonPropertyName("plannedBudget")] public double? PlannedBudget { get; set; }
    [JsonPropertyName("startDate")] public DateTimeOffset? StartDate { get; set; }
    [JsonPropertyName("dueDate")] public DateTimeOffset? DueDate { get; set; }
    [JsonPropertyName("notes")] public string Notes { get; set; } = "";
    [JsonPropertyName("archived")] public bool Archived { get; set; }
    [JsonPropertyName("createdAt")] public DateTimeOffset CreatedAt { get; set; } = Clock.NowWholeSeconds();
    /// <summary>Set when the project belongs to a team (see TEAM_FORMAT.md). Never stored in data.json.</summary>
    [JsonPropertyName("teamID")] public Guid? TeamId { get; set; }
}

public sealed class TaskItem : Record
{
    [JsonPropertyName("projectID")] public Guid ProjectId { get; set; }
    [JsonPropertyName("name")] public string Name { get; set; } = "";
    [JsonPropertyName("billable")] public bool Billable { get; set; } = true;
    [JsonPropertyName("hourlyRate")] public double? HourlyRate { get; set; }
    [JsonPropertyName("roundingMethod")] public RoundingMethod? RoundingMethod { get; set; }
    [JsonPropertyName("roundingMinutes")] public int? RoundingMinutes { get; set; }
    [JsonPropertyName("plannedHours")] public double? PlannedHours { get; set; }
    [JsonPropertyName("dueDate")] public DateTimeOffset? DueDate { get; set; }
    [JsonPropertyName("completed")] public bool Completed { get; set; }
    [JsonPropertyName("notes")] public string Notes { get; set; } = "";
    [JsonPropertyName("createdAt")] public DateTimeOffset CreatedAt { get; set; } = Clock.NowWholeSeconds();
    [JsonPropertyName("estimatedIntervals")] public int? EstimatedIntervals { get; set; }
    [JsonPropertyName("tags")] public List<string> Tags { get; set; } = [];
    [JsonPropertyName("focusPresetID")] public Guid? FocusPresetId { get; set; }
}

public sealed class TimeEntry : Record
{
    [JsonPropertyName("taskID")] public Guid TaskId { get; set; }
    [JsonPropertyName("start")] public DateTimeOffset Start { get; set; }
    /// <summary>Null while the timer runs.</summary>
    [JsonPropertyName("end")] public DateTimeOffset? End { get; set; }
    [JsonPropertyName("note")] public string Note { get; set; } = "";
    [JsonPropertyName("billed")] public bool Billed { get; set; }
    [JsonPropertyName("paid")] public bool Paid { get; set; }
    /// <summary>Private work diary. Left out of sync unless diary sharing is on.</summary>
    [JsonPropertyName("diary")] public string Diary { get; set; } = "";
    [JsonPropertyName("rating")] public int? Rating { get; set; }
    [JsonPropertyName("tags")] public List<string> Tags { get; set; } = [];
    /// <summary>Team entries only: who logged the time, and in which role.</summary>
    [JsonPropertyName("memberID")] public Guid? MemberId { get; set; }
    [JsonPropertyName("roleID")] public Guid? RoleId { get; set; }

    [JsonIgnore] public bool IsRunning => End is null;
}

public sealed class FocusInterval : Record
{
    [JsonPropertyName("taskID")] public Guid? TaskId { get; set; }
    [JsonPropertyName("phase")] public FocusPhase Phase { get; set; } = FocusPhase.Work;
    [JsonPropertyName("start")] public DateTimeOffset Start { get; set; }
    [JsonPropertyName("end")] public DateTimeOffset End { get; set; }
    [JsonPropertyName("completed")] public bool Completed { get; set; }
    [JsonPropertyName("entryIDs")] public List<Guid> EntryIds { get; set; } = [];
    [JsonPropertyName("distractions")] public int Distractions { get; set; }

    /// <summary>The Mac reads a missing "end" as the start (Models.swift); do the same after decoding.</summary>
    public void FillDefaults()
    {
        if (End == default) End = Start;
    }
}

/// <summary>The whole local database (data.json). Settings are per device and kept as raw JSON.</summary>
public sealed class AppData
{
    [JsonPropertyName("version")] public int Version { get; set; } = 1;
    [JsonPropertyName("clients")] public List<Client> Clients { get; set; } = [];
    [JsonPropertyName("projects")] public List<Project> Projects { get; set; } = [];
    [JsonPropertyName("tasks")] public List<TaskItem> Tasks { get; set; } = [];
    [JsonPropertyName("entries")] public List<TimeEntry> Entries { get; set; } = [];
    [JsonPropertyName("settings")] public JsonObject Settings { get; set; } = new();
    [JsonPropertyName("lastTaskID")] public Guid? LastTaskId { get; set; }
    [JsonPropertyName("focusIntervals")] public List<FocusInterval> FocusIntervals { get; set; } = [];
    [JsonExtensionData] public Dictionary<string, JsonElement>? Extra { get; set; }
}

public static class Clock
{
    public static Func<DateTimeOffset> Now { get; set; } = () => DateTimeOffset.UtcNow;

    public static DateTimeOffset NowWholeSeconds()
    {
        var n = Now().ToUniversalTime();
        return new DateTimeOffset(n.Ticks - n.Ticks % TimeSpan.TicksPerSecond, TimeSpan.Zero);
    }
}
