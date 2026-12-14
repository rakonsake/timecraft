using System.Globalization;
using System.Text;
using System.Text.Json;

namespace TimeCraft.Core;

/// <summary>
/// Loads and saves data.json in the app folder (%LOCALAPPDATA%\TimeCraft on Windows).
/// Never loses data: an unreadable file is copied aside and <see cref="LoadFailed"/> is set,
/// which also stops sync from publishing the empty state as deletions.
/// </summary>
public sealed class DataStore
{
    public string Folder { get; }
    public string FilePath => Path.Combine(Folder, "data.json");
    public string BackupsFolder => Path.Combine(Folder, "Backups");
    public AppData Data { get; set; } = new();
    public bool LoadFailed { get; private set; }
    public string? LoadError { get; private set; }

    public DataStore(string folder)
    {
        Folder = folder;
        Directory.CreateDirectory(BackupsFolder);
    }

    public static string DefaultFolder() =>
        Environment.GetEnvironmentVariable("TIMECRAFT_SUPPORT_DIR") is { Length: > 0 } custom
            ? custom
            : Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "TimeCraft");

    public void Load()
    {
        LoadFailed = false;
        LoadError = null;
        if (!File.Exists(FilePath)) { Data = new AppData(); return; }
        try
        {
            Data = Decode(File.ReadAllBytes(FilePath));
        }
        catch (Exception e) when (e is JsonException or InvalidDataException or IOException or FormatException or ArgumentException or InvalidOperationException)
        {
            var aside = Path.Combine(Folder, $"data-unreadable-{DateTimeOffset.UtcNow.ToUnixTimeSeconds()}.json");
            try { File.Copy(FilePath, aside, overwrite: false); } catch (IOException) { }
            Data = new AppData();
            LoadFailed = true;
            LoadError = $"Your data file could not be read. A copy was kept at {aside}.";
        }
    }

    public static AppData Decode(byte[] raw)
    {
        var data = JsonSerializer.Deserialize<AppData>(raw, TcJson.Options) ?? throw new InvalidDataException("data.json is empty");
        CheckNoMissingItems(data);
        return data;
    }

    public static byte[] Encode(AppData data) => Encoding.UTF8.GetBytes(TcJson.Pretty(data));

    /// <summary>Writes data.json atomically (temp file, then replace). Refuses while the last load failed.</summary>
    public void Save()
    {
        if (LoadFailed) throw new InvalidOperationException("Not saving over an unreadable data file. Restore a backup first.");
        var bytes = Encode(Data);
        Decode(bytes); // never write something we cannot read back
        AtomicFile.Write(FilePath, bytes);
    }

    public string BackupNow()
    {
        Directory.CreateDirectory(BackupsFolder);
        var dest = Path.Combine(BackupsFolder, "data-" + DateTime.Now.ToString("yyyy-MM-dd_HHmmss", CultureInfo.InvariantCulture) + ".json");
        if (File.Exists(FilePath)) File.Copy(FilePath, dest, overwrite: true);
        foreach (var old in Directory.GetFiles(BackupsFolder, "*.json").OrderByDescending(f => f, StringComparer.Ordinal).Skip(30))
            File.Delete(old);
        return dest;
    }

    /// <summary>The newest data.json layout this build understands.</summary>
    public const int SupportedVersion = 1;

    const string NotOurs = "This file is not a TimeCraft backup. Choose a data.json or a file from the Backups folder.";

    /// <summary>
    /// What every record in a real data.json has. The Mac refuses tasks and entries without these;
    /// clients, projects and focus intervals always have an id because both apps always write one.
    /// </summary>
    static readonly (string List, string[] Uuids, string[] Strings, string[] Dates)[] Shape =
    [
        ("clients", ["id"], ["name"], []),
        ("projects", ["id"], ["name"], []),
        ("tasks", ["id", "projectID"], [], []),
        ("entries", ["id", "taskID"], [], ["start"]),
        ("focusIntervals", ["id"], [], ["start"]),
    ];

    /// <summary>Restore is stricter than loading: explicit nulls and repeated keys are refused, not tolerated.</summary>
    static readonly JsonSerializerOptions StrictOptions = new(TcJson.Options)
    {
        RespectNullableAnnotations = true,
        AllowDuplicateProperties = false,
    };

    /// <summary>
    /// Reads a file the person picked to restore and checks that it is a TimeCraft data file
    /// (Mac or Windows), so that an unrelated or damaged JSON file can never replace their data.
    /// Throws <see cref="InvalidDataException"/> with a message for the person; changes nothing.
    /// </summary>
    public static AppData ReadBackup(byte[] raw)
    {
        JsonDocument doc;
        try { doc = JsonDocument.Parse(raw, new JsonDocumentOptions { AllowDuplicateProperties = false }); }
        catch (Exception e) when (e is JsonException or ArgumentException) { throw new InvalidDataException(NotOurs); }
        using (doc)
        {
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object
                || !root.TryGetProperty("version", out var v) || v.ValueKind != JsonValueKind.Number
                || !v.TryGetInt32(out var version) || version < 1)
                throw new InvalidDataException(NotOurs);
            foreach (var key in new[] { "clients", "projects", "tasks", "entries" })
                if (!root.TryGetProperty(key, out var list) || list.ValueKind != JsonValueKind.Array)
                    throw new InvalidDataException(NotOurs);
            if (root.TryGetProperty("settings", out var settings) && settings.ValueKind != JsonValueKind.Object)
                throw new InvalidDataException(NotOurs);
            if (version > SupportedVersion)
                throw new InvalidDataException("This backup was made by a newer TimeCraft. Update TimeCraft, then restore it.");
            foreach (var (name, uuids, strings, dates) in Shape)
            {
                if (!root.TryGetProperty(name, out var list)) continue; // focusIntervals is optional
                if (list.ValueKind != JsonValueKind.Array) throw Damaged($"\"{name}\" is not a list");
                var seen = new HashSet<Guid>();
                var i = 0;
                foreach (var item in list.EnumerateArray())
                {
                    var where = $"{name} item {i + 1}";
                    if (item.ValueKind != JsonValueKind.Object) throw Damaged($"{where} is empty or not a record");
                    foreach (var key in uuids)
                        if (!item.TryGetProperty(key, out var id) || id.ValueKind != JsonValueKind.String || !Guid.TryParse(id.GetString(), out var g))
                            throw Damaged($"{where} has no valid \"{key}\"");
                        else if (key == "id" && !seen.Add(g))
                            throw Damaged($"{where} repeats the id {g.ToString().ToUpperInvariant()}");
                    foreach (var key in strings)
                        if (!item.TryGetProperty(key, out var str) || str.ValueKind != JsonValueKind.String)
                            throw Damaged($"{where} has no \"{key}\"");
                    foreach (var key in dates)
                        if (!item.TryGetProperty(key, out var d) || d.ValueKind != JsonValueKind.String)
                            throw Damaged($"{where} has no \"{key}\" date");
                    i++;
                }
            }
        }
        AppData data;
        try { data = JsonSerializer.Deserialize<AppData>(raw, StrictOptions) ?? throw Damaged("it is empty"); }
        catch (Exception e) when (e is JsonException or FormatException or InvalidOperationException or ArgumentException)
        {
            throw Damaged(e.Message);
        }
        CheckNoMissingItems(data);
        return data;
    }

    static InvalidDataException Damaged(string why) => new("This TimeCraft backup is damaged and can't be restored: " + why + ".");

    /// <summary>A null in a list would crash the app later; such a file is treated as unreadable.</summary>
    static void CheckNoMissingItems(AppData d)
    {
        if (d.Clients.Contains(null!) || d.Projects.Contains(null!) || d.Tasks.Contains(null!)
            || d.Entries.Contains(null!) || d.FocusIntervals.Contains(null!) || d.Settings is null)
            throw new InvalidDataException("The data file has an empty record in one of its lists.");
    }

    public static AppData ReadBackup(string path) => ReadBackup(File.ReadAllBytes(path));

    public void Restore(string path)
    {
        var restored = ReadBackup(path);
        if (!LoadFailed) BackupNow();
        LoadFailed = false;
        LoadError = null;
        Data = restored;
        Save();
    }
}

public static class AtomicFile
{
    public static void Write(string path, byte[] bytes)
    {
        var dir = Path.GetDirectoryName(Path.GetFullPath(path))!;
        Directory.CreateDirectory(dir);
        var tmp = Path.Combine(dir, $".{Path.GetFileName(path)}.{Guid.NewGuid():N}.tmp");
        File.WriteAllBytes(tmp, bytes);
        File.Move(tmp, path, overwrite: true);
    }
}
