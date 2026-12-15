using System.Security.Cryptography;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace TimeCraft.Core.Tests;

/// <summary>The same cases as tests/TeamRegression.swift on the Mac.</summary>
public class TeamCoreTests
{
    sealed class Dev
    {
        public string Id { get; } = Guid.NewGuid().ToString("D");
        public ECDsa Key { get; } = TeamCrypto.NewKey();
        public string Pub => TeamCrypto.PublicKeyString(Key);
        public int Seq;

        public TeamLine Line(Guid? member, string kind, string id, double t, JsonObject? rec)
        {
            var f = new JsonObject { ["d"] = Id, ["k"] = kind, ["id"] = id, ["t"] = t };
            if (member is { } m) f["m"] = GuidText.Lower(m);
            if (rec is not null) f["rec"] = rec; else f["del"] = true;
            var env = TeamCrypto.Envelope(TeamCrypto.Payload(f), Key);
            var opened = TeamCrypto.Open(env)!.Value;
            Assert.True(TeamCrypto.Verify(opened.Payload, opened.Sig, Pub));
            Seq++;
            return TeamLine.From(opened.Fields, Id, Pub, Seq)!;
        }
    }

    static JsonObject J<T>(T v) => (JsonObject)JsonSerializer.SerializeToNode(v, TcJson.Options)!;
    static string L(Guid g) => GuidText.Lower(g);
    static DateTimeOffset At(double s) => DateTimeOffset.UnixEpoch.AddSeconds(s);

    [Fact]
    public void Signatures_verify_and_reject_changes()
    {
        using var k = TeamCrypto.NewKey();
        var p = "{\"a\":1}";
        var sig = TeamCrypto.Sign(p, k);
        Assert.True(TeamCrypto.Verify(p, sig, TeamCrypto.PublicKeyString(k)));
        Assert.False(TeamCrypto.Verify("{\"a\":2}", sig, TeamCrypto.PublicKeyString(k)));
        using var other = TeamCrypto.NewKey();
        Assert.False(TeamCrypto.Verify(p, sig, TeamCrypto.PublicKeyString(other)));
        Assert.Matches("^[0-9A-F]{4}-[0-9A-F]{4}$", TeamCrypto.ShortCode(TeamCrypto.PublicKeyString(k)));
    }

    sealed class World
    {
        public Dev Owner = new(), NokDev = new(), ArtDev = new(), Stranger = new(), NokPhone = new(), MintDev = new();
        public Guid OwnerId = Guid.NewGuid(), NokId = Guid.NewGuid(), ArtId = Guid.NewGuid(), MintId = Guid.NewGuid();
        public TeamGenesis G;
        public Project Project = new() { Name = "Website" }, Other = new() { Name = "Logo" };
        public TaskItem Task, OtherTask;
        public TeamRole Designer = new() { Name = "Designer" };
        public TimeEntry Entry, Forged, StrangerEntry, OwnerEntry, OffProject;
        public Dev Victim = new();
        public List<TeamLine> Lines = [];

        public World()
        {
            G = new TeamGenesis(Guid.NewGuid(), "Studio", OwnerId, "Owner", Owner.Id, "Mac", Owner.Pub, 1);
            Task = new TaskItem { ProjectId = Project.Id, Name = "Wireframes" };
            OtherTask = new TaskItem { ProjectId = Other.Id, Name = "Icons" };
            var nok = new TeamMember { Id = NokId, Name = "Nok" };
            var art = new TeamMember { Id = ArtId, Name = "Art", Level = TeamLevel.Admin };
            var mint = new TeamMember { Id = MintId, Name = "Mint", Level = TeamLevel.Viewer };
            Lines.Add(Owner.Line(OwnerId, "project", L(Project.Id), 10, J(Project)));
            Lines.Add(Owner.Line(OwnerId, "project", L(Other.Id), 10.5, J(Other)));
            Lines.Add(Owner.Line(OwnerId, "role", L(Designer.Id), 11, Designer.ToJson()));
            Lines.Add(Owner.Line(OwnerId, "task", L(Task.Id), 12, J(Task)));
            Lines.Add(Owner.Line(OwnerId, "member", L(NokId), 13, nok.ToJson()));
            Lines.Add(Owner.Line(OwnerId, "device", NokDev.Id, 14, new TeamDevice { Id = NokDev.Id, MemberId = NokId, Key = NokDev.Pub, Name = "Nok's PC" }.ToJson()));
            var a = new TeamAssign { ProjectId = Project.Id, MemberId = NokId, Access = ProjectAccess.Contributor, RoleId = Designer.Id };
            Lines.Add(Owner.Line(OwnerId, "assign", a.Id, 15, a.ToJson()));
            Lines.Add(Owner.Line(OwnerId, "task", L(OtherTask.Id), 16, J(OtherTask)));
            Lines.Add(Owner.Line(OwnerId, "member", L(ArtId), 100, art.ToJson()));
            Lines.Add(Owner.Line(OwnerId, "device", ArtDev.Id, 101, new TeamDevice { Id = ArtDev.Id, MemberId = ArtId, Key = ArtDev.Pub, Name = "Art" }.ToJson()));
            Lines.Add(ArtDev.Line(ArtId, "member", L(MintId), 49, mint.ToJson()));
            Lines.Add(ArtDev.Line(ArtId, "device", MintDev.Id, 50, new TeamDevice { Id = MintDev.Id, MemberId = MintId, Key = MintDev.Pub, Name = "Mint" }.ToJson()));

            Entry = new TimeEntry { TaskId = Task.Id, Start = At(1000), End = At(4600), Note = "draft", MemberId = NokId, RoleId = Designer.Id, Diary = "private" };
            Lines.Add(NokDev.Line(NokId, "entry", L(Entry.Id), 200, J(Entry)));
            Forged = new TimeEntry { TaskId = Task.Id, Start = At(1000), End = At(90000), MemberId = OwnerId };
            Lines.Add(NokDev.Line(NokId, "entry", L(Forged.Id), 201, J(Forged)));
            var renamed = J(Project);
            renamed["name"] = "Hacked";
            Lines.Add(NokDev.Line(NokId, "project", L(Project.Id), 202, renamed));
            StrangerEntry = new TimeEntry { TaskId = Task.Id, Start = At(1000), End = At(4600), MemberId = NokId };
            Lines.Add(Stranger.Line(NokId, "entry", L(StrangerEntry.Id), 203, J(StrangerEntry)));
            OwnerEntry = new TimeEntry { TaskId = Task.Id, Start = At(2000), End = At(2600), MemberId = OwnerId };
            Lines.Add(Owner.Line(OwnerId, "entry", L(OwnerEntry.Id), 300, J(OwnerEntry)));
            var takeover = J(OwnerEntry);
            takeover["memberID"] = GuidText.Upper(NokId);
            takeover["end"] = TcJson.FormatDate(At(99999));
            Lines.Add(NokDev.Line(NokId, "entry", L(OwnerEntry.Id), 5, takeover));
            Lines.Add(NokDev.Line(NokId, "entry", L(OwnerEntry.Id), 400, null));
            OffProject = new TimeEntry { TaskId = OtherTask.Id, Start = At(5000), End = At(5600), MemberId = NokId };
            Lines.Add(NokDev.Line(NokId, "entry", L(OffProject.Id), 210, J(OffProject)));
            var phone = new TeamDevice { Id = NokPhone.Id, MemberId = NokId, Key = NokPhone.Pub, Name = "Phone",
                                         Proof = TeamCrypto.Sign(TeamDevice.ProofText(G.TeamId, NokId, NokPhone.Id), NokPhone.Key) };
            Lines.Add(NokDev.Line(NokId, "device", NokPhone.Id, 220, phone.ToJson()));
            Lines.Add(NokDev.Line(NokId, "device", Victim.Id, 221, new TeamDevice { Id = Victim.Id, MemberId = NokId, Key = Victim.Pub, Name = "Not mine" }.ToJson()));
        }
    }

    [Fact]
    public void Genesis_is_self_signed()
    {
        var w = new World();
        var text = w.G.Encode(w.Owner.Key);
        Assert.Equal(w.G, TeamGenesis.Parse(text));
        Assert.Null(TeamGenesis.Parse(text.Replace("Studio", "Evil")));
    }

    [Fact]
    public void Fold_applies_permissions()
    {
        var w = new World();
        var s = TeamFold.Fold(w.G, w.Lines);
        Assert.Equal("Website", s.Projects[w.Project.Id].Name);
        Assert.Equal(w.G.TeamId, s.Projects[w.Project.Id].TeamId);
        var e = s.Entries[TeamState.EntryKey(w.Entry.Id, w.NokId)];
        Assert.Equal("", e.Diary);
        Assert.Equal(w.Designer.Id, e.RoleId);
        Assert.DoesNotContain(s.Entries.Values, x => x.Id == w.Forged.Id || x.Id == w.StrangerEntry.Id || x.Id == w.OffProject.Id);
        Assert.Equal(w.OwnerEntry.End, s.Entries[TeamState.EntryKey(w.OwnerEntry.Id, w.OwnerId)].End);
        Assert.False(s.Entries.ContainsKey(TeamState.EntryKey(w.OwnerEntry.Id, w.NokId)));
        Assert.Equal(TeamLevel.Viewer, s.Members[w.MintId].Level);
        Assert.Equal(w.MintId, s.Devices[w.MintDev.Id].MemberId);
        Assert.Equal(w.NokId, s.Devices[w.NokPhone.Id].MemberId);
        Assert.False(s.Devices.ContainsKey(w.Victim.Id));
        Assert.Equal(ProjectAccess.Contributor, s.Access(w.NokId, w.Project.Id));
        Assert.Null(s.Access(w.NokId, w.Other.Id));
        Assert.Equal(ProjectAccess.Manager, s.Access(w.ArtId, w.Other.Id));
    }

    [Fact]
    public void Fold_does_not_depend_on_line_order()
    {
        var w = new World();
        var s = TeamFold.Fold(w.G, w.Lines);
        var rnd = new Random(7);
        for (var i = 0; i < 5; i++)
        {
            var t = TeamFold.Fold(w.G, w.Lines.OrderBy(_ => rnd.Next()));
            Assert.Equal(s.Entries.Keys.Order(), t.Entries.Keys.Order());
            Assert.Equal(s.Devices.Keys.Order(), t.Devices.Keys.Order());
            Assert.Equal(s.Members.Keys.Order(), t.Members.Keys.Order());
            Assert.Equal(s.Rejected.Count, t.Rejected.Count);
        }
    }

    [Fact]
    public void Managers_contributors_and_viewers()
    {
        var w = new World();
        var more = w.Lines.ToList();
        var mgr = new TeamAssign { ProjectId = w.Other.Id, MemberId = w.NokId, Access = ProjectAccess.Manager };
        more.Add(w.Owner.Line(w.OwnerId, "assign", mgr.Id, 500, mgr.ToJson()));
        var mintC = new TeamAssign { ProjectId = w.Other.Id, MemberId = w.MintId, Access = ProjectAccess.Contributor };
        more.Add(w.NokDev.Line(w.NokId, "assign", mintC.Id, 501, mintC.ToJson()));
        var mintM = new TeamAssign { ProjectId = w.Other.Id, MemberId = w.MintId, Access = ProjectAccess.Manager };
        more.Add(w.NokDev.Line(w.NokId, "assign", mintM.Id, 502, mintM.ToJson()));
        var self = new TeamAssign { ProjectId = w.Project.Id, MemberId = w.NokId, Access = ProjectAccess.Manager };
        more.Add(w.NokDev.Line(w.NokId, "assign", self.Id, 503, self.ToJson()));
        var m2 = TeamFold.Fold(w.G, more);
        Assert.Equal(ProjectAccess.Contributor, m2.Assigns[mintC.Id].Access);
        Assert.Equal(ProjectAccess.Contributor, m2.Access(w.NokId, w.Project.Id));
        var task = new TaskItem { ProjectId = w.Other.Id, Name = "Review" };
        more.Add(w.NokDev.Line(w.NokId, "task", L(task.Id), 600, J(task)));
        var viewerEntry = new TimeEntry { TaskId = task.Id, Start = At(7000), End = At(7600), MemberId = w.MintId };
        more.Add(w.MintDev.Line(w.MintId, "entry", L(viewerEntry.Id), 601, J(viewerEntry)));
        var m3 = TeamFold.Fold(w.G, more);
        Assert.True(m3.Tasks.ContainsKey(task.Id));
        Assert.DoesNotContain(m3.Entries.Values, x => x.Id == viewerEntry.Id);
    }

    [Fact]
    public void Removal_keeps_earlier_time_and_owner_stays_owner()
    {
        var w = new World();
        var later = w.Lines.ToList();
        later.Add(w.Owner.Line(w.OwnerId, "member", L(w.NokId), 1000, new TeamMember { Id = w.NokId, Name = "Nok", Level = TeamLevel.Removed }.ToJson()));
        var after = J(w.Entry);
        var afterId = Guid.NewGuid();
        after["id"] = GuidText.Upper(afterId);
        later.Add(w.NokDev.Line(w.NokId, "entry", L(afterId), 1001, after));
        later.Add(w.ArtDev.Line(w.ArtId, "member", L(w.OwnerId), 1002, new TeamMember { Id = w.OwnerId, Name = "Owner", Level = TeamLevel.Viewer }.ToJson()));
        var r = TeamFold.Fold(w.G, later);
        Assert.True(r.Entries.ContainsKey(TeamState.EntryKey(w.Entry.Id, w.NokId)));
        Assert.False(r.Entries.ContainsKey(TeamState.EntryKey(afterId, w.NokId)));
        Assert.Equal(TeamLevel.Owner, r.Members[w.OwnerId].Level);
    }

    [Fact]
    public void Lock_period_and_visibility()
    {
        var w = new World();
        var locked = w.Lines.ToList();
        locked.Add(w.Owner.Line(w.OwnerId, "team", L(w.G.TeamId), 700, new TeamSettings { Name = "Studio", LockDays = 7 }.ToJson()));
        var edit = J(w.Entry);
        edit["note"] = "changed much later";
        locked.Add(w.NokDev.Line(w.NokId, "entry", L(w.Entry.Id), 1000 + 30 * 86400, edit));
        Assert.Equal("draft", TeamFold.Fold(w.G, locked).Entries[TeamState.EntryKey(w.Entry.Id, w.NokId)].Note);

        var vis = w.Lines.ToList();
        vis.Add(w.Owner.Line(w.OwnerId, "team", L(w.G.TeamId), 700, new TeamSettings { Name = "Studio", MembersSeeAll = false }.ToJson()));
        var v = TeamFold.Fold(w.G, vis);
        Assert.All(v.VisibleEntries(w.NokId), e => Assert.Equal(w.NokId, e.MemberId));
        Assert.Equal(v.Entries.Count, v.VisibleEntries(w.OwnerId).Count());
    }
}
