using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;

namespace TimeCraft.Core;

/// <summary>Splitting the data into personal records and team records (same rules as the Mac's Store).</summary>
public static class TeamSlices
{
    /// <summary>What data.json and the personal sync folder hold: everything except team records.</summary>
    public static AppData Personal(AppData d)
    {
        var teamProjects = d.Projects.Where(p => p.TeamId is not null).Select(p => p.Id).ToHashSet();
        var teamTasks = d.Tasks.Where(t => teamProjects.Contains(t.ProjectId)).Select(t => t.Id).ToHashSet();
        return new AppData
        {
            Version = d.Version,
            Clients = d.Clients.Where(c => c.TeamId is null).ToList(),
            Projects = d.Projects.Where(p => p.TeamId is null).ToList(),
            Tasks = d.Tasks.Where(t => !teamProjects.Contains(t.ProjectId)).ToList(),
            Entries = d.Entries.Where(e => !teamTasks.Contains(e.TaskId)).ToList(),
            Settings = d.Settings,
            LastTaskId = d.LastTaskId,
            FocusIntervals = d.FocusIntervals,
            Extra = d.Extra,
        };
    }

    public static AppData Team(AppData d, Guid team)
    {
        var t = new AppData
        {
            Clients = d.Clients.Where(c => c.TeamId == team).ToList(),
            Projects = d.Projects.Where(p => p.TeamId == team).ToList(),
        };
        var pids = t.Projects.Select(p => p.Id).ToHashSet();
        t.Tasks = d.Tasks.Where(x => pids.Contains(x.ProjectId)).ToList();
        var tids = t.Tasks.Select(x => x.Id).ToHashSet();
        t.Entries = d.Entries.Where(e => tids.Contains(e.TaskId)).ToList();
        return t;
    }

    public static AppData AllTeams(AppData d)
    {
        var t = new AppData
        {
            Clients = d.Clients.Where(c => c.TeamId is not null).ToList(),
            Projects = d.Projects.Where(p => p.TeamId is not null).ToList(),
        };
        var pids = t.Projects.Select(p => p.Id).ToHashSet();
        t.Tasks = d.Tasks.Where(x => pids.Contains(x.ProjectId)).ToList();
        var tids = t.Tasks.Select(x => x.Id).ToHashSet();
        t.Entries = d.Entries.Where(e => tids.Contains(e.TaskId)).ToList();
        return t;
    }

    /// <summary>Adds records whose ids are not there yet.</summary>
    public static void Merge(AppData slice, AppData into)
    {
        static void Add<T>(List<T> items, List<T> list) where T : Record
        {
            var have = list.Select(x => x.Id).ToHashSet();
            list.AddRange(items.Where(x => !have.Contains(x.Id)));
        }
        Add(slice.Clients, into.Clients);
        Add(slice.Projects, into.Projects);
        Add(slice.Tasks, into.Tasks);
        Add(slice.Entries, into.Entries);
    }

    public static HashSet<string> TeamRecordIds(AppData d)
    {
        var t = AllTeams(d);
        return t.Clients.Select(x => x.Id).Concat(t.Projects.Select(x => x.Id)).Concat(t.Tasks.Select(x => x.Id))
            .Concat(t.Entries.Select(x => x.Id)).Select(GuidText.Lower).ToHashSet();
    }

    public static Guid? TeamOfTask(AppData d, Guid taskId)
    {
        var t = d.Tasks.FirstOrDefault(x => x.Id == taskId);
        return t is null ? null : d.Projects.FirstOrDefault(p => p.Id == t.ProjectId)?.TeamId;
    }

    public static string TeamsFolder(string appFolder) => Path.Combine(appFolder, "teams");

    /// <summary>Team records kept on this computer (with the private diary), merged into the data at launch.</summary>
    public static void LoadLocal(string appFolder, AppData into)
    {
        var root = TeamsFolder(appFolder);
        if (!Directory.Exists(root)) return;
        foreach (var dir in Directory.GetDirectories(root))
        {
            var mine = Path.Combine(dir, "mine.json");
            if (!File.Exists(Path.Combine(dir, "space.json")) || !File.Exists(mine)) continue;
            try
            {
                var slice = ReadSlice(File.ReadAllBytes(mine), dir) ?? throw new InvalidDataException("The team copy is damaged.");
                Merge(slice, into);
            }
            catch (Exception e) when (e is JsonException or InvalidDataException or IOException or FormatException or ArgumentException or InvalidOperationException or UnauthorizedAccessException)
            {
                // Unreadable: keep it for the person, and make this team rebuild from its folder
                // instead of reading the missing records as deletions.
                try { File.Move(mine, mine + ".unreadable-" + DateTimeOffset.UtcNow.ToUnixTimeSeconds()); } catch (Exception m) when (m is IOException or UnauthorizedAccessException) { }
                try { File.WriteAllBytes(Path.Combine(dir, TeamSpace.RecoverMarker), []); } catch (Exception m) when (m is IOException or UnauthorizedAccessException) { }
            }
        }
    }

    /// <summary>A copy that decodes can still be damaged (for example <c>{}</c>): its lists are missing, or it holds no
    /// records of a kind this computer had synced before. Reading it would turn every missing record into a deletion.</summary>
    /// <summary>Written next to mine.json by 855c7be only; read for those copies, never written now.</summary>
    public const string ChecksumFile = "mine.json.sha256";
    /// <summary>mine.json holds its records and their checksum in one file, written in one atomic step:
    /// <c>{"format": 2, "payload": "&lt;the records as JSON text&gt;", "sha256": "&lt;hex of payload bytes&gt;"}</c>.
    /// A crash leaves either the last complete copy or the new one, never a mismatched pair.</summary>
    public const int SliceFormat = 2;

    static string Hex(byte[] b) => Convert.ToHexStringLower(SHA256.HashData(b));

    public static byte[] EncodeSlice(AppData slice)
    {
        var payload = DataStore.Encode(slice);
        var o = new JsonObject { ["format"] = SliceFormat, ["payload"] = Encoding.UTF8.GetString(payload), ["sha256"] = Hex(payload) };
        return Encoding.UTF8.GetBytes(o.ToJsonString());
    }

    /// <summary>The records in a copy, or null when it is damaged (and must be rebuilt from the team folder).</summary>
    public static AppData? ReadSlice(byte[] raw, string dir)
    {
        JsonObject? o;
        try { o = JsonNode.Parse(raw) as JsonObject; } catch (JsonException) { return null; }
        if (o is null) return null;
        if (o["format"] is not null)
        {
            // Written by TimeCraft and unchanged since: trust it, even when the person deleted everything in it.
            if (TeamJson.Num(o, "format") != SliceFormat || TeamJson.Str(o, "payload") is not { } text || TeamJson.Str(o, "sha256") is not { } sum) return null;
            var payload = Encoding.UTF8.GetBytes(text);
            if (Hex(payload) != sum) return null;
            try
            {
                if (JsonNode.Parse(payload) is not JsonObject inner || new[] { "projects", "tasks", "entries" }.Any(k => inner[k] is not JsonArray)) return null;
                return DataStore.Decode(payload);
            }
            catch (Exception e) when (e is JsonException or InvalidDataException or FormatException or ArgumentException or InvalidOperationException) { return null; }
        }
        // Older copies: plain records.
        try
        {
            var slice = DataStore.Decode(raw);
            return SliceLooksDamaged(raw, slice, dir) ? null : slice;
        }
        catch (Exception e) when (e is JsonException or InvalidDataException or FormatException or ArgumentException or InvalidOperationException) { return null; }
    }

    public static bool SliceLooksDamaged(byte[] raw, AppData slice, string dir)
    {
        try
        {
            if (JsonNode.Parse(raw) is not JsonObject o || new[] { "projects", "tasks", "entries" }.Any(k => o[k] is not JsonArray)) return true;
            // Written by TimeCraft and unchanged since: trust it, even when the person deleted everything in it.
            var sumPath = Path.Combine(dir, ChecksumFile);
            if (File.Exists(sumPath)) return File.ReadAllText(sumPath).Trim() != Convert.ToHexStringLower(SHA256.HashData(raw));
            // Older copies have no checksum: fall back to looking for records this computer had synced before.
            var basePath = Path.Combine(dir, "space.json");
            var keys = File.Exists(basePath) && JsonNode.Parse(File.ReadAllBytes(basePath)) is JsonObject sp && sp["base"] is JsonObject b
                ? b.Select(kv => kv.Key).ToList() : [];
            bool Had(string kind) => keys.Any(k => k.StartsWith(kind + ":", StringComparison.Ordinal));
            Guid? team = Guid.TryParse(Path.GetFileName(dir), out var g) ? g : null;
            if (Had("project") && !slice.Projects.Any(p => p.TeamId == team)) return true;
            if (Had("task") && slice.Tasks.Count == 0) return true;
            if (Had("entry") && slice.Entries.Count == 0) return true;
            return false;
        }
        catch (Exception e) when (e is JsonException or IOException or UnauthorizedAccessException) { return true; }
    }

    /// <param name="force">Write this team's copy even when it holds nothing (after rebuilding it).</param>
    public static void SaveLocal(string appFolder, AppData d, Guid? force = null)
    {
        var root = TeamsFolder(appFolder);
        if (!Directory.Exists(root)) return;
        var teams = d.Projects.Select(p => p.TeamId).Concat(d.Clients.Select(c => c.TeamId)).OfType<Guid>().ToHashSet();
        foreach (var dir in Directory.GetDirectories(root))
        {
            if (!Guid.TryParse(Path.GetFileName(dir), out var team) || !File.Exists(Path.Combine(dir, "space.json"))) continue;
            var mine = Path.Combine(dir, "mine.json");
            // A team waiting to be rebuilt keeps no copy until it is rebuilt (an empty one would hide the problem).
            if (team != force && File.Exists(Path.Combine(dir, TeamSpace.RecoverMarker))) continue;
            if (team != force && !teams.Contains(team) && !File.Exists(mine)) continue;
            // Records and checksum in one atomic write: at launch the checksum tells a real edit (even one
            // that leaves the copy empty) from a damaged file.
            AtomicFile.Write(mine, EncodeSlice(Team(d, team)));
            try { File.Delete(Path.Combine(dir, ChecksumFile)); } catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        }
    }
}

/// <summary>Reads a whole team folder (joining, tests, the Mac's fixtures).</summary>
public static class TeamFolder
{
    public const string Name = "TimeCraft Team";

    public static string For(string picked)
    {
        if (Path.GetFileName(Path.TrimEndingDirectorySeparator(picked)) == Name) return picked;
        if (File.Exists(Path.Combine(picked, "team.json"))) return picked;
        return Path.Combine(picked, Name);
    }

    public static TeamGenesis? Genesis(string folder)
    {
        try { return TeamGenesis.Parse(File.ReadAllText(Path.Combine(folder, "team.json"), Encoding.UTF8)); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return null; }
    }

    public sealed record Result(TeamGenesis Genesis, List<TeamLine> Lines, int Bad);

    public static Result? Read(string folder)
    {
        if (Genesis(folder) is not { } g) return null;
        var lines = new List<TeamLine>();
        var bad = 0;
        var log = Path.Combine(folder, "log");
        if (Directory.Exists(log))
            foreach (var file in Directory.GetFiles(log, "*.jsonl").OrderBy(f => f, StringComparer.Ordinal))
            {
                var device = Path.GetFileName(file)[..^6].ToLowerInvariant();
                string? key = null;
                var seq = 0;
                foreach (var raw in File.ReadAllText(file, Encoding.UTF8).Split('\n'))
                {
                    var line = raw.TrimStart('﻿').TrimEnd('\r');
                    if (line.Length == 0) continue;
                    if (TeamCrypto.Open(line) is not { } env) { bad++; continue; }
                    if (key is null)
                    {
                        if (!ValidHeader(env, device, out key)) { bad++; break; }
                        continue;
                    }
                    if (!TeamCrypto.Verify(env.Payload, env.Sig, key)) { bad++; continue; }
                    seq++;
                    if (TeamLine.From(env.Fields, device, key, seq) is { } l) lines.Add(l); else { bad++; seq--; }
                }
            }
        return new Result(g, lines, bad);
    }

    internal static bool ValidHeader((string Payload, JsonObject Fields, string Sig) env, string device, out string? key)
    {
        key = TeamJson.Str(env.Fields, "key");
        var ok = TeamJson.Str(env.Fields, "hdr") == "team1" && TeamJson.Str(env.Fields, "d")?.ToLowerInvariant() == device
                 && key is not null && TeamCrypto.Verify(env.Payload, env.Sig, key);
        if (!ok) key = null;
        return ok;
    }

    /// <summary>The summary both apps compute the same way; shared fixtures compare it.</summary>
    public static JsonObject Summary(TeamState s, int bad)
    {
        static JsonNode? Iso(DateTimeOffset? d) => d is { } x ? JsonValue.Create(TcJson.FormatDate(x)) : null;
        static JsonNode? G(Guid? g) => g is { } x ? JsonValue.Create(GuidText.Lower(x)) : null;
        var members = new JsonObject();
        foreach (var m in s.Members.Values)
            members[GuidText.Lower(m.Id)] = new JsonObject { ["level"] = TeamLevels.Raw(m.Level), ["name"] = m.Name, ["removed"] = m.RemovedAt is not null };
        var devices = new JsonObject();
        foreach (var d in s.Devices.Values) devices[d.Id] = new JsonObject { ["member"] = G(d.MemberId), ["revoked"] = d.RevokedAt is not null };
        var projects = new JsonObject();
        foreach (var p in s.Projects.Values) projects[GuidText.Lower(p.Id)] = p.Name;
        var tasks = new JsonObject();
        foreach (var t in s.Tasks.Values) tasks[GuidText.Lower(t.Id)] = t.Name;
        var assigns = new JsonObject();
        foreach (var (k, a) in s.Assigns) assigns[k] = new JsonObject { ["access"] = TeamLevels.Raw(a.Access), ["role"] = G(a.RoleId) };
        var entries = new JsonObject();
        foreach (var (k, e) in s.Entries)
            entries[k] = new JsonObject { ["end"] = Iso(e.End), ["note"] = e.Note, ["role"] = G(e.RoleId), ["start"] = Iso(e.Start) };
        return new JsonObject
        {
            ["assigns"] = assigns, ["bad"] = bad, ["devices"] = devices, ["entries"] = entries, ["members"] = members,
            ["projects"] = projects, ["rejected"] = s.Rejected.Count,
            ["settings"] = new JsonObject
            {
                ["lockDays"] = s.Settings.LockDays, ["membersSeeAll"] = s.Settings.MembersSeeAll, ["name"] = s.Settings.Name,
                ["notesVisible"] = s.Settings.NotesVisible,
            },
            ["tasks"] = tasks, ["team"] = GuidText.Lower(s.Genesis.TeamId),
        };
    }
}

/// <summary>Protects the device's private key at rest (DPAPI in the Windows app; none in tests).</summary>
public interface IKeyProtector
{
    byte[] Protect(byte[] data);
    byte[] Unprotect(byte[] data);
}

public sealed class NoKeyProtection : IKeyProtector
{
    public byte[] Protect(byte[] data) => data;
    public byte[] Unprotect(byte[] data) => data;
}

/// <summary>A join request in join/&lt;deviceID&gt;.json, signed by the requesting device.</summary>
public sealed record TeamJoinRequest(string Device, string Name, string DeviceName, string Key, Guid? Member, string? Proof, double T)
{
    public string Code => TeamCrypto.ShortCode(Key);

    public static TeamJoinRequest? Parse(string text, Guid team)
    {
        var first = text.Split('\n')[0].TrimStart('﻿').TrimEnd('\r');
        if (TeamCrypto.Open(first) is not { } env) return null;
        var f = env.Fields;
        if (TeamJson.Num(f, "join") != 1 || TeamJson.Str(f, "team")?.ToLowerInvariant() != GuidText.Lower(team)) return null;
        if (TeamJson.Str(f, "d") is not { } d || TeamJson.Str(f, "key") is not { } key || !TeamCrypto.Verify(env.Payload, env.Sig, key)) return null;
        return new TeamJoinRequest(d.ToLowerInvariant(), TeamJson.Str(f, "name") ?? "?", TeamJson.Str(f, "deviceName") ?? "", key,
                                   TeamJson.Guid(f, "member", out var m) ? m : null, TeamJson.Str(f, "proof"), TeamJson.Num(f, "t") ?? 0);
    }
}

/// <summary>
/// One team this computer belongs to (or asked to join). Same protocol as the Mac's TeamSpace:
/// signs and appends to log/&lt;deviceID&gt;.jsonl, mirrors every verified line locally, folds, and
/// brings the team records in <see cref="DataStore.Data"/> in line with the result.
/// </summary>
public sealed class TeamSpace
{
    public sealed class Local
    {
        [JsonPropertyName("teamID")] public Guid TeamId { get; set; }
        [JsonPropertyName("folderPath")] public string FolderPath { get; set; } = "";
        [JsonPropertyName("deviceID")] public string DeviceId { get; set; } = "";
        [JsonPropertyName("machineID")] public string MachineId { get; set; } = "";
        [JsonPropertyName("deviceName")] public string DeviceName { get; set; } = "";
        [JsonPropertyName("myName")] public string MyName { get; set; } = "";
        [JsonPropertyName("claimedMember")] public Guid? ClaimedMember { get; set; }
        [JsonPropertyName("offsets")] public Dictionary<string, long> Offsets { get; set; } = [];
        [JsonPropertyName("tails")] public Dictionary<string, string> Tails { get; set; } = [];
        [JsonPropertyName("headerKeys")] public Dictionary<string, string> HeaderKeys { get; set; } = [];
        [JsonPropertyName("tampered")] public Dictionary<string, string> Tampered { get; set; } = [];
        [JsonPropertyName("badLines")] public Dictionary<string, int> BadLines { get; set; } = [];
        [JsonPropertyName("base")] public Dictionary<string, string> Base { get; set; } = [];
        [JsonPropertyName("lastT")] public double LastT { get; set; }
        [JsonPropertyName("lastSync")] public DateTimeOffset? LastSync { get; set; }
        /// <summary>Shared work already turned into this person's entry (lowercase ids).</summary>
        [JsonPropertyName("sharedDone")] public List<string>? SharedDone { get; set; }
    }

    readonly DataStore store;
    readonly IKeyProtector protector;
    readonly ECDsa key;
    readonly List<TeamLine> lines = [];
    TeamGenesis? genesis;
    bool allowMassDeleteOnce;

    public Guid Id { get; }
    public string Dir { get; }
    public Local State { get; private set; }
    public TeamState? Team { get; private set; }
    public Guid? Me { get; private set; }
    public List<TeamJoinRequest> Requests { get; private set; } = [];
    public string? LastError { get; set; }
    public int? HeldDeletions { get; private set; }

    public string Name => Team?.Settings.Name ?? genesis?.Name ?? "Team";
    public string FolderPath => State.FolderPath;
    public string MyKey => TeamCrypto.PublicKeyString(key);
    public string MyCode => TeamCrypto.ShortCode(MyKey);
    public TeamLevel? MyLevel => Team?.Level(Me);
    public bool IsAdmin => Team?.IsAdmin(Me) ?? false;
    /// <summary>Changes the last sync had to undo because this person may not make them.</summary>
    public int LastReverted { get; private set; }
    /// <summary>The last sync could not write this computer's changes to the team folder.</summary>
    public bool LastPushFailed { get; private set; }

    public const string RecoverMarker = "recover";
    /// <summary>
    /// This computer's copy of the team's records (mine.json) was unreadable, or is gone although it had
    /// synced records before. Until it is rebuilt from the team folder nothing here is trusted:
    /// no changes and no deletions are sent.
    /// </summary>
    public bool NeedsRecovery =>
        File.Exists(Path.Combine(Dir, RecoverMarker)) || (State.Base.Count > 0 && !File.Exists(Path.Combine(Dir, "mine.json")));
    /// <summary>Renaming, archiving or deleting the team's projects: owners and admins.</summary>
    public bool CanChangeProjects => IsAdmin;
    /// <summary>Adding or changing tasks: owners, admins and the project's managers.</summary>
    public bool CanChangeTasks(Guid projectId) => Team?.Access(Me, projectId) == ProjectAccess.Manager;
    /// <summary>Adding tasks: managers, and contributors when the team allows it.</summary>
    public bool CanAddTasks(Guid projectId) =>
        CanChangeTasks(projectId) || (Team is { } t && t.Settings.ContributorsAddTasks && t.Access(Me, projectId)?.CanLog() == true);
    /// <summary>Shared work others logged for this person since the notice was last cleared.</summary>
    public List<TeamSharedWork> SharedAdded { get; } = [];
    public bool WasRefused => Team is { } t && t.Devices.TryGetValue(State.DeviceId, out var d) && d.RevokedAt is not null;
    public IEnumerable<TeamJoinRequest> OpenRequests =>
        Requests.Where(r => r.Device != State.DeviceId && !(Team?.Devices.ContainsKey(r.Device) ?? false));

    TeamSpace(DataStore store, IKeyProtector protector, string dir, Local local, ECDsa key)
    {
        this.store = store;
        this.protector = protector;
        this.key = key;
        Dir = dir;
        State = local;
        Id = local.TeamId;
        genesis = TeamFolder.Genesis(dir);
        LoadMirror();
        Refold();
    }

    public static TeamSpace? Open(DataStore store, IKeyProtector protector, string dir, string machineId)
    {
        try
        {
            var local = JsonSerializer.Deserialize<Local>(File.ReadAllBytes(Path.Combine(dir, "space.json")), TcJson.Options);
            if (local is null || (local.MachineId.Length > 0 && local.MachineId != machineId)) return null;
            var raw = protector.Unprotect(File.ReadAllBytes(Path.Combine(dir, "device.key")));
            var k = ECDsa.Create();
            k.ImportECPrivateKey(raw, out _);
            local.MachineId = machineId;
            return new TeamSpace(store, protector, dir, local, k);
        }
        catch (Exception e) when (e is IOException or JsonException or CryptographicException or UnauthorizedAccessException) { return null; }
    }

    static string PrepareDir(string appFolder, Guid team)
    {
        var d = Path.Combine(TeamSlices.TeamsFolder(appFolder), GuidText.Lower(team));
        if (File.Exists(Path.Combine(d, "space.json"))) throw new InvalidOperationException("This computer is already in that team.");
        Directory.CreateDirectory(Path.Combine(d, "mirror"));
        return d;
    }

    static void SaveKey(ECDsa key, IKeyProtector protector, string dir) =>
        AtomicFile.Write(Path.Combine(dir, "device.key"), protector.Protect(key.ExportECPrivateKey()));

    static double Now() => Math.Round(Clock.Now().ToUnixTimeMilliseconds() / 1000.0, 3);

    public static TeamSpace Create(DataStore store, IKeyProtector protector, string name, string myName, string picked, string deviceName, string machineId)
    {
        var folder = TeamFolder.For(picked);
        if (File.Exists(Path.Combine(folder, "team.json"))) throw new InvalidOperationException("That folder already holds a team. Use Join instead.");
        Directory.CreateDirectory(Path.Combine(folder, "log"));
        Directory.CreateDirectory(Path.Combine(folder, "join"));
        var key = TeamCrypto.NewKey();
        var device = Guid.NewGuid().ToString("D");
        var g = new TeamGenesis(Guid.NewGuid(), name, Guid.NewGuid(), myName, device, deviceName, TeamCrypto.PublicKeyString(key), Now());
        var text = g.Encode(key) + "\n";
        var dir = PrepareDir(store.Folder, g.TeamId);
        using (var fs = new FileStream(Path.Combine(folder, "team.json"), FileMode.CreateNew, FileAccess.Write)) fs.Write(Encoding.UTF8.GetBytes(text));
        AtomicFile.Write(Path.Combine(dir, "team.json"), Encoding.UTF8.GetBytes(text));
        SaveKey(key, protector, dir);
        var local = new Local { TeamId = g.TeamId, FolderPath = folder, DeviceId = device, MachineId = machineId, DeviceName = deviceName, MyName = myName };
        AtomicFile.Write(Path.Combine(dir, "space.json"), JsonSerializer.SerializeToUtf8Bytes(local, TcJson.Options));
        return new TeamSpace(store, protector, dir, local, key);
    }

    public static (TeamGenesis Genesis, List<TeamMember> Members)? Preview(string picked)
    {
        if (TeamFolder.Read(TeamFolder.For(picked)) is not { } r) return null;
        var s = TeamFold.Fold(r.Genesis, r.Lines);
        return (r.Genesis, s.Members.Values.Where(m => m.RemovedAt is null).OrderBy(m => m.Name, StringComparer.CurrentCulture).ToList());
    }

    public static TeamSpace Join(DataStore store, IKeyProtector protector, string picked, string myName, Guid? existing, string deviceName, string machineId)
    {
        var folder = TeamFolder.For(picked);
        var g = TeamFolder.Genesis(folder) ?? throw new InvalidOperationException("No readable team in that folder. Pick the shared folder that holds team.json, once it has downloaded.");
        var dir = PrepareDir(store.Folder, g.TeamId);
        File.Copy(Path.Combine(folder, "team.json"), Path.Combine(dir, "team.json"), overwrite: true);
        var key = TeamCrypto.NewKey();
        var device = Guid.NewGuid().ToString("D");
        SaveKey(key, protector, dir);
        var f = new JsonObject
        {
            ["app"] = "TimeCraft", ["d"] = device, ["deviceName"] = deviceName, ["join"] = 1, ["key"] = TeamCrypto.PublicKeyString(key),
            ["name"] = myName, ["t"] = Now(), ["team"] = GuidText.Lower(g.TeamId),
        };
        if (existing is { } m)
        {
            f["member"] = GuidText.Lower(m);
            f["proof"] = TeamCrypto.Sign(TeamDevice.ProofText(g.TeamId, m, device), key);
        }
        var joinDir = Path.Combine(folder, "join");
        Directory.CreateDirectory(joinDir);
        AtomicFile.Write(Path.Combine(joinDir, device + ".json"), Encoding.UTF8.GetBytes(TeamCrypto.Envelope(TeamCrypto.Payload(f), key) + "\n"));
        var local = new Local
        {
            TeamId = g.TeamId, FolderPath = folder, DeviceId = device, MachineId = machineId, DeviceName = deviceName, MyName = myName, ClaimedMember = existing,
        };
        AtomicFile.Write(Path.Combine(dir, "space.json"), JsonSerializer.SerializeToUtf8Bytes(local, TcJson.Options));
        return new TeamSpace(store, protector, dir, local, key);
    }

    void SaveLocal()
    {
        try { AtomicFile.Write(Path.Combine(Dir, "space.json"), JsonSerializer.SerializeToUtf8Bytes(State, TcJson.Options)); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { LastError = "Could not save team state: " + e.Message; }
    }

    void LoadMirror()
    {
        lines.Clear();
        var mirror = Path.Combine(Dir, "mirror");
        if (!Directory.Exists(mirror)) return;
        foreach (var file in Directory.GetFiles(mirror, "*.jsonl").OrderBy(f => f, StringComparer.Ordinal))
        {
            var name = Path.GetFileName(file);
            if (!State.HeaderKeys.TryGetValue(name, out var k)) continue;
            var device = name[..^6].ToLowerInvariant();
            var seq = 0;
            foreach (var raw in File.ReadAllText(file, Encoding.UTF8).Split('\n'))
            {
                if (raw.Length == 0) continue;
                seq++;
                if (TeamCrypto.Open(raw) is { } env && TeamLine.From(env.Fields, device, k, seq) is { } l) lines.Add(l);
            }
        }
    }

    void Refold()
    {
        if (genesis is null) return;
        Team = TeamFold.Fold(genesis, lines);
        Me = Team.Devices.TryGetValue(State.DeviceId, out var dev) && dev.Key == MyKey && dev.RevokedAt is null && dev.MemberId is { } m
             && Team.Members.TryGetValue(m, out var member) && member.RemovedAt is null ? m : null;
    }

    // MARK: Writing

    public sealed record Change(string Kind, string Id, JsonObject? Rec);

    public bool Write(IReadOnlyList<Change> changes)
    {
        if (changes.Count == 0) return true;
        var sb = new StringBuilder();
        var file = Path.Combine(State.FolderPath, "log", State.DeviceId + ".jsonl");
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(file)!);
            if (!File.Exists(file) || new FileInfo(file).Length == 0)
            {
                var h = new JsonObject
                {
                    ["app"] = "TimeCraft", ["d"] = State.DeviceId, ["hdr"] = "team1", ["key"] = MyKey, ["n"] = State.DeviceName, ["team"] = GuidText.Lower(Id),
                };
                sb.Append(TeamCrypto.Envelope(TeamCrypto.Payload(h), key)).Append('\n');
            }
            else if (!EndsWithNewline(file)) sb.Append('\n');
            foreach (var c in changes)
            {
                State.LastT = Math.Round(Math.Max(Now(), State.LastT + 0.001), 3);
                var f = new JsonObject { ["d"] = State.DeviceId, ["id"] = c.Id, ["k"] = c.Kind, ["t"] = State.LastT };
                if (Me is { } m) f["m"] = GuidText.Lower(m);
                if (c.Rec is not null) f["rec"] = c.Rec.DeepClone(); else f["del"] = true;
                sb.Append(TeamCrypto.Envelope(TeamCrypto.Payload(f), key)).Append('\n');
            }
            using var fs = new FileStream(file, FileMode.Append, FileAccess.Write, FileShare.Read);
            fs.Write(new UTF8Encoding(false).GetBytes(sb.ToString()));
            fs.Flush(flushToDisk: true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            LastError = "Could not write to the team folder: " + e.Message;
            return false;
        }
        SaveLocal();
        return true;
    }

    static bool EndsWithNewline(string file)
    {
        using var fs = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
        if (fs.Length == 0) return true;
        fs.Seek(-1, SeekOrigin.End);
        return fs.ReadByte() == '\n';
    }

    // MARK: Reading

    bool Pull()
    {
        var logDir = Path.Combine(State.FolderPath, "log");
        string[] files;
        try { files = Directory.GetFiles(logDir, "*.jsonl"); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { LastError = "Could not read the team folder: " + e.Message; return false; }
        var mirror = Path.Combine(Dir, "mirror");
        Directory.CreateDirectory(mirror);
        foreach (var path in files.OrderBy(f => f, StringComparer.Ordinal))
        {
            var name = Path.GetFileName(path);
            if (State.Tampered.ContainsKey(name)) continue;
            var device = name[..^6].ToLowerInvariant();
            if (!Guid.TryParse(device, out _)) continue;
            State.Offsets.TryGetValue(name, out var offset);
            State.Tails.TryGetValue(name, out var tail);
            byte[]? chunk = null;
            string? problem = null;
            try
            {
                using var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
                var size = fs.Length;
                if (size < offset) problem = "got shorter";
                else
                {
                    if (offset > 0 && tail is not null)
                    {
                        var n = (int)Math.Min(64, offset);
                        fs.Seek(offset - n, SeekOrigin.Begin);
                        var before = new byte[n];
                        fs.ReadExactly(before);
                        if (Convert.ToBase64String(before) != tail) problem = "was rewritten";
                    }
                    if (problem is null && size > offset)
                    {
                        fs.Seek(offset, SeekOrigin.Begin);
                        var bytes = new byte[size - offset];
                        fs.ReadExactly(bytes);
                        var nl = Array.LastIndexOf(bytes, (byte)'\n');
                        if (nl >= 0) chunk = bytes[..(nl + 1)];
                    }
                }
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException) { continue; }
            if (problem is not null)
            {
                State.Tampered[name] = $"The log of {DeviceLabel(device)} {problem}. TimeCraft keeps what it already read and ignores this file.";
                continue;
            }
            if (chunk is null || chunk.Length == 0) continue;
            State.HeaderKeys.TryGetValue(name, out var k);
            var accepted = new StringBuilder();
            var seq = lines.Where(l => l.Device == device).Select(l => l.Seq).DefaultIfEmpty(0).Max();
            var bad = 0;
            foreach (var raw0 in Encoding.UTF8.GetString(chunk).Split('\n'))
            {
                var raw = raw0.TrimStart('﻿').TrimEnd('\r');
                if (raw.Length == 0) continue;
                if (TeamCrypto.Open(raw) is not { } env) { bad++; continue; }
                if (k is null)
                {
                    if (!TeamFolder.ValidHeader(env, device, out k))
                    {
                        State.Tampered[name] = $"The log of {device} has no valid header and is ignored.";
                        break;
                    }
                    State.HeaderKeys[name] = k!;
                    continue;
                }
                if (!TeamCrypto.Verify(env.Payload, env.Sig, k)) { bad++; continue; }
                seq++;
                if (TeamLine.From(env.Fields, device, k, seq) is not { } l) { bad++; seq--; continue; }
                lines.Add(l);
                accepted.Append(raw).Append('\n');
            }
            if (State.Tampered.ContainsKey(name)) continue;
            if (accepted.Length > 0) File.AppendAllText(Path.Combine(mirror, name), accepted.ToString(), new UTF8Encoding(false));
            if (bad > 0) State.BadLines[name] = State.BadLines.GetValueOrDefault(name) + bad;
            State.Offsets[name] = offset + chunk.Length;
            var tailBytes = chunk.Length >= 64 || tail is null
                ? chunk[^Math.Min(64, chunk.Length)..]
                : Convert.FromBase64String(tail).Concat(chunk).TakeLast(64).ToArray();
            State.Tails[name] = Convert.ToBase64String(tailBytes);
        }
        ReadRequests();
        return true;
    }

    void ReadRequests()
    {
        var joinDir = Path.Combine(State.FolderPath, "join");
        var list = new List<TeamJoinRequest>();
        if (Directory.Exists(joinDir))
            foreach (var file in Directory.GetFiles(joinDir, "*.json"))
            {
                try
                {
                    if (TeamJoinRequest.Parse(File.ReadAllText(file, Encoding.UTF8), Id) is { } r && r.Device + ".json" == Path.GetFileName(file).ToLowerInvariant())
                        list.Add(r);
                }
                catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
            }
        Requests = list.OrderBy(r => r.T).ToList();
    }

    public string DeviceLabel(string device)
    {
        if (Team is not { } s || !s.Devices.TryGetValue(device, out var dev)) return "device " + device[..Math.Min(8, device.Length)];
        var who = dev.MemberId is { } m && s.Members.TryGetValue(m, out var mm) ? mm.Name : "?";
        return dev.Name.Length == 0 ? who : $"{who} ({dev.Name})";
    }

    // MARK: Sync with the local data

    sealed record Rec(string Kind, string Id, string Json, JsonObject Obj) { public string Key => Kind + ":" + Id; }

    static JsonObject EntryRecord(TimeEntry e)
    {
        var o = (JsonObject)JsonSerializer.SerializeToNode(e, TcJson.Options)!;
        o.Remove("diary");
        o.Remove("rating");
        return o;
    }

    List<Rec> Records(AppData d)
    {
        var t = TeamSlices.Team(d, Id);
        var list = new List<Rec>();
        void Add<T>(string kind, IEnumerable<T> items) where T : Record
        {
            foreach (var i in items)
            {
                var o = (JsonObject)JsonSerializer.SerializeToNode(i, TcJson.Options)!;
                list.Add(new Rec(kind, GuidText.Lower(i.Id), TcJson.Canonical(o), o));
            }
        }
        Add("client", t.Clients);
        Add("project", t.Projects);
        Add("task", t.Tasks);
        foreach (var e in t.Entries)
        {
            var o = EntryRecord(e);
            list.Add(new Rec("entry", GuidText.Lower(e.Id), TcJson.Canonical(o), o));
        }
        return list;
    }

    bool Allowed(string kind, string id, TeamState s, AppData d, bool del = false)
    {
        if (Me is not { } me) return false;
        if (s.IsAdmin(me)) return true;
        switch (kind)
        {
            case "entry":
                var g = Guid.TryParse(id, out var x) ? x : Guid.Empty;
                var e = d.Entries.FirstOrDefault(y => y.Id == g) ?? (s.Entries.TryGetValue(TeamState.EntryKey(g, me), out var se) ? se : null);
                // A task added in this same sync is not in the team's copy yet: look in this computer's data too.
                return e is null || s.Access(me, s.ProjectOfTask(e.TaskId) ?? d.Tasks.FirstOrDefault(t => t.Id == e.TaskId)?.ProjectId)?.CanLog() == true;
            case "task":
                var tg = Guid.TryParse(id, out var y2) ? y2 : Guid.Empty;
                s.Tasks.TryGetValue(tg, out var existing);
                var pid = d.Tasks.FirstOrDefault(t => t.Id == tg)?.ProjectId ?? existing?.ProjectId;
                if (s.Access(me, pid) == ProjectAccess.Manager) return true;
                // The team's setting lets contributors add (not change or delete) tasks.
                return !del && existing is null && s.Settings.ContributorsAddTasks && s.Access(me, pid)?.CanLog() == true;
            default:
                return false;
        }
    }

    public void PushHeldDeletionsAnyway()
    {
        allowMassDeleteOnce = true;
        HeldDeletions = null;
        SyncNow();
    }

    /// <summary>Sends this computer's changes to team records, reads everyone's logs, and updates the local data.</summary>
    /// <returns>False when this computer's changes could not be sent or the team folder could not be read.</returns>
    public bool SyncNow()
    {
        if (genesis is null || Detached) return false;
        LastError = null;
        LastReverted = 0;
        LastPushFailed = false;
        var recovering = NeedsRecovery;
        // Rebuilding: forget what was last applied, so nothing missing here reads as a deletion.
        if (recovering) State.Base.Clear();
        if (Team is { } s && Me is { } me && !store.LoadFailed && !recovering)
        {
            var d = store.Data;
            var changes = new List<Change>();
            var reverted = 0;
            var present = new HashSet<string>();
            var order = new Dictionary<string, int> { ["client"] = 0, ["project"] = 1, ["task"] = 2, ["entry"] = 3 };
            foreach (var r0 in Records(d).OrderBy(r => order[r.Kind]))
            {
                var r = r0;
                present.Add(r.Key);
                if (r.Kind == "entry" && d.Entries.FirstOrDefault(e => GuidText.Lower(e.Id) == r.Id) is { } entry && (entry.MemberId is null || entry.RoleId is null))
                {
                    entry.MemberId ??= me;
                    if (entry.RoleId is null && d.Tasks.FirstOrDefault(t => t.Id == entry.TaskId)?.ProjectId is { } p
                        && s.Assigns.TryGetValue(TeamAssign.Key(p, me), out var a))
                        entry.RoleId = a.RoleId;
                    var o = EntryRecord(entry);
                    r = r with { Json = TcJson.Canonical(o), Obj = o };
                }
                var h = RecordSync.Hash(r.Json);
                if (State.Base.TryGetValue(r.Key, out var b) && b == h) continue;
                if (Allowed(r.Kind, r.Id, s, d)) changes.Add(new Change(r.Kind, r.Id, r.Obj)); else reverted++;
            }
            var deletions = 0;
            foreach (var key0 in State.Base.Keys.Order(StringComparer.Ordinal).ToList())
            {
                if (present.Contains(key0)) continue;
                var parts = key0.Split(':', 2);
                if (parts.Length != 2) continue;
                if (Allowed(parts[0], parts[1], s, d, del: true)) { changes.Add(new Change(parts[0], parts[1], null)); deletions++; } else reverted++;
            }
            // Many deletions at once, or every team record this computer knew: most likely damage, not a decision.
            var wipesAll = deletions > 1 && deletions == State.Base.Count;
            if ((RecordSync.IsMassDeletion(deletions, State.Base.Count) || wipesAll) && !allowMassDeleteOnce)
            {
                HeldDeletions = deletions;
                LastError = $"Team sync paused: this computer would delete {deletions} of {State.Base.Count} team records.";
                return false;
            }
            allowMassDeleteOnce = false;
            HeldDeletions = null;
            if (changes.Count > 0 && !Write(changes))
            {
                // Keep this computer's edits: they stay in the data (and mine.json), the baseline stays
                // as it was, and they are sent again at the next sync.
                LastPushFailed = true;
                return false;
            }
            LastReverted = reverted;
            if (reverted > 0) LastError = $"{Name}: {reverted} change(s) to team records were not allowed for you and were undone.";
        }
        // Without a fresh read of the folder, the folded state may lack records just sent; applying it would remove them here.
        if (!Pull()) return false;
        Refold();
        ApplyToStore();
        if (recovering) FinishRecovery();
        State.LastSync = DateTimeOffset.UtcNow;
        SaveLocal();
        // Shared work that names this person becomes their entry now, and is sent at once.
        if (Team is { } folded && !store.LoadFailed && AddSharedWork(folded)) return SyncNow();
        return true;
    }

    /// <summary>Turns shared work that names this person into their own entry, once, with an id that is the same
    /// on all their devices. An entry they deleted is not added again.</summary>
    bool AddSharedWork(TeamState s)
    {
        if (Me is not { } me) return false;
        var d = store.Data;
        var done = new HashSet<string>(State.SharedDone ?? []);
        var countBefore = d.Entries.Count;
        var added = new List<TeamSharedWork>();
        foreach (var w in s.SharedWork.Values.Where(w => w.Attendees.Contains(me)).OrderBy(w => w.Start))
        {
            var key = GuidText.Lower(w.Id);
            if (done.Contains(key) || s.ProjectOfTask(w.TaskId) is not { } p || s.Access(me, p)?.CanLog() != true
                || !d.Tasks.Any(t => t.Id == w.TaskId)) continue;
            done.Add(key);
            // An entry older than the team's lock would be refused: add nothing and announce nothing.
            if (s.Settings.LockDays > 0 && w.Start < TeamJson.Seconds(Clock.Now()) - s.Settings.LockDays * 86400.0) continue;
            var eid = TeamSharedWork.EntryId(w.Id, me);
            var slot = TeamState.EntryKey(eid, me);
            if (s.Entries.ContainsKey(slot) || s.Stamps.ContainsKey("entry:" + slot) || d.Entries.Any(e => e.Id == eid)) continue;
            d.Entries.Add(new TimeEntry
            {
                Id = eid, TaskId = w.TaskId, Start = DateTimeOffset.UnixEpoch.AddSeconds(w.Start), End = DateTimeOffset.UnixEpoch.AddSeconds(w.End),
                Note = w.Note, MemberId = me, RoleId = s.Assigns.TryGetValue(TeamAssign.Key(p, me), out var a) ? a.RoleId : null,
            });
            if (w.Organizer != me) added.Add(w);
        }
        State.SharedDone = done.Order(StringComparer.Ordinal).ToList();
        if (d.Entries.Count != countBefore)
        {
            try { store.Save(); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidOperationException) { LastError = "Could not save team records: " + e.Message; }
        }
        SharedAdded.AddRange(added);
        if (SharedAdded.Count > 20) SharedAdded.RemoveRange(0, SharedAdded.Count - 20);
        SaveLocal();
        return d.Entries.Count != countBefore;
    }

    /// <summary>Logs work done together, once, for the people chosen. Managers may leave themselves out
    /// (logging for others); everyone else is always included.</summary>
    public void LogSharedWork(Guid taskId, DateTimeOffset start, DateTimeOffset end, string note, IEnumerable<Guid> people, bool includeMe = true)
    {
        if (Team is not { } s || Me is not { } me || s.ProjectOfTask(taskId) is not { } p || s.Access(me, p)?.CanLog() != true)
            throw new InvalidOperationException("You can log time only on projects you work on.");
        var st = Math.Floor(TeamJson.Seconds(start)); var en = Math.Floor(TeamJson.Seconds(end));
        if (!(en > st)) throw new InvalidOperationException("The end must be after the start.");
        var manager = s.Access(me, p) == ProjectAccess.Manager;
        var who = people.Where(x => s.Access(x, p)?.CanLog() == true).ToHashSet();
        if (includeMe || !manager) who.Add(me); else who.Remove(me);
        if (who.Count == 0) throw new InvalidOperationException("Choose at least one person.");
        if (s.Settings.LockDays > 0 && st < TeamJson.Seconds(Clock.Now()) - s.Settings.LockDays * 86400.0)
            throw new InvalidOperationException($"The team locks entries older than {s.Settings.LockDays} days, so this time cannot be logged. Ask an admin to change the lock in Team Settings.");
        var w = new TeamSharedWork
        {
            TaskId = taskId, Start = st, End = en, Note = note, Organizer = me,
            Attendees = who.OrderBy(GuidText.Upper, StringComparer.Ordinal).ToList(),
        };
        if (!Write([new Change("shared", GuidText.Lower(w.Id), w.ToJson())]))
            throw new InvalidOperationException(LastError ?? "The team folder could not be written.");
        SyncNow();
        // Say it worked only when the team has it (and this person's own time, if they took part).
        if (Team is not { } after || !after.SharedWork.ContainsKey(w.Id))
            throw new InvalidOperationException("The shared work was not accepted by the team. " + LastError);
        if (who.Contains(me) && !after.Entries.ContainsKey(TeamState.EntryKey(TeamSharedWork.EntryId(w.Id, me), me)))
            throw new InvalidOperationException("The shared work was saved, but your own time has not reached the team folder yet. It is sent at the next sync. " + LastError);
    }

    /// <summary>Set while leaving: this space never syncs again.</summary>
    public bool Detached { get; set; }

    void FinishRecovery()
    {
        try { TeamSlices.SaveLocal(store.Folder, store.Data, force: Id); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { LastError = "Could not save this computer's copy of the team: " + e.Message; return; }
        File.Delete(Path.Combine(Dir, RecoverMarker));
        LastError = $"{Name}: this computer's copy of the team could not be read, so it was rebuilt from the team folder. Nothing was deleted from the team. Changes not yet sent from this computer, and private diary notes on team entries, may be missing; an unreadable copy is kept in the team's folder.";
    }

    /// <summary>Replaces this team's records in the local data with what the team folder says.</summary>
    public bool ApplyToStore()
    {
        if (Team is not { } s || store.LoadFailed) return false;
        var d = store.Data;
        var before = TcJson.Canonical(TeamSlices.Team(d, Id));
        var local = d.Entries.ToDictionary(e => e.Id, e => e);
        var teamProjects = d.Projects.Where(p => p.TeamId == Id).Select(p => p.Id).ToHashSet();
        var teamTasks = d.Tasks.Where(t => teamProjects.Contains(t.ProjectId)).Select(t => t.Id).ToHashSet();
        d.Clients.RemoveAll(c => c.TeamId == Id);
        d.Projects.RemoveAll(p => p.TeamId == Id);
        d.Tasks.RemoveAll(t => teamProjects.Contains(t.ProjectId));
        d.Entries.RemoveAll(e => teamTasks.Contains(e.TaskId));
        if (Me is { } me)
        {
            var projects = s.Projects.Values.Where(p => s.Access(me, p.Id)?.CanLog() == true).OrderBy(p => p.CreatedAt).ToList();
            var pids = projects.Select(p => p.Id).ToHashSet();
            var tasks = s.Tasks.Values.Where(t => pids.Contains(t.ProjectId)).OrderBy(t => t.CreatedAt).ToList();
            var tids = tasks.Select(t => t.Id).ToHashSet();
            d.Clients.AddRange(s.Clients.Values.OrderBy(c => c.Name, StringComparer.Ordinal).Select(Clone));
            d.Projects.AddRange(projects.Select(Clone));
            d.Tasks.AddRange(tasks.Select(Clone));
            foreach (var e in s.Entries.Values.Where(e => e.MemberId == me && tids.Contains(e.TaskId)).OrderBy(e => e.Start))
            {
                var copy = Clone(e);
                if (local.TryGetValue(e.Id, out var l)) { copy.Diary = l.Diary; copy.Rating = l.Rating; }
                d.Entries.Add(copy);
            }
        }
        State.Base = Records(d).ToDictionary(r => r.Key, r => RecordSync.Hash(r.Json));
        var changed = before != TcJson.Canonical(TeamSlices.Team(d, Id));
        if (changed)
        {
            try { store.Save(); }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidOperationException) { LastError = "Could not save team records: " + e.Message; }
        }
        return changed;
    }

    static T Clone<T>(T v) where T : Record => JsonSerializer.Deserialize<T>(JsonSerializer.SerializeToUtf8Bytes(v, TcJson.Options), TcJson.Options)!;

    /// <summary>Removes the team's records from the local data; optionally keeps a personal copy of this person's hours.</summary>
    public void RemoveFromStore(bool keepMine)
    {
        var d = store.Data;
        var slice = TeamSlices.Team(d, Id);
        var pids = slice.Projects.Select(p => p.Id).ToHashSet();
        var tids = slice.Tasks.Select(t => t.Id).ToHashSet();
        d.Clients.RemoveAll(c => c.TeamId == Id);
        d.Projects.RemoveAll(p => pids.Contains(p.Id));
        d.Tasks.RemoveAll(t => pids.Contains(t.ProjectId));
        d.Entries.RemoveAll(e => tids.Contains(e.TaskId));
        if (keepMine && slice.Entries.Count > 0)
        {
            var clientMap = new Dictionary<Guid, Guid>();
            var projectMap = new Dictionary<Guid, Guid>();
            var taskMap = new Dictionary<Guid, Guid>();
            var usedTasks = slice.Entries.Select(e => e.TaskId).ToHashSet();
            var usedProjects = slice.Tasks.Where(t => usedTasks.Contains(t.Id)).Select(t => t.ProjectId).ToHashSet();
            foreach (var p in slice.Projects.Where(p => usedProjects.Contains(p.Id)))
            {
                var np = Clone(p);
                np.Id = Guid.NewGuid();
                np.TeamId = null;
                np.Name = p.Name + " (" + Name + ")";
                if (p.ClientId is { } c && slice.Clients.FirstOrDefault(x => x.Id == c) is { } client)
                {
                    if (!clientMap.ContainsKey(c))
                    {
                        var nc = Clone(client);
                        nc.Id = Guid.NewGuid();
                        nc.TeamId = null;
                        clientMap[c] = nc.Id;
                        d.Clients.Add(nc);
                    }
                    np.ClientId = clientMap[c];
                }
                else np.ClientId = null;
                projectMap[p.Id] = np.Id;
                d.Projects.Add(np);
            }
            // Keep what the hours were worth: each copied task gets the rate its entries had in the team
            // (a role's own rate wins). Entries of one task at different rates go to one task per rate.
            double RateOf(TimeEntry e)
            {
                var t = slice.Tasks.FirstOrDefault(x => x.Id == e.TaskId);
                return Team?.RoleRate(e) ?? t?.HourlyRate ?? slice.Projects.FirstOrDefault(x => x.Id == t?.ProjectId)?.DefaultHourlyRate ?? 0;
            }
            var rateTask = new Dictionary<(Guid, double), Guid>();
            foreach (var t in slice.Tasks.Where(t => usedTasks.Contains(t.Id)))
            {
                var rates = slice.Entries.Where(e => e.TaskId == t.Id).Select(RateOf).Distinct().Order().ToList();
                for (var n = 0; n < rates.Count; n++)
                {
                    var nt = Clone(t);
                    nt.Id = Guid.NewGuid();
                    nt.ProjectId = projectMap.GetValueOrDefault(t.ProjectId, t.ProjectId);
                    nt.HourlyRate = rates[n];
                    if (n > 0)
                    {
                        var role = slice.Entries.FirstOrDefault(e => e.TaskId == t.Id && RateOf(e) == rates[n])?.RoleId is { } rid && Team?.Roles.TryGetValue(rid, out var r) == true ? r!.Name : null;
                        nt.Name = $"{t.Name} ({role ?? rates[n].ToString("0.##", System.Globalization.CultureInfo.InvariantCulture) + "/h"})";
                    }
                    rateTask[(t.Id, rates[n])] = nt.Id;
                    if (n == 0) taskMap[t.Id] = nt.Id;
                    d.Tasks.Add(nt);
                }
            }
            foreach (var e in slice.Entries)
            {
                var ne = Clone(e);
                ne.Id = Guid.NewGuid();
                ne.TaskId = rateTask.TryGetValue((e.TaskId, RateOf(e)), out var rt) ? rt : taskMap.GetValueOrDefault(e.TaskId, e.TaskId);
                ne.MemberId = null;
                ne.RoleId = null;
                ne.End ??= Clock.NowWholeSeconds();
                d.Entries.Add(ne);
            }
        }
        store.Save();
    }

    // MARK: Admin actions

    public void Approve(TeamJoinRequest r, TeamMember? newMember, IEnumerable<TeamAssign> assigns)
    {
        var changes = new List<Change>();
        Guid memberId;
        if (newMember is not null) { memberId = newMember.Id; changes.Add(new Change("member", GuidText.Lower(newMember.Id), newMember.ToJson())); }
        else if (r.Member is { } m) memberId = m;
        else return;
        var dev = new TeamDevice { Id = r.Device, MemberId = memberId, Key = r.Key, Name = r.DeviceName, Proof = r.Member == memberId ? r.Proof : null };
        changes.Add(new Change("device", r.Device, dev.ToJson()));
        foreach (var a in assigns) changes.Add(new Change("assign", a.Id, a.ToJson()));
        Write(changes);
        SyncNow();
    }

    public void Refuse(TeamJoinRequest r)
    {
        Write([new Change("device", r.Device, new TeamDevice { Id = r.Device, Key = r.Key, Name = r.DeviceName, RevokedAt = Math.Floor(Now()) }.ToJson())]);
        SyncNow();
    }

    public void RevokeDevice(TeamDevice d)
    {
        var o = d.ToJson();
        o["revokedAt"] = TeamJson.DateText(Now());
        Write([new Change("device", d.Id, o)]);
        SyncNow();
    }

    public void Save(TeamMember m) { Write([new Change("member", GuidText.Lower(m.Id), m.ToJson())]); SyncNow(); }
    public void Save(TeamRole r) { Write([new Change("role", GuidText.Lower(r.Id), r.ToJson())]); SyncNow(); }
    public void Save(TeamSettings t) { Write([new Change("team", GuidText.Lower(Id), t.ToJson())]); SyncNow(); }
    public void Save(TeamAssign a) { Write([new Change("assign", a.Id, a.ToJson())]); SyncNow(); }
    public void Remove(TeamAssign a) { Write([new Change("assign", a.Id, null)]); SyncNow(); }

    /// <summary>Moves a personal project, its tasks and this person's entries on it into the team (admins).</summary>
    public void Share(Guid projectId)
    {
        if (!IsAdmin || Me is not { } me) throw new InvalidOperationException("Only the owner or an admin can add projects to the team.");
        store.BackupNow();
        var before = DataStore.Decode(DataStore.Encode(store.Data));
        var d = store.Data;
        var p = d.Projects.FirstOrDefault(x => x.Id == projectId);
        if (p is null || p.TeamId is not null) return;
        if (p.ClientId is { } c && d.Clients.FirstOrDefault(x => x.Id == c) is { } client && client.TeamId != Id)
        {
            var existing = d.Clients.FirstOrDefault(x => x.TeamId == Id && x.Name == client.Name);
            if (existing is not null) p.ClientId = existing.Id;
            else
            {
                var copy = Clone(client);
                copy.Id = Guid.NewGuid();
                copy.TeamId = Id;
                d.Clients.Add(copy);
                p.ClientId = copy.Id;
            }
        }
        p.TeamId = Id;
        var tids = d.Tasks.Where(t => t.ProjectId == projectId).Select(t => t.Id).ToHashSet();
        foreach (var e in d.Entries.Where(e => tids.Contains(e.TaskId))) e.MemberId = me;
        store.Save();
        // The project leaves the personal data only once the team folder has taken it.
        if (!SyncNow() && LastPushFailed)
        {
            var error = LastError;
            store.Data = before;
            store.Save();
            throw new InvalidOperationException("The project stays personal: " + (error ?? "the team folder could not be written."));
        }
        Write([new Change("assign", TeamAssign.Key(projectId, me), new TeamAssign { ProjectId = projectId, MemberId = me, Access = ProjectAccess.Manager }.ToJson())]);
    }

    public void MoveLocalFilesAway()
    {
        var gone = Path.Combine(Path.GetDirectoryName(TeamSlices.TeamsFolder(store.Folder))!, "teams-left");
        Directory.CreateDirectory(gone);
        Directory.Move(Dir, Path.Combine(gone, GuidText.Lower(Id) + "-" + DateTimeOffset.UtcNow.ToUnixTimeSeconds()));
    }

    public IEnumerable<string> Problems()
    {
        foreach (var t in State.Tampered.Values.Order(StringComparer.Ordinal)) yield return t;
        foreach (var (file, n) in State.BadLines.OrderBy(k => k.Key, StringComparer.Ordinal))
            if (n > 0) yield return $"{n} line(s) in the log of {DeviceLabel(file[..^6])} had a bad signature and were skipped.";
        if (Team is { Rejected.Count: > 0 } s) yield return $"{s.Rejected.Count} change(s) were refused by the team's permissions.";
    }
}

/// <summary>All the teams on this computer.</summary>
public sealed class TeamManager : ITeamInfo
{
    readonly DataStore store;
    readonly IKeyProtector protector;
    readonly string machineId;
    public List<TeamSpace> Spaces { get; } = [];

    public TeamManager(DataStore store, IKeyProtector protector, string machineId)
    {
        this.store = store;
        this.protector = protector;
        this.machineId = machineId;
        var root = TeamSlices.TeamsFolder(store.Folder);
        if (Directory.Exists(root))
            foreach (var dir in Directory.GetDirectories(root))
                if (TeamSpace.Open(store, protector, dir, machineId) is { } s) Spaces.Add(s);
        Spaces.Sort((a, b) => string.Compare(a.Name, b.Name, StringComparison.CurrentCulture));
    }

    public TeamSpace? Space(Guid? id) => Spaces.FirstOrDefault(s => s.Id == id);

    public string? TeamName(Guid team) => Space(team)?.Name;

    public (Guid Member, Guid? Role)? Defaults(Guid team, Guid projectId)
    {
        if (Space(team) is not { Me: { } me, Team: { } s }) return null;
        return (me, s.Assigns.TryGetValue(TeamAssign.Key(projectId, me), out var a) ? a.RoleId : null);
    }

    public TeamRole? Role(Guid team, Guid roleId) => Space(team)?.Team is { } s && s.Roles.TryGetValue(roleId, out var r) ? r : null;

    public IReadOnlyList<TeamRole> Roles(Guid team) =>
        Space(team)?.Team?.Roles.Values.Where(r => !r.Archived).OrderBy(r => r.Name, StringComparer.CurrentCulture).ToList() ?? [];

    public void SyncAll() { foreach (var s in Spaces) s.SyncNow(); }

    public TeamSpace Create(string name, string myName, string picked, string deviceName)
    {
        var s = TeamSpace.Create(store, protector, name, myName, picked, deviceName, machineId);
        Spaces.Add(s);
        s.SyncNow();
        return s;
    }

    public TeamSpace Join(string picked, string myName, Guid? existing, string deviceName)
    {
        var s = TeamSpace.Join(store, protector, picked, myName, existing, deviceName, machineId);
        Spaces.Add(s);
        s.SyncNow();
        return s;
    }

    public void Leave(TeamSpace s, bool keepMine)
    {
        // A timer left running would keep running in the team's records: stop it and send the stop first.
        var running = store.Data.Entries.Where(e => e.IsRunning && TeamSlices.TeamOfTask(store.Data, e.TaskId) == s.Id).ToList();
        if (running.Count > 0)
        {
            var now = Clock.NowWholeSeconds();
            foreach (var e in running) e.End = now < e.Start ? e.Start : now;
            store.Save();
        }
        // Always send what is waiting (a stop from an earlier try may not have been written), then check the
        // team's own copy: leaving with a timer still running there would leave it running for good.
        var synced = s.SyncNow();
        var stillRunning = s.Me is { } me && s.Team is { } t && t.Entries.Values.Any(e => e.MemberId == me && e.IsRunning);
        if (stillRunning || (!synced && running.Count > 0))
            throw new InvalidOperationException($"Your timer was stopped here, but the stop has not reached the team folder yet, so this computer is still in {s.Name}. Try again when the folder is available. {s.LastError}");
        s.Detached = true;
        store.BackupNow();
        s.RemoveFromStore(keepMine);
        Spaces.Remove(s);
        s.MoveLocalFilesAway();
    }
}
