using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace TimeCraft.Core.Tests;

/// <summary>Reads files the Mac wrote and checks this app writes the same records the same way.</summary>
public class MacCompatibilityTests
{
    static Dictionary<string, JsonObject> MacLines() =>
        File.ReadAllLines(Fixtures.MacLog).Skip(1).Select(l => JsonNode.Parse(l)!.AsObject())
            .ToDictionary(o => (string)o["k"]!);

    static string MacRecText(string kind)
    {
        // The exact text of "rec" as the Mac wrote it.
        var line = File.ReadAllLines(Fixtures.MacLog).Single(l => l.Contains($"\"k\":\"{kind}\""));
        var start = line.IndexOf(",\"rec\":", StringComparison.Ordinal) + 7;
        return line[start..^1];
    }

    [Fact]
    public void DataJson_from_Mac_loads()
    {
        var d = DataStore.Decode(File.ReadAllBytes(Fixtures.DataJson));
        var e = Assert.Single(d.Entries);
        Assert.Equal(Fixtures.EntryId, e.Id);
        Assert.Equal(Fixtures.TaskId, e.TaskId);
        Assert.Equal("PRIVATE_FIXTURE", e.Diary);
        Assert.Equal(4, e.Rating);
        Assert.Equal(["ไทย", "ux"], e.Tags);
        Assert.Equal("งาน / sample", e.Note);
        Assert.Equal(new DateTimeOffset(2026, 12, 14, 16, 30, 0, TimeSpan.Zero), e.Start);
        Assert.Equal(Fixtures.ProjectId, Assert.Single(d.Projects).Id);
        Assert.Equal(RoundingMethod.None, d.Projects[0].DefaultRoundingMethod);
        Assert.Equal("THB", (string?)d.Settings["currencyCode"]);
    }

    [Fact]
    public void DataJson_round_trip_keeps_every_field()
    {
        var original = JsonNode.Parse(File.ReadAllBytes(Fixtures.DataJson));
        var again = JsonNode.Parse(DataStore.Encode(DataStore.Decode(File.ReadAllBytes(Fixtures.DataJson))));
        Assert.True(JsonNode.DeepEquals(original, again), "data.json changed after a load and save");
    }

    [Fact]
    public void Unknown_fields_survive_at_every_level()
    {
        var raw = File.ReadAllText(Fixtures.DataJson)
            .Replace("\"name\" : \"Design\"", "\"name\" : \"Design\", \"futureField\" : {\"a\" : [1, 2]}")
            .Replace("\"version\" : 1", "\"version\" : 1, \"futureTopLevel\" : true");
        var again = JsonNode.Parse(DataStore.Encode(DataStore.Decode(System.Text.Encoding.UTF8.GetBytes(raw))))!;
        Assert.Equal(2, (int)again["tasks"]![0]!["futureField"]!["a"]![1]!);
        Assert.True((bool)again["futureTopLevel"]!);
    }

    [Theory]
    [InlineData("project")]
    [InlineData("task")]
    [InlineData("entry")]
    public void Records_encode_exactly_like_the_Mac(string kind)
    {
        var d = DataStore.Decode(File.ReadAllBytes(Fixtures.DataJson));
        var mine = RecordSync.Records(d, shareDiary: false).Single(r => r.Kind == kind);
        Assert.Equal(MacRecText(kind), mine.Json);
    }

    [Fact]
    public void Mac_log_has_no_private_diary()
    {
        var raw = File.ReadAllText(Fixtures.MacLog);
        Assert.DoesNotContain("PRIVATE_FIXTURE", raw);
        Assert.EndsWith("\n", raw);
        var entry = MacLines()["entry"];
        Assert.Equal(Fixtures.EntryId.ToString("D"), (string)entry["id"]!);
        Assert.Equal(Fixtures.EntryId.ToString("D").ToUpperInvariant(), (string)entry["rec"]!["id"]!);
        Assert.False(entry["rec"]!.AsObject().ContainsKey("diary"));
    }

    [Fact]
    public void Joining_the_Mac_folder_imports_everything_and_writes_nothing_back()
    {
        using var tmp = new Fixtures.TempDir();
        var folder = Path.Combine(tmp.Path, "cloud", RecordSync.FolderName);
        Fixtures.CopyDirectory(Fixtures.SyncFolder, folder);
        var store = new DataStore(tmp.Sub("app"));
        store.Load();
        var sync = new RecordSync(store, "Test PC", "machine-1");
        sync.Connect(Path.Combine(tmp.Path, "cloud"));

        sync.SyncNow();
        Assert.Null(sync.LastError);
        Assert.Single(store.Data.Projects);
        Assert.Single(store.Data.Tasks);
        var e = Assert.Single(store.Data.Entries);
        Assert.Equal("", e.Diary); // not shared by the Mac
        Assert.Equal("Fixture Mac", sync.Devices[Fixtures.MacDevice]);

        // Records that came from the Mac re-encode identically, so nothing is echoed back.
        Assert.False(File.Exists(Path.Combine(folder, sync.DeviceId + ".jsonl")));
        sync.SyncNow();
        sync.SyncNow();
        Assert.False(File.Exists(Path.Combine(folder, sync.DeviceId + ".jsonl")));

        // Saved to disk and readable again.
        var reloaded = new DataStore(store.Folder);
        reloaded.Load();
        Assert.Single(reloaded.Data.Entries);
    }

    [Fact]
    public void Joining_keeps_the_local_diary_when_the_Mac_does_not_share_it()
    {
        using var tmp = new Fixtures.TempDir();
        var folder = Path.Combine(tmp.Path, RecordSync.FolderName);
        Fixtures.CopyDirectory(Fixtures.SyncFolder, folder);
        var store = new DataStore(tmp.Sub("app"));
        store.Data = DataStore.Decode(File.ReadAllBytes(Fixtures.DataJson)); // has diary + rating
        store.Save();
        var sync = new RecordSync(store, "Test PC", "machine-1");
        sync.Connect(folder);
        sync.SyncNow();
        var e = Assert.Single(store.Data.Entries);
        Assert.Equal("PRIVATE_FIXTURE", e.Diary);
        Assert.Equal(4, e.Rating);
    }

    [Fact]
    public void Written_lines_follow_the_format()
    {
        using var tmp = new Fixtures.TempDir();
        var store = new DataStore(tmp.Sub("app"));
        store.Data.Clients.Add(new Client { Name = "ลูกค้า / A" });
        store.Save();
        var sync = new RecordSync(store, "Test PC", "machine-1");
        var folder = tmp.Sub("cloud");
        sync.Connect(folder);
        sync.SyncNow();

        var file = Path.Combine(folder, RecordSync.FolderName, sync.DeviceId + ".jsonl");
        var bytes = File.ReadAllBytes(file);
        Assert.False(bytes.Length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB, "no BOM");
        var lines = File.ReadAllText(file).Split('\n');
        Assert.Equal("", lines[^1]); // ends with a newline
        Assert.Equal($"{{\"app\":\"TimeCraft\",\"d\":\"{sync.DeviceId}\",\"hdr\":1,\"n\":\"Test PC\"}}", lines[0]);
        var id = store.Data.Clients[0].Id;
        Assert.Matches(new Regex($"^\\{{\"d\":\"{sync.DeviceId}\",\"id\":\"{id:D}\",\"k\":\"client\",\"t\":\\d+\\.\\d{{3}},\"rec\":"), lines[1]);
        var rec = JsonNode.Parse(lines[1])!["rec"]!;
        Assert.Equal(id.ToString("D").ToUpperInvariant(), (string)rec["id"]!);
        Assert.Contains("ลูกค้า / A", lines[1]); // not escaped
    }
}
