using System.Text;

namespace TimeCraft.Core.Tests;

/// <summary>Restore only accepts TimeCraft data files (ChatGPT's 0.1.0 review, 2026-12-14).</summary>
public class RestoreTests
{
    static DataStore StoreWithOneClient(Fixtures.TempDir tmp)
    {
        var store = new DataStore(tmp.Path);
        store.Load();
        store.Data.Clients.Add(new Client { Name = "ลูกค้าทดสอบ" });
        store.Save();
        return store;
    }

    [Theory]
    [InlineData("{\"name\":\"package\",\"dependencies\":{}}")]
    [InlineData("{}")]
    [InlineData("[]")]
    [InlineData("null")]
    [InlineData("42")]
    [InlineData("{\"version\":1}")]
    [InlineData("{\"version\":\"1\",\"clients\":[],\"projects\":[],\"tasks\":[],\"entries\":[]}")]
    [InlineData("{\"version\":1,\"clients\":{},\"projects\":[],\"tasks\":[],\"entries\":[]}")]
    [InlineData("not json at all")]
    public void Restore_refuses_files_that_are_not_TimeCraft_data(string json)
    {
        using var tmp = new Fixtures.TempDir();
        var store = StoreWithOneClient(tmp);
        var before = File.ReadAllBytes(store.FilePath);
        var file = Path.Combine(tmp.Path, "other.json");
        File.WriteAllText(file, json);

        var e = Assert.Throws<InvalidDataException>(() => store.Restore(file));

        Assert.Contains("not a TimeCraft backup", e.Message);
        Assert.Single(store.Data.Clients);
        Assert.Equal(before, File.ReadAllBytes(store.FilePath));
        Assert.Empty(Directory.GetFiles(store.BackupsFolder)); // nothing touched, not even a backup
    }

    const string Empty = "\"projects\":[],\"tasks\":[],\"entries\":[]";
    const string Uuid = "11111111-2222-3333-4444-555555555555";

    // ChatGPT's second review of 3522a71: null items, items without ids, repeated keys.
    [Theory]
    [InlineData("{\"version\":1,\"clients\":[null]," + Empty + "}")]
    [InlineData("{\"version\":1,\"clients\":[{}]," + Empty + "}")]
    [InlineData("{\"version\":1,\"clients\":[{\"name\":\"A\"}]," + Empty + "}")]
    [InlineData("{\"version\":1,\"clients\":[{\"id\":\"" + Uuid + "\"}]," + Empty + "}")]
    [InlineData("{\"version\":1,\"clients\":[{\"id\":\"" + Uuid + "\",\"name\":null}]," + Empty + "}")]
    [InlineData("{\"version\":1,\"clients\":[{\"id\":\"" + Uuid + "\",\"name\":\"A\"},{\"id\":\"" + Uuid + "\",\"name\":\"B\"}]," + Empty + "}")]
    [InlineData("{\"version\":1,\"clients\":[{\"id\":\"" + Uuid + "\",\"name\":\"A\",\"name\":\"B\"}]," + Empty + "}")]
    [InlineData("{\"version\":1,\"clients\":[1]," + Empty + "}")]
    [InlineData("{\"version\":1,\"clients\":[],\"projects\":[null],\"tasks\":[],\"entries\":[]}")]
    [InlineData("{\"version\":1,\"clients\":[],\"projects\":[],\"tasks\":[{\"id\":\"" + Uuid + "\"}],\"entries\":[]}")]
    [InlineData("{\"version\":1,\"clients\":[],\"projects\":[],\"tasks\":[],\"entries\":[{\"id\":\"" + Uuid + "\",\"taskID\":\"" + Uuid + "\"}]}")]
    [InlineData("{\"version\":1,\"clients\":[],\"projects\":[],\"tasks\":[],\"entries\":[{\"id\":\"" + Uuid + "\",\"taskID\":\"" + Uuid + "\",\"start\":\"2026-12-14T08:00:00Z\",\"tags\":null}]}")]
    [InlineData("{\"version\":1,\"clients\":[]," + Empty + ",\"focusIntervals\":[null]}")]
    [InlineData("{\"version\":1,\"clients\":[]," + Empty + ",\"settings\":[]}")]
    [InlineData("{\"version\":1,\"clients\":[]," + Empty + ",\"settings\":{\"a\":1,\"a\":2}}")]
    public void Restore_refuses_damaged_records(string json)
    {
        using var tmp = new Fixtures.TempDir();
        var store = StoreWithOneClient(tmp);
        var before = File.ReadAllBytes(store.FilePath);
        var file = Path.Combine(tmp.Path, "damaged.json");
        File.WriteAllText(file, json);

        var e = Assert.Throws<InvalidDataException>(() => store.Restore(file));

        Assert.Contains("TimeCraft backup", e.Message);
        Assert.Single(store.Data.Clients);
        Assert.Equal(before, File.ReadAllBytes(store.FilePath));
        Assert.Empty(Directory.GetFiles(store.BackupsFolder));
    }

    // ChatGPT's third review (c02f512): a whole list set to null crashed on launch; tags: [null] got through Restore.
    [Fact]
    public void A_data_file_whose_list_is_null_loads_read_only_with_a_copy_kept()
    {
        using var tmp = new Fixtures.TempDir();
        var raw = "{\"version\":1,\"clients\":null," + Empty + "}";
        File.WriteAllText(Path.Combine(tmp.Path, "data.json"), raw);
        var store = new DataStore(tmp.Path);
        store.Load();
        Assert.True(store.LoadFailed);
        Assert.Contains("\"clients\" is not a list", store.LoadError);
        Assert.Single(Directory.GetFiles(tmp.Path, "data-unreadable-*.json"));
        Assert.Equal(raw, File.ReadAllText(Path.Combine(tmp.Path, "data.json")));
        Assert.Throws<InvalidOperationException>(store.Save);
    }

    [Theory]
    [InlineData("{\"version\":1,\"clients\":[],\"projects\":[],\"tasks\":[{\"id\":\"" + Uuid + "\",\"projectID\":\"" + Uuid + "\",\"tags\":[null]}],\"entries\":[]}")]
    [InlineData("{\"version\":1,\"clients\":[],\"projects\":[],\"tasks\":[],\"entries\":[{\"id\":\"" + Uuid + "\",\"taskID\":\"" + Uuid + "\",\"start\":\"2026-12-14T08:00:00Z\",\"tags\":[null]}]}")]
    [InlineData("{\"version\":1,\"clients\":[],\"projects\":[],\"tasks\":[],\"entries\":[],\"focusIntervals\":[{\"id\":\"" + Uuid + "\",\"start\":\"2026-12-14T08:00:00Z\",\"entryIDs\":[null]}]}")]
    public void Lists_inside_records_refuse_null_members(string json)
    {
        var e = Assert.Throws<InvalidDataException>(() => DataStore.ReadBackup(Encoding.UTF8.GetBytes(json)));
        Assert.Contains("damaged", e.Message);
    }

    [Fact]
    public void Repeated_top_level_keys_are_refused()
    {
        var e = Assert.Throws<InvalidDataException>(() => DataStore.ReadBackup(Encoding.UTF8.GetBytes(
            "{\"version\":1,\"version\":1,\"clients\":[]," + Empty + "}")));
        Assert.Contains("not a TimeCraft backup", e.Message);
    }

    [Fact]
    public void A_data_file_with_a_null_record_loads_as_unreadable_instead_of_crashing_later()
    {
        using var tmp = new Fixtures.TempDir();
        File.WriteAllText(Path.Combine(tmp.Path, "data.json"), "{\"version\":1,\"clients\":[null]," + Empty + "}");
        var store = new DataStore(tmp.Path);
        store.Load();
        Assert.True(store.LoadFailed);
        Assert.Empty(store.Data.Clients);
    }

    [Fact]
    public void Restore_refuses_a_backup_from_a_newer_TimeCraft()
    {
        using var tmp = new Fixtures.TempDir();
        var store = StoreWithOneClient(tmp);
        var file = Path.Combine(tmp.Path, "newer.json");
        File.WriteAllText(file, "{\"version\":2,\"clients\":[],\"projects\":[],\"tasks\":[],\"entries\":[]}");

        var e = Assert.Throws<InvalidDataException>(() => store.Restore(file));

        Assert.Contains("newer TimeCraft", e.Message);
        Assert.Single(store.Data.Clients);
    }

    [Fact]
    public void Restore_refuses_a_damaged_TimeCraft_file()
    {
        using var tmp = new Fixtures.TempDir();
        var store = StoreWithOneClient(tmp);
        var file = Path.Combine(tmp.Path, "damaged.json");
        File.WriteAllText(file, "{\"version\":1,\"clients\":[{\"id\":\"not-a-uuid\",\"name\":\"A\"}],\"projects\":[],\"tasks\":[],\"entries\":[]}");

        Assert.Throws<InvalidDataException>(() => store.Restore(file));
        Assert.Single(store.Data.Clients);
    }

    [Fact]
    public void Restore_accepts_the_Mac_data_file_and_a_Windows_backup()
    {
        using var tmp = new Fixtures.TempDir();
        var store = StoreWithOneClient(tmp);
        var ownBackup = store.BackupNow();

        store.Restore(Fixtures.DataJson);
        var mac = DataStore.Decode(File.ReadAllBytes(Fixtures.DataJson));
        Assert.Equal(mac.Clients.Count, store.Data.Clients.Count);
        Assert.Equal(mac.Entries.Count, store.Data.Entries.Count);

        store.Restore(ownBackup);
        Assert.Equal("ลูกค้าทดสอบ", Assert.Single(store.Data.Clients).Name);
    }

    [Fact]
    public void An_empty_new_install_writes_a_file_that_restore_accepts()
    {
        using var tmp = new Fixtures.TempDir();
        var store = new DataStore(tmp.Path);
        store.Load();
        store.Save();
        DataStore.ReadBackup(Encoding.UTF8.GetBytes(File.ReadAllText(store.FilePath)));
    }
}
