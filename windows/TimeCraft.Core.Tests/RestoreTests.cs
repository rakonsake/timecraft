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
    [InlineData("{\"version\":1,\"clients\":[],\"projects\":[],\"tasks\":[],\"entries\":[],\"settings\":[]}")]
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
        File.WriteAllText(file, "{\"version\":1,\"clients\":[{\"id\":\"not-a-uuid\"}],\"projects\":[],\"tasks\":[],\"entries\":[]}");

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
