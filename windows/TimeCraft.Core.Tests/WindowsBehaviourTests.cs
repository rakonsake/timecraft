using System.Globalization;
using System.Text;

namespace TimeCraft.Core.Tests;

/// <summary>Findings from the first run on a real Windows 11 PC (2026-12-14).</summary>
public class WindowsBehaviourTests
{
    static T InCulture<T>(string name, Func<T> f)
    {
        var (c, u) = (CultureInfo.CurrentCulture, CultureInfo.CurrentUICulture);
        CultureInfo.CurrentCulture = CultureInfo.CurrentUICulture = new CultureInfo(name);
        try { return f(); }
        finally { (CultureInfo.CurrentCulture, CultureInfo.CurrentUICulture) = (c, u); }
    }

    [Theory]
    [InlineData("th-TH")]
    [InlineData("ar-SA")]
    [InlineData("fa-IR")]
    [InlineData("en-US")]
    public void Backup_names_use_the_Gregorian_calendar_in_every_region(string culture)
    {
        using var tmp = new Fixtures.TempDir();
        var store = new DataStore(tmp.Path);
        store.Load();
        store.Save();
        var name = Path.GetFileName(InCulture(culture, store.BackupNow));
        Assert.Matches(@"^data-20\d\d-\d\d-\d\d_\d{6}\.json$", name);
        Assert.StartsWith($"data-{DateTime.Now.Year}-", name);
    }

    [Fact]
    public void Data_file_uses_LF_line_endings()
    {
        var bytes = DataStore.Encode(DataStore.Decode(File.ReadAllBytes(Fixtures.DataJson)));
        Assert.DoesNotContain((byte)'\r', bytes);
        Assert.Contains((byte)'\n', bytes);
    }

    [Fact]
    public void A_log_that_starts_with_a_BOM_still_reads_its_header()
    {
        using var tmp = new Fixtures.TempDir();
        var folder = tmp.Sub(RecordSync.FolderName);
        var mac = File.ReadAllBytes(Fixtures.MacLog);
        File.WriteAllBytes(Path.Combine(folder, Fixtures.MacDevice + ".jsonl"), [0xEF, 0xBB, 0xBF, .. mac]);
        var store = new DataStore(tmp.Sub("app"));
        store.Load();
        var sync = new RecordSync(store, "Test PC", "machine-1");
        sync.Connect(folder);
        sync.SyncNow();
        Assert.Equal("Fixture Mac", sync.Devices[Fixtures.MacDevice]);
        Assert.Single(store.Data.Entries);
    }

    [Fact]
    public void Folder_path_has_no_trailing_separator()
    {
        using var tmp = new Fixtures.TempDir();
        var picked = tmp.Sub(RecordSync.FolderName) + Path.DirectorySeparatorChar;
        Assert.Equal(Path.Combine(tmp.Path, RecordSync.FolderName), RecordSync.SyncFolderFor(picked));
    }

    [Theory]
    [InlineData("CONIN$")]
    [InlineData("conout$.txt")]
    [InlineData("CLOCK$")]
    public void Console_device_names_are_reserved(string name) => Assert.NotNull(WindowsFileNames.Problem(name));

    [Fact]
    public void NFC_and_NFD_spellings_are_reported_as_colliding()
    {
        var nfc = "Café.txt".Normalize(NormalizationForm.FormC);
        var nfd = "Café.txt".Normalize(NormalizationForm.FormD);
        Assert.Single(WindowsFileNames.CaseCollisions([nfc, nfd, "รายงาน.txt"]));
        Assert.Empty(WindowsFileNames.CaseCollisions([nfc, nfc]));
    }
}
