using System.Text.Json.Nodes;

namespace TimeCraft.Core.Tests;

public class RecordSyncTests
{
    sealed class Device
    {
        public DataStore Store { get; }
        public RecordSync Sync { get; }

        public Device(string appFolder, string syncFolder, string name)
        {
            Store = new DataStore(appFolder);
            Store.Load();
            Sync = new RecordSync(Store, name, "machine-" + name);
            Sync.Connect(syncFolder);
        }

        public void Edit(Action<AppData> change)
        {
            change(Store.Data);
            Store.Save();
        }
    }

    static long tick = 1_800_000_000_000;

    /// <summary>Each sync happens a little later, so "newest wins" is deterministic.</summary>
    static void Sync(Device d)
    {
        tick += 5_000;
        var at = tick;
        Clock.Now = () => DateTimeOffset.FromUnixTimeMilliseconds(at);
        d.Sync.SyncNow();
        Assert.Null(d.Sync.LastError);
    }

    [Fact]
    public void Two_devices_add_rename_and_delete()
    {
        using var tmp = new Fixtures.TempDir();
        var folder = tmp.Sub(RecordSync.FolderName);
        var a = new Device(tmp.Sub("a"), folder, "A");
        var b = new Device(tmp.Sub("b"), folder, "B");

        var client = new Client { Name = "First" };
        a.Edit(d => d.Clients.Add(client));
        Sync(a);
        Sync(b);
        Assert.Equal("First", Assert.Single(b.Store.Data.Clients).Name);

        b.Edit(d => d.Clients[0].Name = "Renamed on B");
        Sync(b);
        Sync(a);
        Assert.Equal("Renamed on B", Assert.Single(a.Store.Data.Clients).Name);

        a.Edit(d => d.Clients.Clear());
        Sync(a);
        Sync(b);
        Assert.Empty(b.Store.Data.Clients);

        // An older edit arriving later cannot bring a deleted record back.
        Sync(a);
        Assert.Empty(a.Store.Data.Clients);
    }

    [Fact]
    public void Newer_change_wins_when_both_edit()
    {
        using var tmp = new Fixtures.TempDir();
        var folder = tmp.Sub(RecordSync.FolderName);
        var a = new Device(tmp.Sub("a"), folder, "A");
        var b = new Device(tmp.Sub("b"), folder, "B");
        a.Edit(d => d.Clients.Add(new Client { Name = "Start" }));
        Sync(a);
        Sync(b);

        a.Edit(d => d.Clients[0].Name = "From A");
        b.Edit(d => d.Clients[0].Name = "From B");
        Sync(a);           // A's change written first
        Sync(b);           // B writes its newer change, and A's older one is ignored on B
        Sync(a);           // A takes B's newer change
        Assert.Equal("From B", a.Store.Data.Clients[0].Name);
        Assert.Equal("From B", b.Store.Data.Clients[0].Name);
    }

    [Fact]
    public void Idle_rounds_write_nothing()
    {
        using var tmp = new Fixtures.TempDir();
        var folder = tmp.Sub(RecordSync.FolderName);
        var a = new Device(tmp.Sub("a"), folder, "A");
        var b = new Device(tmp.Sub("b"), folder, "B");
        a.Edit(d => d.Entries.Add(new TimeEntry { TaskId = Guid.NewGuid(), Start = Clock.NowWholeSeconds(), Note = "x" }));
        Sync(a);
        Sync(b);
        var files = Directory.GetFiles(folder).ToDictionary(f => f, f => new FileInfo(f).Length);
        for (var i = 0; i < 2; i++) { Sync(a); Sync(b); }
        foreach (var (f, len) in files) Assert.Equal(len, new FileInfo(f).Length);
        Assert.Equal(files.Count, Directory.GetFiles(folder).Length);
    }

    [Theory]
    [InlineData(20, 30, false)]
    [InlineData(21, 42, false)]
    [InlineData(21, 41, true)]
    public void Mass_deletion_rule_matches_the_Mac(int deletions, int known, bool held) =>
        Assert.Equal(held, RecordSync.IsMassDeletion(deletions, known));

    [Fact]
    public void Deleting_everything_is_held_until_confirmed()
    {
        using var tmp = new Fixtures.TempDir();
        var folder = tmp.Sub(RecordSync.FolderName);
        var a = new Device(tmp.Sub("a"), folder, "A");
        a.Edit(d => { for (var i = 0; i < 25; i++) d.Clients.Add(new Client { Name = $"C{i}" }); });
        Sync(a);
        var log = Path.Combine(folder, a.Sync.DeviceId + ".jsonl");
        var before = new FileInfo(log).Length;

        a.Edit(d => d.Clients.Clear());
        a.Sync.SyncNow();
        Assert.Equal((25, 25), a.Sync.HeldDeletions);
        Assert.NotNull(a.Sync.LastError);
        Assert.Equal(before, new FileInfo(log).Length);

        a.Sync.PushHeldDeletionsAnyway();
        Assert.Null(a.Sync.HeldDeletions);
        Assert.Equal(25, File.ReadAllLines(log).Count(l => l.Contains("\"del\":true")));
    }

    [Fact]
    public void Unreadable_data_file_never_syncs()
    {
        using var tmp = new Fixtures.TempDir();
        var folder = tmp.Sub(RecordSync.FolderName);
        var a = new Device(tmp.Sub("a"), folder, "A");
        a.Edit(d => d.Clients.Add(new Client { Name = "Keep me" }));
        Sync(a);
        var log = Path.Combine(folder, a.Sync.DeviceId + ".jsonl");
        var before = File.ReadAllText(log);

        File.WriteAllText(a.Store.FilePath, "{ broken");
        a.Store.Load();
        Assert.True(a.Store.LoadFailed);
        a.Sync.SyncNow();
        Assert.NotNull(a.Sync.LastError);
        Assert.Equal(before, File.ReadAllText(log));
        Assert.Throws<InvalidOperationException>(() => a.Store.Save());
        Assert.Single(Directory.GetFiles(a.Store.Folder, "data-unreadable-*.json"));
    }

    [Fact]
    public void A_partial_line_waits_until_it_is_complete()
    {
        using var tmp = new Fixtures.TempDir();
        var folder = tmp.Sub(RecordSync.FolderName);
        var b = new Device(tmp.Sub("b"), folder, "B");
        var id = Guid.NewGuid();
        var other = Path.Combine(folder, "11111111-2222-3333-4444-555555555555.jsonl");
        var line = RecordSync.Line("client", id.ToString("D"), new RecordSync.Stamp { T = 1_800_000_000.5, D = "11111111-2222-3333-4444-555555555555" },
            TcJson.Canonical(new Client { Id = id, Name = "Late" }));
        File.WriteAllText(other, "{\"app\":\"TimeCraft\",\"d\":\"11111111-2222-3333-4444-555555555555\",\"hdr\":1,\"n\":\"Other\"}\n" + line[..20]);
        Sync(b);
        Assert.Empty(b.Store.Data.Clients);
        File.AppendAllText(other, line[20..] + "\n");
        Sync(b);
        Assert.Equal("Late", Assert.Single(b.Store.Data.Clients).Name);
    }

    [Fact]
    public void Diary_rules_match_the_Mac()
    {
        var d = new AppData();
        var id = Guid.NewGuid();
        d.Entries.Add(new TimeEntry { Id = id, TaskId = Guid.NewGuid(), Start = Clock.NowWholeSeconds(), Diary = "local", Rating = 5 });
        JsonObject Rec(string? diary, int? rating)
        {
            var o = new JsonObject { ["id"] = id.ToString("D").ToUpperInvariant(), ["taskID"] = Guid.NewGuid().ToString("D").ToUpperInvariant(),
                ["start"] = "2026-12-14T16:30:00Z", ["note"] = "n", ["billed"] = false, ["paid"] = false, ["tags"] = new JsonArray() };
            if (diary is not null) o["diary"] = diary;
            if (rating is not null) o["rating"] = rating;
            return o;
        }

        // Sharing off: incoming diary is ignored, local kept.
        RecordSync.Put("entry", Rec("remote", 1), d, shareDiary: false);
        Assert.Equal(("local", (int?)5), (d.Entries[0].Diary, d.Entries[0].Rating));
        // Sharing on, key absent: local kept.
        RecordSync.Put("entry", Rec(null, null), d, shareDiary: true);
        Assert.Equal(("local", (int?)5), (d.Entries[0].Diary, d.Entries[0].Rating));
        // Sharing on, explicit empty diary and no rating: cleared.
        RecordSync.Put("entry", Rec("", null), d, shareDiary: true);
        Assert.Equal(("", (int?)null), (d.Entries[0].Diary, d.Entries[0].Rating));
    }

    [Fact]
    public void Mismatched_record_id_is_ignored()
    {
        using var tmp = new Fixtures.TempDir();
        var folder = tmp.Sub(RecordSync.FolderName);
        var b = new Device(tmp.Sub("b"), folder, "B");
        var line = RecordSync.Line("client", Guid.NewGuid().ToString("D"), new RecordSync.Stamp { T = 1_800_000_000, D = "x" },
            TcJson.Canonical(new Client { Name = "Wrong id" }));
        File.WriteAllText(Path.Combine(folder, "x.jsonl"), line + "\n");
        Sync(b);
        Assert.Empty(b.Store.Data.Clients);
    }
}
