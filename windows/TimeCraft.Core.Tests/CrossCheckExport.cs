using System.Text;

namespace TimeCraft.Core.Tests;

/// <summary>
/// Writes files made by this code so another implementation (Python here, Swift on the Mac later)
/// can open them: the Windows→Mac direction. Runs only when TC_EXPORT_DIR is set.
/// </summary>
public class CrossCheckExport
{
    [Fact]
    public void Export_files_for_other_implementations()
    {
        var dir = Environment.GetEnvironmentVariable("TC_EXPORT_DIR");
        if (string.IsNullOrEmpty(dir)) return;
        Directory.CreateDirectory(dir);
        var s = new AttachmentCrypto.Sealed
        {
            Name = "บันทึก จาก Windows.txt", Bytes = Encoding.UTF8.GetBytes("Windows → Mac ไทย\n"),
            Edges = [["rwin2", "rwin1"], ["rwin1", "none"]],
        };
        File.WriteAllBytes(Path.Combine(dir, "from-windows.tcf"), AttachmentCrypto.Seal(s, Fixtures.EntryId, Fixtures.Key));
        File.WriteAllText(Path.Combine(dir, "from-windows.nametag"), AttachmentCrypto.NameTag(Fixtures.EntryId, s.Name, Fixtures.Key));
        File.WriteAllBytes(Path.Combine(dir, "sample.bplist"), BinaryPlist.Write(new Dictionary<string, object>
        {
            ["name"] = "ไทย 😀", ["bytes"] = new byte[] { 0, 1, 2, 255 }, ["deleted"] = true, ["n"] = 70_000L,
            ["edges"] = new List<object> { new List<object> { "a", "b" } },
        }));
    }
}
