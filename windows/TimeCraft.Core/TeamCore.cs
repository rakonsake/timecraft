using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;

namespace TimeCraft.Core;

// Team Space core, the same rules as Sources/TimeCraft/TeamCore.swift. See TEAM_FORMAT.md.
// The fold must give the same state as the Mac for the same lines: shared fixtures check it.

[JsonConverter(typeof(JsonStringEnumConverter<TeamLevel>))]
public enum TeamLevel { Owner, Admin, Member, Viewer, Removed }

[JsonConverter(typeof(JsonStringEnumConverter<ProjectAccess>))]
public enum ProjectAccess { Viewer, Contributor, Manager }

public static class TeamLevels
{
    public static bool IsAdmin(this TeamLevel l) => l is TeamLevel.Owner or TeamLevel.Admin;
    public static bool CanLog(this ProjectAccess a) => a != ProjectAccess.Viewer;
    public static string Raw(TeamLevel l) => l.ToString().ToLowerInvariant();
    public static string Raw(ProjectAccess a) => a.ToString().ToLowerInvariant();

    public static TeamLevel ParseLevel(string? s) => s switch
    {
        "owner" => TeamLevel.Owner, "admin" => TeamLevel.Admin, "viewer" => TeamLevel.Viewer,
        "removed" => TeamLevel.Removed, _ => TeamLevel.Member,
    };

    public static ProjectAccess ParseAccess(string? s) => s switch
    {
        "manager" => ProjectAccess.Manager, "viewer" => ProjectAccess.Viewer, _ => ProjectAccess.Contributor,
    };
}

public sealed class TeamMember
{
    public Guid Id { get; set; }
    public string Name { get; set; } = "";
    public string ColorHex { get; set; } = "#0E9F9A";
    public TeamLevel Level { get; set; } = TeamLevel.Member;
    public bool ShareLive { get; set; } = true;
    /// <summary>Seconds since 1970; lines this person signed at or after it are refused.</summary>
    public double? RemovedAt { get; set; }

    public static TeamMember? From(JsonObject o)
    {
        if (!TeamJson.Guid(o, "id", out var id)) return null;
        return new TeamMember
        {
            Id = id,
            Name = TeamJson.Str(o, "name") ?? "",
            ColorHex = TeamJson.Str(o, "colorHex") ?? "#0E9F9A",
            Level = TeamLevels.ParseLevel(TeamJson.Str(o, "level")),
            ShareLive = TeamJson.Bool(o, "shareLive") ?? true,
            RemovedAt = TeamJson.Date(o, "removedAt"),
        };
    }

    public JsonObject ToJson()
    {
        var o = new JsonObject
        {
            ["colorHex"] = ColorHex, ["id"] = GuidText.Upper(Id), ["level"] = TeamLevels.Raw(Level),
            ["name"] = Name, ["shareLive"] = ShareLive,
        };
        if (RemovedAt is { } r) o["removedAt"] = TeamJson.DateText(r);
        return o;
    }
}

public sealed class TeamDevice
{
    public string Id { get; set; } = "";
    public Guid? MemberId { get; set; }
    public string Key { get; set; } = "";
    public string Name { get; set; } = "";
    public double? RevokedAt { get; set; }
    public string? Proof { get; set; }

    public static string ProofText(Guid team, Guid member, string device) =>
        "TimeCraft team device\n" + GuidText.Lower(team) + "\n" + GuidText.Lower(member) + "\n" + device;

    public static TeamDevice? From(JsonObject o)
    {
        var id = TeamJson.Str(o, "id");
        var key = TeamJson.Str(o, "key");
        if (id is null || key is null) return null;
        Guid? member = TeamJson.Guid(o, "memberID", out var m) ? m : null;
        if (o.ContainsKey("memberID") && o["memberID"] is not null && member is null) return null;
        return new TeamDevice
        {
            Id = id.ToLowerInvariant(), MemberId = member, Key = key, Name = TeamJson.Str(o, "name") ?? "",
            RevokedAt = TeamJson.Date(o, "revokedAt"), Proof = TeamJson.Str(o, "proof"),
        };
    }

    public JsonObject ToJson()
    {
        var o = new JsonObject { ["id"] = Id, ["key"] = Key, ["name"] = Name };
        if (MemberId is { } m) o["memberID"] = GuidText.Upper(m);
        if (RevokedAt is { } r) o["revokedAt"] = TeamJson.DateText(r);
        if (Proof is { } p) o["proof"] = p;
        return o;
    }
}

public sealed class TeamRole
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Name { get; set; } = "";
    public string ColorHex { get; set; } = "#4338CA";
    public double? HourlyRate { get; set; }
    public bool Archived { get; set; }

    public static TeamRole? From(JsonObject o)
    {
        if (!TeamJson.Guid(o, "id", out var id)) return null;
        return new TeamRole
        {
            Id = id, Name = TeamJson.Str(o, "name") ?? "", ColorHex = TeamJson.Str(o, "colorHex") ?? "#4338CA",
            HourlyRate = TeamJson.Num(o, "hourlyRate"), Archived = TeamJson.Bool(o, "archived") ?? false,
        };
    }

    public JsonObject ToJson()
    {
        var o = new JsonObject { ["archived"] = Archived, ["colorHex"] = ColorHex, ["id"] = GuidText.Upper(Id), ["name"] = Name };
        if (HourlyRate is { } r) o["hourlyRate"] = r;
        return o;
    }
}

public sealed class TeamAssign
{
    public Guid ProjectId { get; set; }
    public Guid MemberId { get; set; }
    public ProjectAccess Access { get; set; } = ProjectAccess.Contributor;
    public Guid? RoleId { get; set; }

    public string Id => Key(ProjectId, MemberId);
    public static string Key(Guid p, Guid m) => GuidText.Lower(p) + "_" + GuidText.Lower(m);

    public static TeamAssign? From(JsonObject o)
    {
        if (!TeamJson.Guid(o, "projectID", out var p) || !TeamJson.Guid(o, "memberID", out var m)) return null;
        return new TeamAssign
        {
            ProjectId = p, MemberId = m, Access = TeamLevels.ParseAccess(TeamJson.Str(o, "access")),
            RoleId = TeamJson.Guid(o, "roleID", out var r) ? r : null,
        };
    }

    public JsonObject ToJson()
    {
        var o = new JsonObject { ["access"] = TeamLevels.Raw(Access), ["memberID"] = GuidText.Upper(MemberId), ["projectID"] = GuidText.Upper(ProjectId) };
        if (RoleId is { } r) o["roleID"] = GuidText.Upper(r);
        return o;
    }
}

public sealed class TeamSettings
{
    public string Name { get; set; } = "";
    public bool MembersSeeAll { get; set; } = true;
    public bool NotesVisible { get; set; } = true;
    public int LockDays { get; set; }
    /// <summary>Contributors may add new tasks to their projects (changing or deleting tasks stays with managers).</summary>
    public bool ContributorsAddTasks { get; set; }

    public static TeamSettings From(JsonObject o) => new()
    {
        Name = TeamJson.Str(o, "name") ?? "", MembersSeeAll = TeamJson.Bool(o, "membersSeeAll") ?? true,
        NotesVisible = TeamJson.Bool(o, "notesVisible") ?? true, LockDays = (int)(TeamJson.Num(o, "lockDays") ?? 0),
        ContributorsAddTasks = TeamJson.Bool(o, "contributorsAddTasks") ?? false,
    };

    public JsonObject ToJson() => new()
    {
        ["contributorsAddTasks"] = ContributorsAddTasks, ["lockDays"] = LockDays, ["membersSeeAll"] = MembersSeeAll,
        ["name"] = Name, ["notesVisible"] = NotesVisible,
    };
}

/// <summary>Work done together (a meeting, an off-site event, a trip to a government office) logged once for
/// everyone on the project or the people chosen. Every attendee's app adds the time to its own entries.</summary>
public sealed class TeamSharedWork
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public Guid TaskId { get; set; }
    /// <summary>Seconds since 1970, whole seconds (the Mac writes ISO 8601 without fractions).</summary>
    public double Start { get; set; }
    public double End { get; set; }
    public string Note { get; set; } = "";
    public Guid Organizer { get; set; }
    public List<Guid> Attendees { get; set; } = [];

    public static TeamSharedWork? From(JsonObject o)
    {
        if (!TeamJson.Guid(o, "id", out var id) || !TeamJson.Guid(o, "taskID", out var t) || !TeamJson.Guid(o, "organizer", out var org)) return null;
        if (TeamJson.Date(o, "start") is not { } start || TeamJson.Date(o, "end") is not { } end) return null;
        var people = new List<Guid>();
        if (o["attendees"] is JsonArray a)
            foreach (var x in a)
            {
                if (x is JsonValue v && v.GetValueKind() == JsonValueKind.String && Guid.TryParse(v.GetValue<string>(), out var g)) people.Add(g);
                else return null;
            }
        else if (o["attendees"] is not null) return null;
        return new TeamSharedWork { Id = id, TaskId = t, Start = start, End = end, Note = TeamJson.Str(o, "note") ?? "", Organizer = org, Attendees = people };
    }

    public JsonObject ToJson()
    {
        var a = new JsonArray();
        foreach (var g in Attendees) a.Add(GuidText.Upper(g));
        return new JsonObject
        {
            ["attendees"] = a, ["end"] = TeamJson.DateText(End), ["id"] = GuidText.Upper(Id), ["note"] = Note,
            ["organizer"] = GuidText.Upper(Organizer), ["start"] = TeamJson.DateText(Start), ["taskID"] = GuidText.Upper(TaskId),
        };
    }

    /// <summary>The id of one person's entry for this shared work, the same on every device and on the Mac:
    /// SHA-256 of "shared:&lt;id&gt;:&lt;member&gt;" (lowercase ids), first 16 bytes as a version-4 UUID.</summary>
    public static Guid EntryId(Guid work, Guid member)
    {
        var b = System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes("shared:" + GuidText.Lower(work) + ":" + GuidText.Lower(member)))[..16];
        b[6] = (byte)((b[6] & 0x0F) | 0x40);
        b[8] = (byte)((b[8] & 0x3F) | 0x80);
        return new Guid(Convert.ToHexString(b));   // big-endian, as the Mac reads the bytes
    }
}

static class TeamJson
{
    public static string? Str(JsonObject o, string k) =>
        o[k] is JsonValue v && v.GetValueKind() == JsonValueKind.String ? v.GetValue<string>() : null;

    public static bool? Bool(JsonObject o, string k) =>
        o[k] is JsonValue v && v.GetValueKind() is JsonValueKind.True or JsonValueKind.False ? v.GetValue<bool>() : null;

    public static double? Num(JsonObject o, string k) =>
        o[k] is JsonValue v && v.GetValueKind() == JsonValueKind.Number ? v.GetValue<double>() : null;

    public static bool Guid(JsonObject o, string k, out Guid g)
    {
        g = default;
        return Str(o, k) is { } s && System.Guid.TryParse(s, out g);
    }

    public static double? Date(JsonObject o, string k)
    {
        if (Str(o, k) is not { } s) return null;
        if (!DateTimeOffset.TryParse(s, CultureInfo.InvariantCulture, DateTimeStyles.AssumeUniversal | DateTimeStyles.AdjustToUniversal, out var d)) return null;
        return Seconds(d);
    }

    public static double Seconds(DateTimeOffset d) => (d.UtcTicks - DateTimeOffset.UnixEpoch.UtcTicks) / (double)TimeSpan.TicksPerSecond;

    public static string DateText(double t) =>
        TcJson.FormatDate(DateTimeOffset.UnixEpoch.AddTicks((long)Math.Floor(t) * TimeSpan.TicksPerSecond));
}

public static class TeamCrypto
{
    public static ECDsa NewKey() => ECDsa.Create(ECCurve.NamedCurves.nistP256);

    /// <summary>X9.63 uncompressed point (0x04 || X || Y), base64.</summary>
    public static string PublicKeyString(ECDsa key)
    {
        var p = key.ExportParameters(false);
        var bytes = new byte[65];
        bytes[0] = 4;
        p.Q.X!.CopyTo(bytes, 1);
        p.Q.Y!.CopyTo(bytes, 33);
        return Convert.ToBase64String(bytes);
    }

    public static ECDsa? PublicKey(string key)
    {
        try
        {
            var b = Convert.FromBase64String(key);
            if (b.Length != 65 || b[0] != 4) return null;
            return ECDsa.Create(new ECParameters { Curve = ECCurve.NamedCurves.nistP256, Q = new ECPoint { X = b[1..33], Y = b[33..65] } });
        }
        catch (Exception e) when (e is FormatException or CryptographicException) { return null; }
    }

    /// <summary>ECDSA P-256 over SHA-256 of the payload's UTF-8 bytes; 64-byte r||s, base64.</summary>
    public static string Sign(string payload, ECDsa key) =>
        Convert.ToBase64String(key.SignData(Encoding.UTF8.GetBytes(payload), HashAlgorithmName.SHA256, DSASignatureFormat.IeeeP1363FixedFieldConcatenation));

    public static bool Verify(string payload, string signature, string key)
    {
        using var pub = PublicKey(key);
        if (pub is null) return false;
        try
        {
            var sig = Convert.FromBase64String(signature);
            return sig.Length == 64 && pub.VerifyData(Encoding.UTF8.GetBytes(payload), sig, HashAlgorithmName.SHA256, DSASignatureFormat.IeeeP1363FixedFieldConcatenation);
        }
        catch (Exception e) when (e is FormatException or CryptographicException) { return false; }
    }

    public static string ShortCode(string key)
    {
        try
        {
            var hex = Convert.ToHexString(SHA256.HashData(Convert.FromBase64String(key)).AsSpan(0, 4));
            return hex[..4] + "-" + hex[4..];
        }
        catch (FormatException) { return "????-????"; }
    }

    /// <summary>Compact JSON with sorted keys and unescaped slashes, like the Mac's payloads.</summary>
    public static string Payload(JsonObject fields) => TcJson.Canonical(fields);

    public static string Envelope(string payload, ECDsa key) =>
        TcJson.Canonical(new JsonObject { ["p"] = payload, ["s"] = Sign(payload, key) });

    public static (string Payload, JsonObject Fields, string Sig)? Open(string line)
    {
        try
        {
            if (JsonNode.Parse(line) is not JsonObject outer || TeamJson.Str(outer, "p") is not { } p || TeamJson.Str(outer, "s") is not { } s) return null;
            return JsonNode.Parse(p) is JsonObject f ? (p, f, s) : null;
        }
        catch (JsonException) { return null; }
    }
}

public sealed record TeamGenesis(Guid TeamId, string Name, Guid OwnerId, string OwnerName, string OwnerDevice,
                                 string OwnerDeviceName, string Key, double Created)
{
    public static TeamGenesis? Parse(string text)
    {
        var first = text.Split('\n')[0].TrimStart('﻿').TrimEnd('\r');
        if (TeamCrypto.Open(first) is not { } env) return null;
        var f = env.Fields;
        if (TeamJson.Str(f, "app") != "TimeCraft" || TeamJson.Num(f, "team") != 1) return null;
        if (!TeamJson.Guid(f, "id", out var id) || !TeamJson.Guid(f, "owner", out var owner)) return null;
        if (TeamJson.Str(f, "ownerDevice") is not { } dev || TeamJson.Str(f, "key") is not { } key) return null;
        if (!TeamCrypto.Verify(env.Payload, env.Sig, key)) return null;
        return new TeamGenesis(id, TeamJson.Str(f, "name") ?? "Team", owner, TeamJson.Str(f, "ownerName") ?? "Owner",
                               dev.ToLowerInvariant(), TeamJson.Str(f, "ownerDeviceName") ?? "", key, TeamJson.Num(f, "created") ?? 0);
    }

    public string Encode(ECDsa key)
    {
        var f = new JsonObject
        {
            ["app"] = "TimeCraft", ["created"] = Created, ["id"] = GuidText.Lower(TeamId), ["key"] = Key, ["name"] = Name,
            ["owner"] = GuidText.Lower(OwnerId), ["ownerDevice"] = OwnerDevice, ["ownerDeviceName"] = OwnerDeviceName,
            ["ownerName"] = OwnerName, ["team"] = 1,
        };
        return TeamCrypto.Envelope(TeamCrypto.Payload(f), key);
    }
}

/// <summary>One change line whose signature matched its file's header key.</summary>
public sealed class TeamLine
{
    public string Device { get; init; } = "";
    public string Key { get; init; } = "";
    public int Seq { get; init; }
    public Guid? Member { get; init; }
    public string Kind { get; init; } = "";
    public string Id { get; init; } = "";
    public double T { get; init; }
    public bool Del { get; init; }
    public JsonObject? Rec { get; init; }
    public string Key2 => Kind + ":" + Id;

    public static TeamLine? From(JsonObject f, string device, string key, int seq)
    {
        if (TeamJson.Str(f, "k") is not { } k || TeamJson.Str(f, "id") is not { } id || TeamJson.Num(f, "t") is not { } t) return null;
        if (TeamJson.Str(f, "d") is not { } d || d.ToLowerInvariant() != device) return null;
        var del = TeamJson.Bool(f, "del") ?? false;
        JsonObject? rec = null;
        if (!del)
        {
            if (f["rec"] is not JsonObject r) return null;
            rec = (JsonObject)r.DeepClone();
        }
        return new TeamLine
        {
            Device = device, Key = key, Seq = seq, Member = TeamJson.Guid(f, "m", out var m) ? m : null,
            Kind = k, Id = id.ToLowerInvariant(), T = t, Del = del, Rec = rec,
        };
    }
}

public sealed record TeamRejection(string Device, int Seq, string Kind, string Reason);

public sealed class TeamState
{
    public TeamGenesis Genesis { get; }
    public TeamSettings Settings { get; set; }
    public Dictionary<Guid, TeamMember> Members { get; } = [];
    public Dictionary<string, TeamDevice> Devices { get; } = [];
    public Dictionary<Guid, TeamRole> Roles { get; } = [];
    public Dictionary<Guid, Client> Clients { get; } = [];
    public Dictionary<Guid, Project> Projects { get; } = [];
    public Dictionary<Guid, TaskItem> Tasks { get; } = [];
    public Dictionary<string, TeamAssign> Assigns { get; } = [];
    public Dictionary<Guid, TeamSharedWork> SharedWork { get; } = [];
    /// <summary>Keyed by "entry id@member id": each person writes only in their own namespace.</summary>
    public Dictionary<string, TimeEntry> Entries { get; } = [];
    public Dictionary<string, (double T, string D)> Stamps { get; } = [];
    public List<TeamRejection> Rejected { get; } = [];
    /// <summary>Accepted levels, assignments and settings in time order: what someone was allowed to do when they
    /// signed a line. Taking access away stops new work but keeps what was done before.</summary>
    public Dictionary<Guid, List<(double T, TeamLevel Level)>> LevelHistory { get; } = [];
    public Dictionary<string, List<(double T, ProjectAccess? Access)>> AssignHistory { get; } = [];
    public List<(double T, bool ContributorsAddTasks, int LockDays)> SettingsHistory { get; } = [];

    public TeamState(TeamGenesis g)
    {
        Genesis = g;
        Settings = new TeamSettings { Name = g.Name };
        Members[g.OwnerId] = new TeamMember { Id = g.OwnerId, Name = g.OwnerName, Level = TeamLevel.Owner };
        Devices[g.OwnerDevice] = new TeamDevice { Id = g.OwnerDevice, MemberId = g.OwnerId, Key = g.Key, Name = g.OwnerDeviceName };
    }

    public static string EntryKey(Guid id, Guid m) => GuidText.Lower(id) + "@" + GuidText.Lower(m);

    public TeamLevel? Level(Guid? m) => m is { } id && Members.TryGetValue(id, out var x) ? x.Level : null;
    public bool IsAdmin(Guid? m) => Level(m)?.IsAdmin() ?? false;

    public ProjectAccess? Access(Guid? m, Guid? project)
    {
        if (m is not { } mid || project is not { } p || !Projects.ContainsKey(p)) return null;
        if (IsAdmin(mid)) return ProjectAccess.Manager;
        ProjectAccess? a = Assigns.TryGetValue(TeamAssign.Key(p, mid), out var x) ? x.Access : null;
        if (Level(mid) == TeamLevel.Viewer && a is not null) return ProjectAccess.Viewer;
        return a;
    }

    /// <summary>Access at time t, from the accepted history (null before anything was granted).</summary>
    public ProjectAccess? AccessAt(Guid? m, Guid? project, double t)
    {
        if (m is not { } mid || project is not { } p || !Projects.ContainsKey(p)) return null;
        TeamLevel? level = mid == Genesis.OwnerId ? TeamLevel.Owner
            : LevelHistory.TryGetValue(mid, out var lh) && lh.Any(x => x.T <= t) ? lh.Last(x => x.T <= t).Level : null;
        if (level?.IsAdmin() == true) return ProjectAccess.Manager;
        ProjectAccess? a = AssignHistory.TryGetValue(TeamAssign.Key(p, mid), out var ah) && ah.Any(x => x.T <= t) ? ah.Last(x => x.T <= t).Access : null;
        if (level == TeamLevel.Viewer && a is not null) return ProjectAccess.Viewer;
        return a;
    }

    /// <summary>May log time on the project: now, or when the line was signed (so history stays when access is taken away).</summary>
    public bool CanLog(Guid m, Guid p, double t) => Access(m, p)?.CanLog() == true || AccessAt(m, p, t)?.CanLog() == true;

    public bool IsManager(Guid m, Guid? p, double t) => Access(m, p) == ProjectAccess.Manager || AccessAt(m, p, t) == ProjectAccess.Manager;

    public bool ContributorsAddTasksAt(double t) => SettingsHistory.Any(x => x.T <= t) && SettingsHistory.Last(x => x.T <= t).ContributorsAddTasks;

    /// <summary>The lock in force when a line was signed: turning a lock on later keeps what was accepted before
    /// and only stops later changes.</summary>
    public int LockDaysAt(double t) => SettingsHistory.Any(x => x.T <= t) ? SettingsHistory.Last(x => x.T <= t).LockDays : 0;

    public bool IsLocked(double start, double t) => LockDaysAt(t) is var d && d > 0 && start < t - d * 86400.0;

    /// <summary>Fills the histories from the governance lines that were accepted, sorted by (t, device, line).</summary>
    public void RecordHistory(IEnumerable<TeamLine> accepted)
    {
        foreach (var l in accepted)
        {
            switch (l.Kind)
            {
                case "member":
                    if (l.Del || !Guid.TryParse(l.Id, out var id) || l.Rec is null || TeamMember.From(l.Rec) is not { } m) continue;
                    if (!LevelHistory.TryGetValue(id, out var lh)) LevelHistory[id] = lh = [];
                    lh.Add((l.T, m.Level));
                    break;
                case "assign":
                    if (!AssignHistory.TryGetValue(l.Id, out var ah)) AssignHistory[l.Id] = ah = [];
                    if (l.Del) { ah.Add((l.T, null)); continue; }
                    if (l.Rec is null || TeamAssign.From(l.Rec) is not { } a) continue;
                    ah.Add((l.T, a.Access));
                    break;
                case "team":
                    if (l.Del || l.Rec is null) continue;
                    var ts = TeamSettings.From(l.Rec);
                    SettingsHistory.Add((l.T, ts.ContributorsAddTasks, ts.LockDays));
                    break;
            }
        }
    }

    public Guid? Signer(TeamLine l)
    {
        if (!Devices.TryGetValue(l.Device, out var dev) || dev.Key != l.Key || dev.MemberId is not { } m) return null;
        if (!Members.TryGetValue(m, out var member)) return null;
        if (dev.RevokedAt is { } r && l.T >= r) return null;
        if (member.RemovedAt is { } rm && l.T >= rm) return null;
        if (l.Member is { } claimed && claimed != m) return null;
        return m;
    }

    public Guid? ProjectOfTask(Guid? t) => t is { } id && Tasks.TryGetValue(id, out var task) ? task.ProjectId : null;

    public double? RoleRate(TimeEntry e) => e.RoleId is { } r && Roles.TryGetValue(r, out var role) ? role.HourlyRate : null;

    public IEnumerable<TimeEntry> VisibleEntries(Guid? m) => Entries.Values.Where(e =>
    {
        if (e.MemberId == m) return true;
        if (ProjectOfTask(e.TaskId) is not { } p || Access(m, p) is not { } a) return false;
        return a != ProjectAccess.Contributor || Settings.MembersSeeAll;
    });
}

public static class TeamFold
{
    static readonly HashSet<string> Governance = ["team", "member", "device", "role", "client", "project", "assign"];

    static int Order(TeamLine a, TeamLine b)
    {
        if (a.T != b.T) return a.T.CompareTo(b.T);
        var d = string.CompareOrdinal(a.Device, b.Device);
        return d != 0 ? d : a.Seq.CompareTo(b.Seq);
    }

    public static TeamState Fold(TeamGenesis g, IEnumerable<TeamLine> lines)
    {
        var s = new TeamState(g);
        var sorted = lines.ToList();
        sorted.Sort(Order);
        var pending = sorted.Where(l => Governance.Contains(l.Kind)).ToList();
        var progress = true;
        var accepted = new List<TeamLine>();
        while (progress && pending.Count > 0)
        {
            progress = false;
            var rest = new List<TeamLine>();
            foreach (var l in pending)
            {
                if (Governs(l, s)) { progress = true; accepted.Add(l); } else rest.Add(l);
            }
            pending = rest;
        }
        accepted.Sort(Order);
        s.RecordHistory(accepted);
        foreach (var l in pending)
            s.Rejected.Add(new TeamRejection(l.Device, l.Seq, l.Kind, s.Signer(l) is null ? "Signed by a device that is not approved" : "Not allowed for this person"));
        foreach (var l in sorted.Where(l => l.Kind == "task")) if (ApplyTask(l, s) is { } r) s.Rejected.Add(r);
        foreach (var l in sorted.Where(l => l.Kind == "shared")) if (ApplySharedWork(l, s) is { } r) s.Rejected.Add(r);
        foreach (var l in sorted.Where(l => l.Kind == "entry")) if (ApplyEntry(l, s) is { } r) s.Rejected.Add(r);
        foreach (var l in sorted.Where(l => !Governance.Contains(l.Kind) && l.Kind is not "task" and not "shared" and not "entry"))
            s.Rejected.Add(new TeamRejection(l.Device, l.Seq, l.Kind, "Unknown record kind"));
        return s;
    }

    static bool Newer(TeamLine l, TeamState s, string? key = null)
    {
        if (!s.Stamps.TryGetValue(key ?? l.Key2, out var cur)) return true;
        return l.T != cur.T ? l.T > cur.T : string.CompareOrdinal(l.Device, cur.D) > 0;
    }

    static void Stamp(TeamLine l, TeamState s, string? key = null) => s.Stamps[key ?? l.Key2] = (l.T, l.Device);

    /// <summary>Strictly decodes a record the way the Mac does (all keys its decoder needs must be present).</summary>
    static T? Record<T>(JsonObject rec, string kind) where T : Record
    {
        try
        {
            if (DataSchema.FieldsForSyncKind(kind) is not { } fields || DataSchema.RecordProblem(JsonSerializer.SerializeToElement(rec), fields) is not null) return null;
            var v = rec.Deserialize<T>(DataStore.StrictOptions);
            if (v is null) return null;
            ModelCheck.NoNulls(v);
            return v;
        }
        catch (Exception e) when (e is JsonException or FormatException or InvalidOperationException or ArgumentException or InvalidDataException) { return null; }
    }

    static bool Governs(TeamLine l, TeamState s)
    {
        if (s.Signer(l) is not { } m) return false;
        var admin = s.IsAdmin(m);
        var owner = s.Level(m) == TeamLevel.Owner;
        switch (l.Kind)
        {
            case "team":
            {
                if (!admin || l.Id != GuidText.Lower(s.Genesis.TeamId) || l.Del || l.Rec is null) return false;
                var v = TeamSettings.From(l.Rec);
                if (Newer(l, s)) { s.Settings = v; Stamp(l, s); }
                return true;
            }
            case "member":
            {
                if (l.Del || l.Rec is null || TeamMember.From(l.Rec) is not { } v || GuidText.Lower(v.Id) != l.Id) return false;
                s.Members.TryGetValue(v.Id, out var current);
                // "Removed" is stored as a removal time; the level stays, so what they did before still counts.
                if (v.Level == TeamLevel.Removed)
                {
                    v.Level = current?.Level ?? TeamLevel.Member;
                    v.RemovedAt ??= l.T;
                }
                if (v.Id == s.Genesis.OwnerId) { v.Level = TeamLevel.Owner; v.RemovedAt = null; }
                if (!admin)
                {
                    if (v.Id != m || current is null || v.Level != current.Level || v.RemovedAt != current.RemovedAt) return false;
                }
                else if (!owner)
                {
                    if (v.Level == TeamLevel.Admin || current?.Level is TeamLevel.Admin or TeamLevel.Owner)
                        if (v.Id != m || current is null || v.Level != current.Level) return false;
                }
                if (Newer(l, s)) { s.Members[v.Id] = v; Stamp(l, s); }
                return true;
            }
            case "device":
            {
                if (l.Del || l.Rec is null || TeamDevice.From(l.Rec) is not { } v || v.Id != l.Id) return false;
                s.Devices.TryGetValue(v.Id, out var current);
                if (v.Id == s.Genesis.OwnerDevice && v.Key != s.Genesis.Key) return false;
                if (current is not null && current.Key != v.Key) return false;
                var ownerTarget = (v.MemberId ?? current?.MemberId) == s.Genesis.OwnerId;
                if (admin)
                {
                    if (ownerTarget && !owner) return false;
                }
                else
                {
                    if (v.MemberId != m || (current?.MemberId is { } cm && cm != m)) return false;
                    if (current is null && (v.Proof is not { } proof || !TeamCrypto.Verify(TeamDevice.ProofText(s.Genesis.TeamId, m, v.Id), proof, v.Key))) return false;
                }
                if (Newer(l, s)) { s.Devices[v.Id] = v; Stamp(l, s); }
                return true;
            }
            case "role":
                if (!admin) return false;
                return Apply(l, s, s.Roles, o => TeamRole.From(o), r => r.Id);
            case "client":
                if (!admin) return false;
                return Apply(l, s, s.Clients, o => Record<Client>(o, "client") is { } c ? Tag(c, s) : null, c => c.Id);
            case "project":
                if (!admin) return false;
                return Apply(l, s, s.Projects, o => Record<Project>(o, "project") is { } p ? Tag(p, s) : null, p => p.Id);
            case "assign":
            {
                var parts = l.Id.Split('_');
                if (parts.Length != 2 || !Guid.TryParse(parts[0], out var p) || !Guid.TryParse(parts[1], out var target)) return false;
                var mine = s.Access(m, p);
                if (!admin)
                {
                    if (mine != ProjectAccess.Manager || !s.Projects.ContainsKey(p) || s.IsAdmin(target)) return false;
                    if (s.Assigns.TryGetValue(l.Id, out var cur) && cur.Access == ProjectAccess.Manager && target != m) return false;
                }
                if (l.Del)
                {
                    if (Newer(l, s)) { s.Assigns.Remove(l.Id); Stamp(l, s); }
                    return true;
                }
                if (l.Rec is null || TeamAssign.From(l.Rec) is not { } v || v.ProjectId != p || v.MemberId != target) return false;
                if (!admin && v.Access == ProjectAccess.Manager && target != m) return false;
                if (Newer(l, s)) { s.Assigns[l.Id] = v; Stamp(l, s); }
                return true;
            }
            default:
                return false;
        }
    }

    static Client Tag(Client c, TeamState s) { c.TeamId = s.Genesis.TeamId; return c; }
    static Project Tag(Project p, TeamState s) { p.TeamId = s.Genesis.TeamId; return p; }

    static bool Apply<T>(TeamLine l, TeamState s, Dictionary<Guid, T> map, Func<JsonObject, T?> decode, Func<T, Guid> id) where T : class
    {
        if (!Guid.TryParse(l.Id, out var uuid)) return false;
        if (l.Del)
        {
            if (Newer(l, s)) { map.Remove(uuid); Stamp(l, s); }
            return true;
        }
        if (l.Rec is null || decode(l.Rec) is not { } v || id(v) != uuid) return false;
        if (Newer(l, s)) { map[uuid] = v; Stamp(l, s); }
        return true;
    }

    static TeamRejection Reject(TeamLine l, string reason) => new(l.Device, l.Seq, l.Kind, reason);

    static TeamRejection? ApplyTask(TeamLine l, TeamState s)
    {
        if (s.Signer(l) is not { } m) return Reject(l, "Signed by a device that is not approved");
        if (!Guid.TryParse(l.Id, out var uuid)) return Reject(l, "Bad id");
        s.Tasks.TryGetValue(uuid, out var current);
        if (l.Del)
        {
            if (!(s.IsManager(m, current?.ProjectId, l.T) || (current is null && s.IsAdmin(m)))) return Reject(l, "Only managers delete tasks");
            if (Newer(l, s)) { s.Tasks.Remove(uuid); Stamp(l, s); }
            return null;
        }
        if (l.Rec is null || Record<TaskItem>(l.Rec, "task") is not { } v || v.Id != uuid) return Reject(l, "Unreadable task");
        // With the team's setting on, contributors may add tasks; changing them stays with managers.
        // Judged now or when it was signed, so turning the setting off later keeps the tasks added before.
        var adding = current is null
            && ((s.Settings.ContributorsAddTasks && s.Access(m, v.ProjectId)?.CanLog() == true)
                || (s.ContributorsAddTasksAt(l.T) && s.AccessAt(m, v.ProjectId, l.T)?.CanLog() == true));
        if (!s.IsManager(m, v.ProjectId, l.T) && !adding) return Reject(l, "Only managers change tasks");
        if (current is not null && current.ProjectId != v.ProjectId && !s.IsManager(m, current.ProjectId, l.T))
            return Reject(l, "Only managers of both projects move tasks");
        if (Newer(l, s)) { s.Tasks[uuid] = v; Stamp(l, s); }
        return null;
    }

    static TeamRejection? ApplySharedWork(TeamLine l, TeamState s)
    {
        if (s.Signer(l) is not { } m) return Reject(l, "Signed by a device that is not approved");
        if (!Guid.TryParse(l.Id, out var uuid)) return Reject(l, "Bad id");
        s.SharedWork.TryGetValue(uuid, out var current);
        if (current is not null && current.Organizer != m && !s.IsAdmin(m)) return Reject(l, "Only the person who logged it changes shared work");
        if (l.Del)
        {
            if (Newer(l, s)) { s.SharedWork.Remove(uuid); Stamp(l, s); }
            return null;
        }
        if (l.Rec is null || TeamSharedWork.From(l.Rec) is not { } v || v.Id != uuid) return Reject(l, "Unreadable shared work");
        if (v.Organizer != (current?.Organizer ?? m)) return Reject(l, "Shared work names another organizer");
        if (!(v.End > v.Start)) return Reject(l, "Shared work has no length");
        if (s.ProjectOfTask(v.TaskId) is not { } p || !s.CanLog(m, p, l.T)) return Reject(l, "Not a contributor on this project");
        // Logging only for others (without yourself) is for managers.
        if (!v.Attendees.Contains(v.Organizer) && !s.IsManager(m, p, l.T)) return Reject(l, "Only managers log shared work without taking part");
        if (s.IsLocked(v.Start, l.T)) return Reject(l, "Shared work is locked");
        if (Newer(l, s)) { s.SharedWork[uuid] = v; Stamp(l, s); }
        return null;
    }

    static TeamRejection? ApplyEntry(TeamLine l, TeamState s)
    {
        if (s.Signer(l) is not { } m) return Reject(l, "Signed by a device that is not approved");
        if (!Guid.TryParse(l.Id, out var uuid)) return Reject(l, "Bad id");
        var slot = TeamState.EntryKey(uuid, m);
        var stampKey = "entry:" + slot;
        s.Entries.TryGetValue(slot, out var current);
        bool Locked(TimeEntry e) => s.IsLocked(TeamJson.Seconds(e.Start), l.T);
        // An attendee's first copy of accepted shared work is judged by the lock when the shared work was
        // accepted, so someone who syncs after a lock was turned on still gets their time. Later edits are not.
        bool FromSharedWork(TimeEntry e)
        {
            if (current is not null) return false;
            var w = s.SharedWork.Values.FirstOrDefault(x => TeamSharedWork.EntryId(x.Id, m) == uuid);
            if (w is null || !w.Attendees.Contains(m) || w.TaskId != e.TaskId || w.Start != TeamJson.Seconds(e.Start)
                || e.End is not { } end || w.End != TeamJson.Seconds(end)
                || !s.Stamps.TryGetValue("shared:" + GuidText.Lower(w.Id), out var accepted)) return false;
            return !s.IsLocked(TeamJson.Seconds(e.Start), accepted.T);
        }
        if (l.Del)
        {
            if (current is not null && Locked(current)) return Reject(l, "Entry is locked");
            if (Newer(l, s, stampKey)) { s.Entries.Remove(slot); Stamp(l, s, stampKey); }
            return null;
        }
        if (l.Rec is null || Record<TimeEntry>(l.Rec, "entry") is not { } v || v.Id != uuid) return Reject(l, "Unreadable entry");
        if (v.MemberId != m) return Reject(l, "Entry names another person");
        if (s.ProjectOfTask(v.TaskId) is not { } p) return Reject(l, "Unknown task");
        if (!s.CanLog(m, p, l.T)) return Reject(l, "Not a contributor on this project");
        if ((Locked(v) && !FromSharedWork(v)) || (current is not null && Locked(current))) return Reject(l, "Entry is locked");
        v.Diary = "";
        v.Rating = null;
        if (Newer(l, s, stampKey)) { s.Entries[slot] = v; Stamp(l, s, stampKey); }
        return null;
    }
}
