using System.Text;
using System.Text.Json.Nodes;

namespace TimeCraft.Core.Tests;

/// <summary>Two computers working through one shared team folder, with the same rules as the Mac's TeamSpace.</summary>
public class TeamSpaceTests : IDisposable
{
    readonly string root = Path.Combine(Path.GetTempPath(), "tc-teamspace-" + Guid.NewGuid().ToString("N"));
    string Shared => Path.Combine(root, "cloud");

    public TeamSpaceTests()
    {
        Directory.CreateDirectory(Shared);
        // Other test classes leave the shared clock stopped; team lines need real, moving time.
        Clock.Now = () => DateTimeOffset.UtcNow;
    }
    public void Dispose() { try { Directory.Delete(root, true); } catch (IOException) { } }

    DataStore NewStore(string name)
    {
        var s = new DataStore(Path.Combine(root, name));
        s.Load();
        return s;
    }

    sealed record Pair(DataStore OwnerStore, TeamSpace Owner, DataStore NokStore, TeamSpace Nok, Project Project, TaskItem Task);

    Pair Setup()
    {
        var a = NewStore("owner");
        var project = new Project { Name = "Website" };
        var task = new TaskItem { Name = "Design", ProjectId = project.Id };
        var personal = new Project { Name = "Private" };
        var personalTask = new TaskItem { Name = "Mine", ProjectId = personal.Id };
        a.Data.Projects.AddRange([project, personal]);
        a.Data.Tasks.AddRange([task, personalTask]);
        a.Data.Entries.Add(new TimeEntry { TaskId = task.Id, Start = At(100), End = At(200), Note = "draft", Diary = "private words" });
        a.Data.Entries.Add(new TimeEntry { TaskId = personalTask.Id, Start = At(300), End = At(400) });
        a.Save();

        var owner = TeamSpace.Create(a, new NoKeyProtection(), "Studio", "Owner", Shared, "Owner PC", "m1");
        owner.SyncNow();
        Assert.True(owner.IsAdmin);
        owner.Share(project.Id);

        var b = NewStore("nok");
        var nok = TeamSpace.Join(b, new NoKeyProtection(), Shared, "Nok", null, "Nok PC", "m2");
        nok.SyncNow();
        Assert.Null(nok.Me);
        owner.SyncNow();
        var req = Assert.Single(owner.OpenRequests);
        Assert.Equal(nok.MyCode, req.Code);
        var member = new TeamMember { Id = Guid.NewGuid(), Name = "Nok", Level = TeamLevel.Member };
        owner.Approve(req, member, [new TeamAssign { ProjectId = project.Id, MemberId = member.Id, Access = ProjectAccess.Contributor }]);
        nok.SyncNow();
        Assert.Equal(member.Id, nok.Me);
        return new Pair(a, owner, b, nok, project, task);
    }

    static DateTimeOffset At(double s) => DateTimeOffset.UnixEpoch.AddSeconds(1_800_000_000 + s);

    [Fact]
    public void Team_records_stay_out_of_data_json_and_personal_sync()
    {
        var p = Setup();
        var dataJson = File.ReadAllText(p.OwnerStore.FilePath);
        Assert.DoesNotContain(GuidText.Upper(p.Project.Id), dataJson, StringComparison.OrdinalIgnoreCase);
        Assert.Contains("Private", dataJson);
        var mine = Path.Combine(p.OwnerStore.Folder, "teams", GuidText.Lower(p.Owner.Id), "mine.json");
        Assert.Contains("private words", File.ReadAllText(mine)); // the diary stays on this computer
        Assert.DoesNotContain(RecordSync.Records(p.OwnerStore.Data, shareDiary: true), r => r.Id == GuidText.Lower(p.Project.Id));
        foreach (var f in Directory.GetFiles(Path.Combine(Shared, TeamFolder.Name, "log")))
            Assert.DoesNotContain("private words", File.ReadAllText(f));

        // A fresh launch merges the team slice back in.
        var again = NewStore("owner");
        Assert.Contains(again.Data.Projects, x => x.Id == p.Project.Id && x.TeamId == p.Owner.Id);
        Assert.Contains(again.Data.Entries, e => e.Diary == "private words");
    }

    [Fact]
    public void Members_log_time_and_see_only_their_own_entries_locally()
    {
        var p = Setup();
        Assert.Contains(p.NokStore.Data.Projects, x => x.Id == p.Project.Id);
        Assert.DoesNotContain(p.NokStore.Data.Projects, x => x.Name == "Private");
        Assert.Empty(p.NokStore.Data.Entries); // the owner's hours are in the team, not in Nok's own data

        var e = new TimeEntry { TaskId = p.Task.Id, Start = At(1000), End = At(1600), Note = "header" };
        p.NokStore.Data.Entries.Add(e);
        p.NokStore.Save();
        p.Nok.SyncNow();
        Assert.Null(p.Nok.LastError);
        Assert.Equal(p.Nok.Me, p.NokStore.Data.Entries.Single().MemberId);

        p.Owner.SyncNow();
        var team = p.Owner.Team!;
        Assert.True(team.Entries.ContainsKey(TeamState.EntryKey(e.Id, p.Nok.Me!.Value)));
        Assert.DoesNotContain(p.OwnerStore.Data.Entries, x => x.Id == e.Id);

        // A contributor cannot rename the project: the change is undone on the next sync.
        p.NokStore.Data.Projects.Single(x => x.Id == p.Project.Id).Name = "Hijacked";
        p.NokStore.Save();
        Assert.False(p.Nok.CanChangeProjects);
        Assert.False(p.Nok.CanChangeTasks(p.Project.Id));
        Assert.True(p.Owner.CanChangeProjects);
        p.Nok.SyncNow();
        Assert.Equal(1, p.Nok.LastReverted);
        Assert.StartsWith(p.Nok.Name + ":", p.Nok.LastError);
        Assert.Equal("Website", p.NokStore.Data.Projects.Single(x => x.Id == p.Project.Id).Name);
        p.Nok.SyncNow();
        Assert.Equal(0, p.Nok.LastReverted);
        p.Owner.SyncNow();
        Assert.Equal("Website", p.Owner.Team!.Projects[p.Project.Id].Name);
    }

    [Fact]
    public void Timers_on_team_tasks_carry_member_and_role_and_reports_group_by_source_and_role()
    {
        var p = Setup();
        var role = new TeamRole { Name = "Designer", ColorHex = "#EC4899", HourlyRate = 600 };
        p.Owner.Save(role);
        var a = p.Owner.Team!.Assigns[TeamAssign.Key(p.Project.Id, p.Nok.Me!.Value)];
        p.Owner.Save(new TeamAssign { ProjectId = a.ProjectId, MemberId = a.MemberId, Access = a.Access, RoleId = role.Id });
        p.Nok.SyncNow();
        var mgr = new TeamManager(p.NokStore, new NoKeyProtection(), "m2");
        var tr = new Tracker(p.NokStore) { Teams = mgr };
        var personal = new Project { Name = "Home" };
        var ptask = new TaskItem { Name = "Read", ProjectId = personal.Id };
        tr.Upsert(personal); tr.Upsert(ptask);
        var e = tr.Start(p.Task.Id, At(7000))!;
        tr.Stop(e.Id, At(7600), prompt: false);
        var pe = tr.Start(ptask.Id, At(8000))!;
        tr.Stop(pe.Id, At(8300), prompt: false);
        Assert.Equal(p.Nok.Me, e.MemberId);
        Assert.Equal(role.Id, e.RoleId);
        Assert.Null(pe.MemberId);
        // The role's own rate wins in the normal entry totals too (10 minutes at 600/h), as in the team's reports.
        Assert.Equal(100, tr.Amount(e), 6);
        Assert.Equal(0, tr.Amount(pe), 6);
        var parts = tr.ReportDays(tr.Data.Entries, null);
        var bySource = tr.BuildRows(parts, ReportGrouping.Source);
        Assert.Equal(["Personal", "Studio"], bySource.Select(r => r.Name));
        var byRole = tr.BuildRows(parts, ReportGrouping.Role);
        Assert.Contains(byRole, r => r.Name == "Designer" && r.Seconds == 600);
        Assert.Single(tr.Filtered(new EntryFilter { Source = "personal", Range = new RangeSelection { Preset = RangePreset.All } }));
        Assert.Single(tr.Filtered(new EntryFilter { Source = GuidText.Lower(p.Owner.Id), Range = new RangeSelection { Preset = RangePreset.All } }));
        // After leaving that team, a filter still set to it shows everything instead of nothing.
        tr.Teams = null;
        Assert.Equal(2, tr.Filtered(new EntryFilter { Source = GuidText.Lower(p.Owner.Id), Range = new RangeSelection { Preset = RangePreset.All } }).Count);
    }

    [Fact]
    public void A_rewritten_log_is_ignored_and_reported()
    {
        var p = Setup();
        var file = Path.Combine(Shared, TeamFolder.Name, "log", p.Nok.State.DeviceId + ".jsonl");
        p.NokStore.Data.Entries.Add(new TimeEntry { TaskId = p.Task.Id, Start = At(2000), End = At(2100) });
        p.NokStore.Save();
        p.Nok.SyncNow();
        p.Owner.SyncNow();
        var before = p.Owner.Team!.Entries.Count;
        File.WriteAllText(file, File.ReadAllText(file).Replace("\n", "\n\n").Replace("a", "b")); // rewritten in place
        p.Owner.SyncNow();
        Assert.Contains(p.Owner.Problems(), x => x.Contains("rewritten") || x.Contains("shorter"));
        Assert.Equal(before, p.Owner.Team!.Entries.Count);
    }

    [Fact]
    public void Leaving_can_keep_my_hours_as_personal_records()
    {
        var p = Setup();
        p.NokStore.Data.Entries.Add(new TimeEntry { TaskId = p.Task.Id, Start = At(3000), End = At(3600) });
        p.NokStore.Save();
        p.Nok.SyncNow();
        var mgr = new TeamManager(p.NokStore, new NoKeyProtection(), "m2");
        var s = Assert.Single(mgr.Spaces);
        mgr.Leave(s, keepMine: true);
        var kept = Assert.Single(p.NokStore.Data.Entries);
        Assert.Null(kept.MemberId);
        Assert.All(p.NokStore.Data.Projects, x => Assert.Null(x.TeamId));
        Assert.Contains("Website (Studio)", File.ReadAllText(p.NokStore.FilePath));
        Assert.Empty(new TeamManager(p.NokStore, new NoKeyProtection(), "m2").Spaces);
    }

    static int Deletions(string shared) =>
        TeamFolder.Read(TeamFolder.For(shared)) is { } r ? r.Lines.Count(l => l.Del) : -1;

    static TeamState Folded(string shared)
    {
        var r = TeamFolder.Read(TeamFolder.For(shared))!;
        return TeamFold.Fold(r.Genesis, r.Lines);
    }

    [Theory]
    [InlineData("corrupt")]
    [InlineData("missing")]
    [InlineData("empty-object")]
    [InlineData("empty-lists")]
    public void An_unreadable_or_missing_local_copy_is_rebuilt_and_deletes_nothing(string how)
    {
        var p = Setup();
        p.OwnerStore.Save();
        var mine = Path.Combine(p.Owner.Dir, "mine.json");
        Assert.True(File.Exists(mine));
        if (how == "missing") File.Delete(mine);
        else File.WriteAllText(mine, how switch { "corrupt" => "broken", "empty-object" => "{}", _ => """{"projects":[],"tasks":[],"entries":[]}""" });

        // Restart.
        var store = new DataStore(p.OwnerStore.Folder);
        store.Load();
        Assert.False(store.LoadFailed);
        Assert.DoesNotContain(store.Data.Projects, x => x.Id == p.Project.Id);
        var mgr = new TeamManager(store, new NoKeyProtection(), "m1");
        var space = Assert.Single(mgr.Spaces);
        Assert.True(space.NeedsRecovery);
        store.Save();   // an unrelated save must not hide the damage
        Assert.True(space.NeedsRecovery);
        if (how != "missing") Assert.Single(Directory.GetFiles(space.Dir, "mine.json.unreadable-*"));

        Assert.True(space.SyncNow());
        Assert.Equal(0, Deletions(Shared));
        Assert.Contains(store.Data.Projects, x => x.Id == p.Project.Id);
        Assert.Single(store.Data.Entries, e => e.Note == "draft");
        Assert.False(space.NeedsRecovery);
        Assert.True(File.Exists(mine));
        Assert.Contains("rebuilt", space.LastError);
        p.Nok.SyncNow();
        Assert.Contains(p.NokStore.Data.Projects, x => x.Id == p.Project.Id);
    }

    [Fact]
    public void An_edit_that_cannot_be_written_is_kept_and_sent_later()
    {
        var p = Setup();
        var log = Path.Combine(TeamFolder.For(Shared), "log");
        var e = p.OwnerStore.Data.Entries.Single(x => x.Note == "draft");
        Directory.Move(log, log + "-away");
        File.WriteAllText(log, "unavailable");
        e.Note = "after";
        p.OwnerStore.Save();
        Assert.False(p.Owner.SyncNow());
        Assert.True(p.Owner.LastPushFailed);
        Assert.Equal("after", p.OwnerStore.Data.Entries.Single(x => x.Id == e.Id).Note);
        File.Delete(log);
        Directory.Move(log + "-away", log);
        Assert.True(p.Owner.SyncNow());
        Assert.Equal("after", p.OwnerStore.Data.Entries.Single(x => x.Id == e.Id).Note);
        Assert.Contains(Folded(Shared).Entries.Values, x => x.Note == "after");
    }

    [Fact]
    public void A_failed_move_keeps_the_project_personal_and_a_retry_moves_it_once()
    {
        var p = Setup();
        var extra = new Project { Name = "Move me" };
        var t = new TaskItem { Name = "Work", ProjectId = extra.Id };
        p.OwnerStore.Data.Projects.Add(extra);
        p.OwnerStore.Data.Tasks.Add(t);
        p.OwnerStore.Data.Entries.Add(new TimeEntry { TaskId = t.Id, Start = At(5000), End = At(5600) });
        p.OwnerStore.Save();
        var log = Path.Combine(TeamFolder.For(Shared), "log");
        Directory.Move(log, log + "-away");
        File.WriteAllText(log, "unavailable");
        Assert.Throws<InvalidOperationException>(() => p.Owner.Share(extra.Id));
        Assert.Null(p.OwnerStore.Data.Projects.Single(x => x.Id == extra.Id).TeamId);
        Assert.Single(p.OwnerStore.Data.Entries, e => e.TaskId == t.Id);
        File.Delete(log);
        Directory.Move(log + "-away", log);
        p.Owner.Share(extra.Id);
        Assert.Equal(p.Owner.Id, p.OwnerStore.Data.Projects.Single(x => x.Id == extra.Id).TeamId);
        Assert.Single(p.OwnerStore.Data.Entries, e => e.TaskId == t.Id);
        Assert.True(Folded(Shared).Projects.ContainsKey(extra.Id));
    }

    [Fact]
    public void Leaving_while_timing_stops_the_team_timer_and_kept_hours_keep_their_rate()
    {
        var p = Setup();
        var role = new TeamRole { Name = "Designer", ColorHex = "#EC4899", HourlyRate = 600 };
        p.Owner.Save(role);
        var a = p.Owner.Team!.Assigns[TeamAssign.Key(p.Project.Id, p.Nok.Me!.Value)];
        p.Owner.Save(new TeamAssign { ProjectId = a.ProjectId, MemberId = a.MemberId, Access = a.Access, RoleId = role.Id });
        p.Nok.SyncNow();
        var mgr = new TeamManager(p.NokStore, new NoKeyProtection(), "m2");
        var tr = new Tracker(p.NokStore) { Teams = mgr };
        var done = tr.Start(p.Task.Id, At(1000))!;
        tr.Stop(done.Id, At(4600), prompt: false);        // one hour as Designer
        tr.Start(p.Task.Id, Clock.Now().AddMinutes(-5));  // still running
        p.NokStore.Save();
        var space = Assert.Single(mgr.Spaces);
        Assert.True(space.SyncNow());
        Assert.Contains(Folded(Shared).Entries.Values, e => e.IsRunning);

        mgr.Leave(space, keepMine: true);
        Assert.DoesNotContain(Folded(Shared).Entries.Values, e => e.IsRunning);
        Assert.Equal(0, Deletions(Shared));
        tr.Teams = null;
        var kept = p.NokStore.Data.Entries.Single(e => e.Start == At(1000));
        Assert.Null(kept.RoleId);
        Assert.Equal(600, tr.Amount(kept), 6);
    }

    [Fact]
    public void Team_totals_count_an_entry_across_midnight_once()
    {
        var p = Setup();
        var midnight = new DateTimeOffset(2026, 12, 14, 0, 0, 0, TimeSpan.FromHours(7));
        var e = p.OwnerStore.Data.Entries.Single(x => x.Note == "draft");
        e.Start = midnight.AddMinutes(-30);
        e.End = midnight.AddMinutes(30);
        p.OwnerStore.Data.Projects.Single(x => x.Id == p.Project.Id).DefaultHourlyRate = 600;
        p.OwnerStore.Save();
        p.Owner.SyncNow();
        var s = p.Owner.Team!;
        var me = p.Owner.Me!.Value;
        var now = midnight.AddHours(4);
        double seconds = 0, amount = 0;
        foreach (var start in new[] { midnight.AddDays(-1), midnight })
        {
            var day = (start, start.AddDays(1));
            var items = TeamReports.InRange(s, me, day, now);
            var part = items.Sum(x => TeamReports.Duration(x, s, now, day));
            Assert.Equal(1800, part, 6);
            seconds += part;
            amount += items.Sum(x => TeamReports.Amount(x, s, now, day));
            Assert.Equal(1800, TeamReports.Rows(items, s, TeamGrouping.People, now, day).Sum(r => r.Seconds), 6);
        }
        Assert.Equal(3600, seconds, 6);
        Assert.Equal(600, amount, 6);
        var week = (midnight.AddDays(-3), midnight.AddDays(4));
        Assert.Equal(3600, TeamReports.InRange(s, me, week, now).Sum(x => TeamReports.Duration(x, s, now, week)), 6);
    }

    [Fact]
    public void Shared_work_is_added_once_for_each_person_and_stays_deleted()
    {
        var p = Setup();
        var nokId = p.Nok.Me!.Value;
        p.Owner.LogSharedWork(p.Task.Id, At(5000), At(8600), "Off-site event", [nokId]);
        var w = Assert.Single(p.Owner.Team!.SharedWork.Values);
        var ownerEntry = TeamSharedWork.EntryId(w.Id, p.Owner.Me!.Value);
        Assert.Contains(p.OwnerStore.Data.Entries, e => e.Id == ownerEntry && e.Note == "Off-site event");
        Assert.Empty(p.Owner.SharedAdded);                 // no notice for your own shared work

        Assert.True(p.Nok.SyncNow());
        var mine = TeamSharedWork.EntryId(w.Id, nokId);
        var e = Assert.Single(p.NokStore.Data.Entries, x => x.Id == mine);
        Assert.Equal((At(5000), At(8600), nokId), (e.Start, e.End!.Value, e.MemberId!.Value));
        Assert.Single(p.Nok.SharedAdded);
        Assert.True(p.Nok.SyncNow());
        Assert.Single(p.NokStore.Data.Entries, x => x.Id == mine);
        p.Owner.SyncNow();
        Assert.Equal(2, p.Owner.Team!.Entries.Values.Count(x => x.Note == "Off-site event"));

        p.NokStore.Data.Entries.RemoveAll(x => x.Id == mine);
        p.NokStore.Save();
        Assert.True(p.Nok.SyncNow());
        Assert.True(p.Nok.SyncNow());
        Assert.DoesNotContain(p.NokStore.Data.Entries, x => x.Id == mine);
        // A second computer of Nok's would not add it again either: the deletion is in the folder.
        Assert.Contains(Folded(Shared).Stamps.Keys, k => k == "entry:" + TeamState.EntryKey(mine, nokId));
    }

    [Fact]
    public void Contributors_add_tasks_only_when_the_team_allows_it()
    {
        var p = Setup();
        var t1 = new TaskItem { Name = "Site visit", ProjectId = p.Project.Id };
        p.NokStore.Data.Tasks.Add(t1);
        p.NokStore.Save();
        p.Nok.SyncNow();
        Assert.False(Folded(Shared).Tasks.ContainsKey(t1.Id));
        Assert.False(p.Nok.CanAddTasks(p.Project.Id));

        p.Owner.Save(new TeamSettings { Name = "Studio", ContributorsAddTasks = true });
        p.Nok.SyncNow();
        Assert.True(p.Nok.CanAddTasks(p.Project.Id));
        Assert.False(p.Nok.CanChangeTasks(p.Project.Id));
        var t2 = new TaskItem { Name = "Government office", ProjectId = p.Project.Id };
        p.NokStore.Data.Tasks.Add(t2);
        p.NokStore.Data.Tasks.Single(x => x.Id == p.Task.Id).Name = "Renamed by Nok";
        p.NokStore.Save();
        p.Nok.SyncNow();
        var s = Folded(Shared);
        Assert.Equal("Government office", s.Tasks[t2.Id].Name);
        Assert.Equal("Design", s.Tasks[p.Task.Id].Name);
        Assert.Equal("Design", p.NokStore.Data.Tasks.Single(x => x.Id == p.Task.Id).Name);
    }

    [Fact]
    public void A_shared_entry_id_is_the_same_as_on_the_Mac()
    {
        Assert.Equal(Guid.Parse("dbcda4db-6281-4550-a731-b2d6df13dbc9"),
            TeamSharedWork.EntryId(Guid.Parse("11111111-2222-4333-8444-555555555555"), Guid.Parse("aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee")));
    }

    [Fact]
    public void Leaving_again_after_a_failed_try_still_stops_the_team_timer()
    {
        var p = Setup();
        var mgr = new TeamManager(p.NokStore, new NoKeyProtection(), "m2");
        var tr = new Tracker(p.NokStore) { Teams = mgr };
        tr.Start(p.Task.Id, Clock.Now().AddMinutes(-5));
        p.NokStore.Save();
        var space = Assert.Single(mgr.Spaces);
        Assert.True(space.SyncNow());
        var log = Path.Combine(TeamFolder.For(Shared), "log");
        Directory.Move(log, log + "-away");
        File.WriteAllText(log, "unavailable");
        Assert.Throws<InvalidOperationException>(() => mgr.Leave(space, keepMine: true));
        Assert.Single(mgr.Spaces);
        File.Delete(log);
        Directory.Move(log + "-away", log);
        mgr.Leave(space, keepMine: true);           // the timer is already stopped here
        Assert.Empty(mgr.Spaces);
        Assert.DoesNotContain(Folded(Shared).Entries.Values, e => e.IsRunning);
    }

    [Fact]
    public void Taking_access_away_keeps_earlier_tasks_and_time()
    {
        var p = Setup();
        var nokId = p.Nok.Me!.Value;
        p.Owner.Save(new TeamSettings { Name = "Studio", ContributorsAddTasks = true });
        p.Nok.SyncNow();
        var ev = new TaskItem { Name = "Event", ProjectId = p.Project.Id };
        p.NokStore.Data.Tasks.Add(ev);
        p.NokStore.Data.Entries.Add(new TimeEntry { TaskId = ev.Id, Start = At(6000), End = At(9600), Note = "setup" });
        p.NokStore.Save();
        Assert.True(p.Nok.SyncNow());
        Assert.Contains(Folded(Shared).Entries.Values, e => e.Note == "setup");

        p.Owner.Save(new TeamSettings { Name = "Studio", ContributorsAddTasks = false });
        p.Nok.SyncNow();
        var s = Folded(Shared);
        Assert.True(s.Tasks.ContainsKey(ev.Id));
        Assert.Contains(s.Entries.Values, e => e.Note == "setup" && e.MemberId == nokId);
        Assert.Contains(p.NokStore.Data.Tasks, t => t.Id == ev.Id);

        p.Owner.Remove(p.Owner.Team!.Assigns[TeamAssign.Key(p.Project.Id, nokId)]);
        p.Owner.SyncNow();
        Assert.Contains(p.Owner.Team!.Entries.Values, e => e.Note == "setup" && e.MemberId == nokId);
        Assert.True(p.Owner.Team!.Tasks.ContainsKey(ev.Id));
    }

    [Fact]
    public void Shared_work_past_the_lock_is_refused_and_announces_nothing()
    {
        var p = Setup();
        p.Owner.Save(new TeamSettings { Name = "Studio", LockDays = 7 });
        var start = Clock.Now().AddDays(-9);
        Assert.Throws<InvalidOperationException>(() => p.Owner.LogSharedWork(p.Task.Id, start, start.AddHours(1), "Trip", [p.Nok.Me!.Value]));
        Assert.Empty(p.Owner.Team!.SharedWork);
        p.Nok.SyncNow();
        Assert.Empty(p.Nok.SharedAdded);
    }

    [Fact]
    public void Managers_can_log_shared_work_for_others_only()
    {
        var p = Setup();
        var nokId = p.Nok.Me!.Value;
        var ownerId = p.Owner.Me!.Value;
        var start = Clock.Now().AddHours(-3);
        p.Owner.LogSharedWork(p.Task.Id, start, start.AddHours(1), "Government office", [nokId], includeMe: false);
        var w = Assert.Single(p.Owner.Team!.SharedWork.Values);
        Assert.Equal([nokId], w.Attendees);
        Assert.DoesNotContain(p.OwnerStore.Data.Entries, e => e.Id == TeamSharedWork.EntryId(w.Id, ownerId));
        p.Nok.SyncNow();
        Assert.Contains(p.NokStore.Data.Entries, e => e.Id == TeamSharedWork.EntryId(w.Id, nokId));

        // A contributor is always included.
        p.Nok.LogSharedWork(p.Task.Id, start, start.AddMinutes(30), "Errand", [ownerId], includeMe: false);
        var mine = p.Nok.Team!.SharedWork.Values.Single(x => x.Note == "Errand");
        Assert.Contains(nokId, mine.Attendees);
        Assert.Contains(ownerId, mine.Attendees);
    }

    [Fact]
    public void A_lock_turned_on_later_keeps_time_accepted_before()
    {
        var p = Setup();
        var start = Clock.Now().AddDays(-9);
        p.Owner.LogSharedWork(p.Task.Id, start, start.AddHours(1), "Backfill", [p.Nok.Me!.Value]);
        p.Nok.SyncNow();
        Assert.Equal(2, Folded(Shared).Entries.Values.Count(e => e.Note == "Backfill"));
        p.Owner.Save(new TeamSettings { Name = "Studio", LockDays = 7 });
        p.Nok.SyncNow();
        var s = Folded(Shared);
        Assert.Equal(2, s.Entries.Values.Count(e => e.Note == "Backfill"));
        Assert.Single(s.SharedWork);
        Assert.Contains(p.NokStore.Data.Entries, e => e.Note == "Backfill");
        // Later changes to it are locked.
        var mine = p.NokStore.Data.Entries.Single(e => e.Note == "Backfill");
        mine.Note = "changed after the lock";
        p.NokStore.Save();
        p.Nok.SyncNow();
        Assert.DoesNotContain(Folded(Shared).Entries.Values, e => e.Note == "changed after the lock");
    }

    [Fact]
    public void A_late_attendee_still_gets_shared_work_accepted_before_a_lock()
    {
        var p = Setup();
        var nokId = p.Nok.Me!.Value;
        var start = Clock.Now().AddDays(-9);
        p.Owner.LogSharedWork(p.Task.Id, start, start.AddHours(1), "W24", [nokId]);
        p.Owner.Save(new TeamSettings { Name = "Studio", LockDays = 7 });   // before Nok has synced
        Assert.True(p.Nok.SyncNow());
        var w = Assert.Single(p.Nok.Team!.SharedWork.Values);
        Assert.Contains(p.NokStore.Data.Entries, e => e.Id == TeamSharedWork.EntryId(w.Id, nokId));
        Assert.Equal(2, Folded(Shared).Entries.Values.Count(e => e.Note == "W24"));
        Assert.Equal(0, Deletions(Shared));
        // Its later edits are locked like any other old entry.
        p.NokStore.Data.Entries.Single(e => e.Id == TeamSharedWork.EntryId(w.Id, nokId)).Note = "W24 edited";
        p.NokStore.Save();
        p.Nok.SyncNow();
        Assert.DoesNotContain(Folded(Shared).Entries.Values, e => e.Note == "W24 edited");
    }

    [Fact]
    public void A_recovery_notice_stays_until_dismissed()
    {
        var p = Setup();
        p.OwnerStore.Save();
        File.WriteAllText(Path.Combine(p.Owner.Dir, "mine.json"), "{}");
        var store = new DataStore(p.OwnerStore.Folder);
        store.Load();
        var space = Assert.Single(new TeamManager(store, new NoKeyProtection(), "m1").Spaces);
        Assert.True(space.SyncNow());
        Assert.True(space.SyncNow());   // an automatic follow-up sync
        Assert.Contains("rebuilt", space.RecoveryNotice);
    }

    [Fact]
    public void An_offline_deletion_of_the_last_entry_survives_a_restart()
    {
        var p = Setup();
        var log = Path.Combine(TeamFolder.For(Shared), "log");
        Directory.Move(log, log + "-away");
        File.WriteAllText(log, "unavailable");
        p.OwnerStore.Data.Entries.RemoveAll(e => e.Note == "draft");
        p.OwnerStore.Data.Tasks.Single(t => t.Id == p.Task.Id).Name = "offline-edit";
        p.OwnerStore.Save();
        Assert.False(p.Owner.SyncNow());

        // Restart.
        var store = new DataStore(p.OwnerStore.Folder);
        store.Load();
        var mgr = new TeamManager(store, new NoKeyProtection(), "m1");
        var space = Assert.Single(mgr.Spaces);
        Assert.False(space.NeedsRecovery);
        Assert.Equal("offline-edit", store.Data.Tasks.Single(t => t.Id == p.Task.Id).Name);
        File.Delete(log);
        Directory.Move(log + "-away", log);
        Assert.True(space.SyncNow());
        var s = Folded(Shared);
        Assert.DoesNotContain(s.Entries.Values, e => e.Note == "draft");
        Assert.Equal("offline-edit", s.Tasks[p.Task.Id].Name);
        Assert.DoesNotContain(store.Data.Entries, e => e.Note == "draft");
    }

    [Fact]
    public void An_interrupted_save_keeps_the_last_complete_copy()
    {
        var p = Setup();
        var log = Path.Combine(TeamFolder.For(Shared), "log");
        Directory.Move(log, log + "-away");
        File.WriteAllText(log, "unavailable");
        var mine = Path.Combine(p.Owner.Dir, "mine.json");
        p.OwnerStore.Data.Tasks.Single(t => t.Id == p.Task.Id).Name = "saved-A";
        p.OwnerStore.Save();
        var copyA = File.ReadAllBytes(mine);
        Assert.Contains("\"format\":2", Encoding.UTF8.GetString(copyA));
        Assert.False(File.Exists(Path.Combine(p.Owner.Dir, TeamSlices.ChecksumFile)));
        p.OwnerStore.Data.Entries.Single(e => e.Note == "draft").Note = "pending-B";
        p.OwnerStore.Save();
        Assert.False(p.Owner.SyncNow());
        // The machine stops before the second write is renamed into place: the first copy is what is left.
        File.WriteAllBytes(mine, copyA);

        var store = new DataStore(p.OwnerStore.Folder);
        store.Load();
        var space = Assert.Single(new TeamManager(store, new NoKeyProtection(), "m1").Spaces);
        Assert.False(space.NeedsRecovery);
        Assert.Equal("saved-A", store.Data.Tasks.Single(t => t.Id == p.Task.Id).Name);
        File.Delete(log);
        Directory.Move(log + "-away", log);
        Assert.True(space.SyncNow());
        Assert.Equal("saved-A", Folded(Shared).Tasks[p.Task.Id].Name);
        Assert.Equal(0, Deletions(Shared));
    }

    [Fact]
    public void A_copy_changed_after_it_was_written_is_rebuilt()
    {
        var p = Setup();
        p.OwnerStore.Save();
        var mine = Path.Combine(p.Owner.Dir, "mine.json");
        var o = JsonNode.Parse(File.ReadAllBytes(mine))!.AsObject();
        o["payload"] = """{"projects":[],"tasks":[],"entries":[]}""";   // checksum left as it was
        File.WriteAllText(mine, o.ToJsonString());
        var store = new DataStore(p.OwnerStore.Folder);
        store.Load();
        var space = Assert.Single(new TeamManager(store, new NoKeyProtection(), "m1").Spaces);
        Assert.True(space.NeedsRecovery);
        Assert.True(space.SyncNow());
        Assert.Equal(0, Deletions(Shared));
        Assert.Contains(store.Data.Projects, x => x.Id == p.Project.Id);
    }

    [Fact]
    public void An_owner_leaving_does_not_delete_the_team_records()
    {
        var p = Setup();
        p.NokStore.Data.Entries.Add(new TimeEntry { TaskId = p.Task.Id, Start = At(3000), End = At(3600) });
        p.NokStore.Save();
        p.Nok.SyncNow();
        var mgr = new TeamManager(p.OwnerStore, new NoKeyProtection(), "m1");
        mgr.Leave(Assert.Single(mgr.Spaces), keepMine: false);
        p.OwnerStore.Save();
        mgr.SyncAll();
        p.Nok.SyncNow();
        Assert.Equal("Website", p.Nok.Team!.Projects[p.Project.Id].Name);
        Assert.Contains(p.NokStore.Data.Projects, x => x.Id == p.Project.Id);
        Assert.Single(p.NokStore.Data.Entries);
    }

    [Fact]
    public void A_copied_team_folder_from_another_machine_is_not_opened()
    {
        var p = Setup();
        Assert.Single(new TeamManager(p.OwnerStore, new NoKeyProtection(), "m1").Spaces);
        Assert.Empty(new TeamManager(p.OwnerStore, new NoKeyProtection(), "other-machine").Spaces);
    }

    static string RepoRoot()
    {
        var d = new DirectoryInfo(AppContext.BaseDirectory);
        while (d is not null && !Directory.Exists(Path.Combine(d.FullName, "shared", "fixtures"))) d = d.Parent;
        return d?.FullName ?? throw new DirectoryNotFoundException("repository root");
    }

    static string Canon(JsonNode n) => TcJson.Canonical(n);

    /// <summary>
    /// Writes shared/fixtures/team-windows (when TEAM_FIXTURE_WRITE=1) from a real two-computer session plus one
    /// forged line and one stolen-header file, and checks the folder reads back to the recorded summary.
    /// </summary>
    [Fact]
    public void Windows_team_fixture_reads_back_to_its_summary()
    {
        var target = Path.Combine(RepoRoot(), "shared", "fixtures", "team-windows");
        if (Environment.GetEnvironmentVariable("TEAM_FIXTURE_WRITE") == "1")
        {
            var p = Setup();
            p.NokStore.Data.Entries.Add(new TimeEntry { TaskId = p.Task.Id, Start = At(5000), End = At(5900), Note = "draft layout" });
            p.NokStore.Save();
            p.Nok.SyncNow();
            p.Owner.SyncNow();
            var src = Path.Combine(Shared, TeamFolder.Name);
            if (Directory.Exists(target)) Directory.Delete(target, true);
            Directory.CreateDirectory(Path.Combine(target, "log"));
            File.Copy(Path.Combine(src, "team.json"), Path.Combine(target, "team.json"));
            foreach (var f in Directory.GetFiles(Path.Combine(src, "log")))
                File.Copy(f, Path.Combine(target, "log", Path.GetFileName(f)));
            var nokLog = Path.Combine(target, "log", p.Nok.State.DeviceId + ".jsonl");
            var lines = File.ReadAllLines(nokLog);
            var last = lines.Last(l => l.Contains("draft layout"));
            var forged = last.Replace("draft layout", "DRAFT layout");
            File.AppendAllText(nokLog, forged + "\n", new UTF8Encoding(false));
            File.WriteAllText(Path.Combine(target, "log", Guid.NewGuid().ToString("D") + ".jsonl"), lines[0] + "\n" + lines[1] + "\n", new UTF8Encoding(false));
            var r0 = TeamFolder.Read(target)!;
            Assert.Equal(2, r0.Bad);
            var summary = TeamFolder.Summary(TeamFold.Fold(r0.Genesis, r0.Lines), r0.Bad);
            File.WriteAllText(Path.Combine(target, "expected.json"), summary.ToJsonString(new() { WriteIndented = true }) + "\n", new UTF8Encoding(false));
        }
        if (!File.Exists(Path.Combine(target, "team.json"))) return;
        var r = TeamFolder.Read(target)!;
        var mine = TeamFolder.Summary(TeamFold.Fold(r.Genesis, r.Lines), r.Bad);
        Assert.Equal(Canon(JsonNode.Parse(File.ReadAllText(Path.Combine(target, "expected.json")))!), Canon(mine));
    }

    /// <summary>The folder the Mac's regression wrote gives the same state here.</summary>
    [Fact]
    public void Mac_team_fixture_gives_the_same_state()
    {
        var mac = Path.Combine(RepoRoot(), "shared", "fixtures", "team-mac");
        if (!File.Exists(Path.Combine(mac, "team.json"))) return;
        var r = TeamFolder.Read(mac)!;
        var mine = TeamFolder.Summary(TeamFold.Fold(r.Genesis, r.Lines), r.Bad);
        Assert.Equal(Canon(JsonNode.Parse(File.ReadAllText(Path.Combine(mac, "expected.json")))!), Canon(mine));
    }
}
