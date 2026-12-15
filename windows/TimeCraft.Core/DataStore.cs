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
            TeamSlices.LoadLocal(Folder, Data);
        }
        catch (Exception e) when (e is JsonException or InvalidDataException or IOException or FormatException or ArgumentException or InvalidOperationException)
        {
            var aside = Path.Combine(Folder, $"data-unreadable-{DateTimeOffset.UtcNow.ToUnixTimeSeconds()}.json");
            try { File.Copy(FilePath, aside, overwrite: false); } catch (IOException) { }
            Data = new AppData();
            LoadFailed = true;
            LoadError = e is DataSchema.NewerVersionException
                ? $"Your data file was made by a newer TimeCraft. Update TimeCraft. A copy was kept at {aside}."
                : $"Your data file could not be read ({e.Message}). A copy was kept at {aside}.";
        }
    }

    /// <summary>
    /// Reads data.json bytes. The whole file is checked against <see cref="DataSchema"/> first, so a damaged or
    /// foreign file fails here (and loads read-only) instead of crashing the app later.
    /// </summary>
    public static AppData Decode(byte[] raw)
    {
        DataSchema.CheckDataFile(raw, asBackup: false);
        return DecodeChecked(raw);
    }

    /// <summary>Decoding after the schema check; also refuses explicit nulls and repeated keys the check could not see.</summary>
    static AppData DecodeChecked(byte[] raw)
    {
        AppData data;
        try { data = JsonSerializer.Deserialize<AppData>(raw, StrictOptions) ?? throw new InvalidDataException("the file is empty"); }
        catch (Exception e) when (e is JsonException or FormatException or InvalidOperationException or ArgumentException or OverflowException)
        {
            throw new InvalidDataException(e.Message, e);
        }
        ModelCheck.NoNulls(data);
        foreach (var f in data.FocusIntervals) f.FillDefaults();
        return data;
    }

    public static byte[] Encode(AppData data) => Encoding.UTF8.GetBytes(TcJson.Pretty(data));

    /// <summary>Writes data.json atomically (temp file, then replace). Refuses while the last load failed.</summary>
    public void Save()
    {
        if (LoadFailed) throw new InvalidOperationException("Not saving over an unreadable data file. Restore a backup first.");
        var bytes = Encode(TeamSlices.Personal(Data)); // team records live in teams/<id>/mine.json, never in data.json
        Decode(bytes); // never write something we cannot read back
        AtomicFile.Write(FilePath, bytes);
        TeamSlices.SaveLocal(Folder, Data);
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

    /// <summary>Explicit nulls in non-optional fields and repeated keys are refused, not tolerated.</summary>
    internal static readonly JsonSerializerOptions StrictOptions = new(TcJson.Options)
    {
        RespectNullableAnnotations = true,
        AllowDuplicateProperties = false,
    };

    /// <summary>
    /// Reads a file the person picked to restore. It must be a TimeCraft data file (Mac or Windows) that passes
    /// the full schema check. Throws <see cref="InvalidDataException"/> with a message for the person; changes nothing.
    /// </summary>
    public static AppData ReadBackup(byte[] raw)
    {
        try
        {
            DataSchema.CheckDataFile(raw, asBackup: true);
            return DecodeChecked(raw);
        }
        catch (DataSchema.NotTimeCraftException) { throw new InvalidDataException(NotOurs); }
        catch (DataSchema.NewerVersionException) { throw new InvalidDataException("This backup was made by a newer TimeCraft. Update TimeCraft, then restore it."); }
        catch (Exception e) when (e is DataSchema.DataFileException or InvalidDataException) { throw new InvalidDataException("This TimeCraft backup is damaged and can't be restored: " + e.Message + "."); }
    }

    public static AppData ReadBackup(string path) => ReadBackup(File.ReadAllBytes(path));

    public void Restore(string path)
    {
        var restored = ReadBackup(path);
        if (!LoadFailed) BackupNow();
        LoadFailed = false;
        LoadError = null;
        var teams = TeamSlices.AllTeams(Data); // a backup holds personal records only; keep the current team records
        restored = TeamSlices.Personal(restored);
        TeamSlices.Merge(teams, restored);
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
        // On Windows the replace fails with "Access denied" while another handle has the target open
        // (a reader in this app, the search indexer, antivirus, a sync client). That lasts moments: retry.
        for (var attempt = 0; ; attempt++)
        {
            try { File.Move(tmp, path, overwrite: true); return; }
            catch (Exception e) when (e is UnauthorizedAccessException or IOException && attempt < RetryDelaysMs.Length)
            {
                Thread.Sleep(RetryDelaysMs[attempt]);
            }
            catch
            {
                try { File.Delete(tmp); } catch (Exception d) when (d is IOException or UnauthorizedAccessException) { }
                throw;
            }
        }
    }

    static readonly int[] RetryDelaysMs = [20, 50, 100, 200, 400];
}
