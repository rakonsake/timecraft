using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;

namespace TimeCraft.Core;

/// <summary>
/// Record sync through a shared folder, compatible with the Mac's SyncEngine (SYNC_FORMAT.md, version 1).
/// This device appends only to its own &lt;deviceID&gt;.jsonl and reads the others. Newest change per record
/// wins (time, then device id); deletions are markers. Settings and the last-used task are not synced.
/// </summary>
public sealed class RecordSync
{
    public const string FolderName = "TimeCraft Sync";
    public const int FormatVersion = 1;

    public sealed class Stamp
    {
        [JsonPropertyName("t")] public double T { get; set; }
        [JsonPropertyName("d")] public string D { get; set; } = "";
        [JsonPropertyName("h")] public string? H { get; set; }
        [JsonPropertyName("del")] public bool Del { get; set; }

        public bool IsNewerThan(Stamp o) => T != o.T ? T > o.T : string.CompareOrdinal(D, o.D) > 0;
    }

    public sealed class SyncState
    {
        [JsonPropertyName("folderPath")] public string? FolderPath { get; set; }
        [JsonPropertyName("deviceID")] public string DeviceId { get; set; } = Guid.NewGuid().ToString("D");
        [JsonPropertyName("machineID")] public string MachineId { get; set; } = "";
        [JsonPropertyName("shareDiary")] public bool ShareDiary { get; set; }
        [JsonPropertyName("stamps")] public Dictionary<string, Stamp> Stamps { get; set; } = [];
        [JsonPropertyName("offsets")] public Dictionary<string, long> Offsets { get; set; } = [];
        [JsonPropertyName("devices")] public Dictionary<string, string> DeviceNames { get; set; } = [];
        [JsonPropertyName("joinPending")] public bool JoinPending { get; set; }
        [JsonPropertyName("lastSync")] public DateTimeOffset? LastSync { get; set; }
    }

    readonly DataStore store;
    readonly string statePath;
    readonly string deviceName;
    SyncState state;
    bool allowMassDeleteOnce;

    public string? LastError { get; private set; }
    public (int Count, int Of)? HeldDeletions { get; private set; }
    public int JoinConflicts { get; private set; }
    public string DeviceId => state.DeviceId;
    public string? Folder => state.FolderPath;
    public bool ShareDiary => state.ShareDiary;
    public IReadOnlyDictionary<string, string> Devices => state.DeviceNames;
    public DateTimeOffset? LastSync => state.LastSync;

    /// <param name="machineId">A stable id of this computer. A copied state file on another computer gets a new device id.</param>
    public RecordSync(DataStore store, string deviceName, string machineId)
    {
        this.store = store;
        this.deviceName = deviceName;
        statePath = Path.Combine(store.Folder, "sync-state.json");
        state = LoadState();
        if (state.MachineId != machineId)
        {
            state.DeviceId = Guid.NewGuid().ToString("D");
            state.MachineId = machineId;
            state.Offsets = [];
            SaveState();
        }
    }

    SyncState LoadState()
    {
        try
        {
            if (File.Exists(statePath))
                return JsonSerializer.Deserialize<SyncState>(File.ReadAllBytes(statePath), TcJson.Options) ?? new SyncState();
        }
        catch (JsonException) { }
        return new SyncState();
    }

    void SaveState() => AtomicFile.Write(statePath, JsonSerializer.SerializeToUtf8Bytes(state, TcJson.Options));

    /// <summary>The picked folder itself if it is the sync folder or already holds change files; otherwise "TimeCraft Sync" inside it.</summary>
    public static string SyncFolderFor(string picked)
    {
        picked = Path.TrimEndingDirectorySeparator(Path.GetFullPath(picked));
        if (Path.GetFileName(Path.TrimEndingDirectorySeparator(picked)) == FolderName) return picked;
        if (Directory.Exists(picked) && Directory.EnumerateFiles(picked, "*.jsonl").Any()) return picked;
        return Path.Combine(picked, FolderName);
    }

    /// <summary>Joins a folder: the next sync reads it before sending anything. Back up first (the caller's job).</summary>
    public void Connect(string picked)
    {
        var target = SyncFolderFor(picked);
        Directory.CreateDirectory(target);
        if (state.FolderPath != target)
        {
            state.Stamps = [];
            state.Offsets = [];
            state.DeviceNames = [];
        }
        state.FolderPath = target;
        state.JoinPending = true;
        state.LastSync = null;
        SaveState();
    }

    public void Disconnect()
    {
        state.FolderPath = null;
        state.Offsets = [];
        SaveState();
    }

    public void SetDiarySharing(bool share)
    {
        if (share == state.ShareDiary) return;
        state.ShareDiary = share;
        if (!share)
        {
            // Turning sharing off must not publish a blank diary: re-stamp unchanged entries with their redacted hash.
            foreach (var e in store.Data.Entries)
            {
                var key = "entry:" + GuidText.Lower(e.Id);
                if (state.Stamps.TryGetValue(key, out var s) && s.H == Hash(EntryJson(e, true)))
                    s.H = Hash(EntryJson(e, false));
            }
        }
        SaveState();
    }

    public void PushHeldDeletionsAnyway()
    {
        allowMassDeleteOnce = true;
        HeldDeletions = null;
        SyncNow();
    }

    public void SyncNow()
    {
        if (state.FolderPath is null) return;
        LastError = null;
        if (store.LoadFailed)
        {
            LastError = "Sync paused: your data file could not be read. Restore a backup, then sync resumes.";
            return;
        }
        if (state.JoinPending)
        {
            JoinConflicts = Pull(joining: true);
            if (LastError is not null) return;
            state.JoinPending = false;
            SaveState();
            Push();
        }
        else
        {
            Push();
            if (LastError is not null) return;
            Pull(joining: false);
        }
        if (LastError is null)
        {
            state.LastSync = DateTimeOffset.UtcNow;
            SaveState();
        }
    }

    // MARK: Push

    /// <summary>Appends every record that changed since it was last written. Returns the number of lines written.</summary>
    public int Push()
    {
        if (state.FolderPath is not { } folder) return 0;
        if (store.LoadFailed)
        {
            LastError = "Sync paused: your data file could not be read. Restore a backup, then sync resumes.";
            return 0;
        }
        var now = Clock.Now().ToUnixTimeMilliseconds() / 1000.0;
        var lines = new List<string>();
        var newStamps = new Dictionary<string, Stamp>();
        var present = new HashSet<string>();

        foreach (var r in Records(store.Data, state.ShareDiary))
        {
            present.Add(r.Key);
            var h = Hash(r.Json);
            state.Stamps.TryGetValue(r.Key, out var old);
            if (old is not null && old.H == h && !old.Del) continue;
            var stamp = new Stamp { T = Math.Max(now, (old?.T ?? 0) + 0.001), D = state.DeviceId, H = h };
            newStamps[r.Key] = stamp;
            lines.Add(Line(r.Kind, r.Id, stamp, r.Json));
        }
        foreach (var (key, old) in state.Stamps)
        {
            if (old.Del || present.Contains(key)) continue;
            var parts = key.Split(':', 2);
            if (parts.Length != 2) continue;
            var stamp = new Stamp { T = Math.Max(now, old.T + 0.001), D = state.DeviceId, Del = true };
            newStamps[key] = stamp;
            lines.Add(Line(parts[0], parts[1], stamp, null));
        }
        if (lines.Count == 0) return 0;

        // Safety net, same rule as the Mac: more than 20 deletions AND more than half of known records waits for confirmation.
        var deletions = newStamps.Values.Count(s => s.Del);
        var known = state.Stamps.Values.Count(s => !s.Del);
        if (IsMassDeletion(deletions, known) && !allowMassDeleteOnce)
        {
            HeldDeletions = (deletions, known);
            LastError = $"Sync paused: this computer would delete {deletions} of {known} records on your other devices.";
            return 0;
        }
        allowMassDeleteOnce = false;
        HeldDeletions = null;

        try
        {
            AppendLines(Path.Combine(folder, state.DeviceId + ".jsonl"), lines);
        }
        catch (IOException e)
        {
            LastError = "Could not write to the sync folder: " + e.Message;
            return 0;
        }
        catch (UnauthorizedAccessException e)
        {
            LastError = "Could not write to the sync folder: " + e.Message;
            return 0;
        }
        foreach (var (k, v) in newStamps) state.Stamps[k] = v;
        SaveState();
        return lines.Count;
    }

    public static bool IsMassDeletion(int deletions, int known) => deletions > 20 && deletions * 2 > known;

    void AppendLines(string file, List<string> lines)
    {
        var sb = new StringBuilder();
        var exists = File.Exists(file) && new FileInfo(file).Length > 0;
        if (!exists)
        {
            var header = new JsonObject { ["app"] = "TimeCraft", ["d"] = state.DeviceId, ["hdr"] = FormatVersion, ["n"] = deviceName };
            sb.Append(TcJson.Canonical(header)).Append('\n');
        }
        else if (!EndsWithNewline(file))
        {
            sb.Append('\n'); // an interrupted earlier write left a partial line: start a fresh one
        }
        foreach (var l in lines) sb.Append(l).Append('\n');
        using var fs = new FileStream(file, FileMode.Append, FileAccess.Write, FileShare.Read);
        var bytes = new UTF8Encoding(false).GetBytes(sb.ToString());
        fs.Write(bytes);
        fs.Flush(flushToDisk: true);
    }

    static bool EndsWithNewline(string file)
    {
        using var fs = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
        if (fs.Length == 0) return true;
        fs.Seek(-1, SeekOrigin.End);
        return fs.ReadByte() == '\n';
    }

    // MARK: Pull

    /// <summary>Applies newer changes from other devices. When joining, returns how many local unsent changes lost.</summary>
    public int Pull(bool joining)
    {
        if (state.FolderPath is not { } folder) return 0;
        string[] names;
        try
        {
            names = Directory.GetFiles(folder, "*.jsonl").Select(Path.GetFileName).OfType<string>().ToArray();
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            LastError = "Could not read the sync folder: " + e.Message;
            return 0;
        }

        var previousStampsJson = JsonSerializer.Serialize(state, TcJson.Options);
        var data = DataStore.Decode(DataStore.Encode(store.Data)); // work on a copy
        var changed = false;
        var unsent = new HashSet<string>();
        if (joining)
            foreach (var r in Records(data, state.ShareDiary))
                if (!state.Stamps.TryGetValue(r.Key, out var s) || s.H != Hash(r.Json)) unsent.Add(r.Key);
        var overridden = new HashSet<string>();
        var teamIds = TeamSlices.TeamRecordIds(data);

        foreach (var name in names.OrderBy(n => n, StringComparer.Ordinal))
        {
            if (name == state.DeviceId + ".jsonl") continue;
            var device = name[..^".jsonl".Length];
            state.Offsets.TryGetValue(name, out var offset);
            var chunk = ReadCompleteLines(Path.Combine(folder, name), ref offset);
            if (chunk is null) continue;
            foreach (var raw in SplitLines(chunk))
            {
                if (ReadLine(raw) is not { } line) continue; // a damaged or foreign line is skipped, never fatal
                if (line.Header is { } deviceName)
                {
                    state.DeviceNames[device] = deviceName.Length > 0 ? deviceName : device;
                    continue;
                }
                var (kind, id, d, t, del, recObj) = (line.Kind!, line.Id!, line.Device!, line.T, line.Del, line.Rec);
                var key = kind + ":" + id;
                if (teamIds.Contains(id.ToLowerInvariant())) continue; // a team record is never changed by personal sync
                var incoming = new Stamp { T = t, D = d, Del = del };
                if (state.Stamps.TryGetValue(key, out var cur) && !incoming.IsNewerThan(cur)) continue;
                if (del)
                {
                    if (Remove(kind, id, data))
                    {
                        changed = true;
                        if (unsent.Contains(key)) overridden.Add(key);
                    }
                }
                else
                {
                    if (recObj is not { } rec) continue;
                    var before = unsent.Contains(key) ? Records(data, state.ShareDiary).FirstOrDefault(r => r.Key == key)?.Json : null;
                    var json = Put(kind, rec, data, state.ShareDiary);
                    if (json is null) continue;
                    incoming.H = Hash(json);
                    changed = true;
                    if (before is not null && Hash(before) != incoming.H) overridden.Add(key);
                }
                state.Stamps[key] = incoming;
            }
            state.Offsets[name] = offset;
        }

        if (changed)
        {
            var previousData = store.Data;
            try
            {
                store.Data = data;
                store.Save();
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidOperationException or JsonException)
            {
                store.Data = previousData;
                state = JsonSerializer.Deserialize<SyncState>(previousStampsJson, TcJson.Options)!;
                LastError = "Cannot apply remote changes: " + e.Message;
                return 0;
            }
        }
        SaveState();
        return overridden.Count;
    }

    /// <summary>Reads bytes after <paramref name="offset"/> up to the last newline. A shorter file is read again from the start.</summary>
    static byte[]? ReadCompleteLines(string path, ref long offset)
    {
        try
        {
            using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            var size = fs.Length;
            var from = size < offset ? 0 : offset;
            if (size <= from) { offset = from; return null; }
            fs.Seek(from, SeekOrigin.Begin);
            var buf = new byte[size - from];
            fs.ReadExactly(buf);
            var last = Array.LastIndexOf(buf, (byte)'\n');
            if (last < 0) { offset = from; return null; }
            offset = from + last + 1;
            return buf[..(last + 1)];
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            return null; // e.g. OneDrive still downloading: try again next round
        }
    }

    static IEnumerable<string> SplitLines(byte[] chunk)
    {
        var start = 0;
        for (var i = 0; i < chunk.Length; i++)
        {
            if (chunk[i] != (byte)'\n') continue;
            if (i > start) yield return Encoding.UTF8.GetString(chunk, start, i - start);
            start = i + 1;
        }
    }

    // MARK: Records

    public sealed record SyncRecord(string Kind, string Id, string Json)
    {
        public string Key => Kind + ":" + Id;
    }

    public static IEnumerable<SyncRecord> Records(AppData all, bool shareDiary)
    {
        // Team records travel through the team folder, never through personal sync.
        var d = TeamSlices.Personal(all);
        var teamTasks = TeamSlices.AllTeams(all).Tasks.Select(t => t.Id).ToHashSet();
        foreach (var c in d.Clients) yield return new("client", GuidText.Lower(c.Id), TcJson.Canonical(c));
        foreach (var p in d.Projects) yield return new("project", GuidText.Lower(p.Id), TcJson.Canonical(p));
        foreach (var t in d.Tasks) yield return new("task", GuidText.Lower(t.Id), TcJson.Canonical(t));
        foreach (var e in d.Entries) yield return new("entry", GuidText.Lower(e.Id), EntryJson(e, shareDiary));
        foreach (var f in d.FocusIntervals.Where(f => f.TaskId is not { } t || !teamTasks.Contains(t))) yield return new("focus", GuidText.Lower(f.Id), TcJson.Canonical(f));
    }

    public static string EntryJson(TimeEntry e, bool shareDiary)
    {
        var node = JsonSerializer.SerializeToNode(e, TcJson.Options)!.AsObject();
        if (!shareDiary)
        {
            node.Remove("diary");
            node.Remove("rating");
        }
        return TcJson.Canonical(node);
    }

    /// <summary>One parsed line of a device's jsonl file.</summary>
    public sealed record SyncLine(string? Header, string? Kind, string? Id, string? Device, double T, bool Del, JsonObject? Rec);

    /// <summary>
    /// Parses and checks one jsonl line: repeated keys, wrong types, unknown kinds and records that fail
    /// <see cref="DataSchema"/> all give null, so one bad line can neither crash sync nor reach data.json.
    /// </summary>
    public static SyncLine? ReadLine(string raw)
    {
        try
        {
            using var doc = JsonDocument.Parse(raw.TrimStart('\uFEFF'), DataSchema.DocumentOptions);
            var o = doc.RootElement;
            if (o.ValueKind != JsonValueKind.Object) return null;
            if (o.TryGetProperty("hdr", out _))
                return new SyncLine(Text(o, "n", out var name) ? name : "", null, null, null, 0, false, null);
            if (!Text(o, "k", out var kind) || !Text(o, "id", out var id) || !Text(o, "d", out var device)) return null;
            if (!o.TryGetProperty("t", out var tv) || tv.ValueKind != JsonValueKind.Number || !tv.TryGetDouble(out var t) || !double.IsFinite(t)) return null;
            if (DataSchema.FieldsForSyncKind(kind) is not { } fields || !Guid.TryParseExact(id, "D", out var gid)) return null;
            var del = o.TryGetProperty("del", out var dv) && dv.ValueKind == JsonValueKind.True;
            JsonObject? rec = null;
            if (!del)
            {
                if (!o.TryGetProperty("rec", out var r) || DataSchema.RecordProblem(r, fields) is not null) return null;
                if (Guid.ParseExact(r.GetProperty("id").GetString()!, "D") != gid) return null;
                rec = JsonObject.Create(r.Clone());
            }
            return new SyncLine(null, kind, id, device, t, del, rec);
        }
        catch (Exception e) when (e is JsonException or ArgumentException or InvalidOperationException or FormatException)
        {
            return null;
        }

        static bool Text(JsonElement o, string key, out string value)
        {
            value = o.TryGetProperty(key, out var v) && v.ValueKind == JsonValueKind.String ? v.GetString()! : "";
            return value.Length > 0;
        }
    }

    /// <summary>Inserts or replaces a record from another device. Returns it re-encoded as this app encodes it, or null if unreadable.</summary>
    public static string? Put(string kind, JsonObject rec, AppData d, bool shareDiary)
    {
        try
        {
            if (DataSchema.FieldsForSyncKind(kind) is not { } fields || DataSchema.RecordProblem(JsonSerializer.SerializeToElement(rec), fields) is not null)
                return null;
            switch (kind)
            {
                case "client": return Upsert(rec.Deserialize<Client>(DataStore.StrictOptions), d.Clients);
                case "project": return Upsert(rec.Deserialize<Project>(DataStore.StrictOptions), d.Projects);
                case "task": return Upsert(rec.Deserialize<TaskItem>(DataStore.StrictOptions), d.Tasks);
                case "focus":
                    var interval = rec.Deserialize<FocusInterval>(DataStore.StrictOptions);
                    interval?.FillDefaults();
                    return Upsert(interval, d.FocusIntervals);
                case "entry":
                    var entry = rec.Deserialize<TimeEntry>(DataStore.StrictOptions);
                    if (entry is null) return null;
                    ModelCheck.NoNulls(entry);
                    var index = d.Entries.FindIndex(x => x.Id == entry.Id);
                    if (!shareDiary || !rec.ContainsKey("diary"))
                    {
                        // A missing diary key means: keep this device's diary and rating.
                        entry.Diary = index >= 0 ? d.Entries[index].Diary : "";
                        entry.Rating = index >= 0 ? d.Entries[index].Rating : null;
                    }
                    if (index >= 0) d.Entries[index] = entry; else d.Entries.Add(entry);
                    return EntryJson(entry, shareDiary);
                default: return null;
            }
        }
        catch (Exception e) when (e is JsonException or FormatException or InvalidOperationException or ArgumentException or InvalidDataException)
        {
            return null;
        }
    }

    static string? Upsert<T>(T? item, List<T> list) where T : Record
    {
        if (item is null) return null;
        ModelCheck.NoNulls(item);
        var i = list.FindIndex(x => x.Id == item.Id);
        if (i >= 0) list[i] = item; else list.Add(item);
        return TcJson.Canonical(item);
    }

    static bool Remove(string kind, string id, AppData d)
    {
        if (!Guid.TryParse(id, out var g)) return false;
        return kind switch
        {
            "client" => d.Clients.RemoveAll(x => x.Id == g) > 0,
            "project" => d.Projects.RemoveAll(x => x.Id == g) > 0,
            "task" => d.Tasks.RemoveAll(x => x.Id == g) > 0,
            "entry" => d.Entries.RemoveAll(x => x.Id == g) > 0,
            "focus" => d.FocusIntervals.RemoveAll(x => x.Id == g) > 0,
            _ => false,
        };
    }

    public static string Hash(string json) =>
        Convert.ToHexStringLower(SHA256.HashData(Encoding.UTF8.GetBytes(json)).AsSpan(0, 12));

    public static string Line(string kind, string id, Stamp stamp, string? json)
    {
        var s = $"{{\"d\":\"{stamp.D}\",\"id\":\"{id}\",\"k\":\"{kind}\",\"t\":{TcJson.FormatStamp(stamp.T)}";
        s += json is not null ? ",\"rec\":" + json : ",\"del\":true";
        return s + "}";
    }
}
