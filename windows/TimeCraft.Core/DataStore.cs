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
        catch (Exception e) when (e is JsonException or InvalidDataException or IOException or FormatException)
        {
            var aside = Path.Combine(Folder, $"data-unreadable-{DateTimeOffset.UtcNow.ToUnixTimeSeconds()}.json");
            try { File.Copy(FilePath, aside, overwrite: false); } catch (IOException) { }
            Data = new AppData();
            LoadFailed = true;
            LoadError = $"Your data file could not be read. A copy was kept at {aside}.";
        }
    }

    public static AppData Decode(byte[] raw) =>
        JsonSerializer.Deserialize<AppData>(raw, TcJson.Options) ?? throw new InvalidDataException("data.json is empty");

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

    static readonly string[] RequiredLists = ["clients", "projects", "tasks", "entries"];

    /// <summary>
    /// Reads a file the person picked to restore and checks that it is a TimeCraft data file
    /// (Mac or Windows), so that an unrelated JSON file can never replace their data.
    /// A real data.json always has "version" and the clients/projects/tasks/entries lists.
    /// </summary>
    public static AppData ReadBackup(byte[] raw)
    {
        const string notOurs = "This file is not a TimeCraft backup. Choose a data.json or a file from the Backups folder.";
        System.Text.Json.Nodes.JsonNode? root;
        try { root = System.Text.Json.Nodes.JsonNode.Parse(raw, documentOptions: new JsonDocumentOptions { AllowTrailingCommas = false }); }
        catch (JsonException) { throw new InvalidDataException(notOurs); }
        if (root is not System.Text.Json.Nodes.JsonObject obj) throw new InvalidDataException(notOurs);
        if (!obj.TryGetPropertyValue("version", out var v) || v is not System.Text.Json.Nodes.JsonValue vv || !vv.TryGetValue<int>(out var version) || version < 1)
            throw new InvalidDataException(notOurs);
        foreach (var key in RequiredLists)
            if (!obj.TryGetPropertyValue(key, out var list) || list is not System.Text.Json.Nodes.JsonArray)
                throw new InvalidDataException(notOurs);
        if (obj.TryGetPropertyValue("settings", out var settings) && settings is not null and not System.Text.Json.Nodes.JsonObject)
            throw new InvalidDataException(notOurs);
        if (version > SupportedVersion)
            throw new InvalidDataException("This backup was made by a newer TimeCraft. Update TimeCraft, then restore it.");
        AppData data;
        try { data = Decode(raw); }
        catch (Exception e) when (e is JsonException or FormatException or InvalidOperationException) { throw new InvalidDataException("This TimeCraft backup is damaged and can't be read: " + e.Message); }
        return data;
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
