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

    public void Restore(string path)
    {
        var restored = Decode(File.ReadAllBytes(path));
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
