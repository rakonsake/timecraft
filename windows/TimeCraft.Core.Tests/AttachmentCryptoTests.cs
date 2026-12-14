using System.Security.Cryptography;
using System.Text;

namespace TimeCraft.Core.Tests;

public class AttachmentCryptoTests
{
    static string[] TcfFiles => Fixtures.MacTcf.Select(t => t.Path).ToArray();

    [Fact]
    public void Passphrase_opens_the_Mac_verifier_and_a_wrong_one_does_not()
    {
        var file = AttachmentCrypto.ReadKeyFile(File.ReadAllBytes(Path.Combine(Fixtures.Encrypted, AttachmentCrypto.KeyFileName)));
        Assert.Equal(Enumerable.Range(0, 16).Select(i => (byte)i), file.Salt);
        Assert.True(AttachmentCrypto.KeyMatches(Fixtures.Key, file));
        Assert.False(AttachmentCrypto.KeyMatches(AttachmentCrypto.DeriveKey("wrong-test-password", file.Salt), file));
    }

    [Fact]
    public void Opens_all_three_Mac_revisions()
    {
        var files = TcfFiles;
        Assert.Equal(3, files.Length);
        var parent = "none";
        for (var i = 0; i < 3; i++)
        {
            var parts = AttachmentCrypto.ParseFileName(Fixtures.MacTcf[i].RealName)!.Value;
            Assert.Equal(parent, parts.Parent);
            Assert.Equal(i == 2 ? 'x' : 'r', parts.Revision[0]);

            var s = AttachmentCrypto.Open(File.ReadAllBytes(files[i]), Fixtures.EntryId, Fixtures.Key);
            Assert.Equal("รายงาน ไทย.txt", s.Name);
            Assert.Equal(i == 2, s.Deleted ?? false);
            Assert.Equal(i == 2 ? [] : Encoding.UTF8.GetBytes($"TC-QA V{i + 1} ไทย\n"), s.Bytes);
            Assert.Equal(parts.Tag, AttachmentCrypto.NameTag(Fixtures.EntryId, s.Name, Fixtures.Key));
            Assert.NotNull(s.Edges);
            Assert.Equal([parts.Revision, parts.Parent], s.Edges![0]);
            parent = parts.Revision;
        }
    }

    [Fact]
    public void Real_Mac_layout_with_long_paths_is_readable()
    {
        // The rebuilt folder exceeds 260 characters on most Windows machines; .NET handles that at run time.
        using var tmp = new Fixtures.TempDir();
        var deep = Path.Combine(tmp.Path, new string('d', 60), new string('e', 60));
        var folder = Fixtures.MacSyncFolderIn(deep);
        var files = Directory.GetFiles(Path.Combine(folder, "Encrypted Attachments", Fixtures.EntryId.ToString("D").ToUpperInvariant()), "*.tcf")
            .OrderBy(f => AttachmentCrypto.ParseFileName(Path.GetFileName(f))!.Value.Millis).ToArray();
        Assert.Equal(3, files.Length);
        Assert.Equal(Fixtures.MacTcf.Select(t => t.RealName), files.Select(Path.GetFileName));
        Assert.Equal("รายงาน ไทย.txt", AttachmentCrypto.Open(File.ReadAllBytes(files[1]), Fixtures.EntryId, Fixtures.Key).Name);
    }

    [Fact]
    public void Plaintext_is_a_binary_property_list()
    {
        var raw = File.ReadAllBytes(TcfFiles[0]);
        Assert.Equal("TCF1"u8.ToArray(), raw[..4]);
        var aad = Encoding.UTF8.GetBytes("TCF1" + Fixtures.EntryId.ToString("D").ToUpperInvariant());
        var plain = AttachmentCrypto.OpenCombined(Fixtures.Key, raw[4..], aad);
        Assert.Equal("bplist00"u8.ToArray(), plain[..8]);
    }

    [Fact]
    public void Wrong_session_or_tampering_is_rejected()
    {
        var raw = File.ReadAllBytes(TcfFiles[1]);
        Assert.ThrowsAny<CryptographicException>(() => AttachmentCrypto.Open(raw, Guid.NewGuid(), Fixtures.Key));
        raw[^1] ^= 1;
        Assert.ThrowsAny<CryptographicException>(() => AttachmentCrypto.Open(raw, Fixtures.EntryId, Fixtures.Key));
    }

    [Fact]
    public void Seal_then_open_round_trips()
    {
        var s = new AttachmentCrypto.Sealed
        {
            Name = "รายงาน ไทย.txt", Bytes = Encoding.UTF8.GetBytes(new string('x', 70_000)),
            Deleted = false, Edges = [["r2", "r1"], ["r1", "none"]],
        };
        var sealedBytes = AttachmentCrypto.Seal(s, Fixtures.EntryId, Fixtures.Key);
        var back = AttachmentCrypto.Open(sealedBytes, Fixtures.EntryId, Fixtures.Key);
        Assert.Equal(s.Name, back.Name);
        Assert.Equal(s.Bytes, back.Bytes);
        Assert.False(back.Deleted);
        Assert.Equal(s.Edges, back.Edges);
    }

    [Fact]
    public void Name_tag_uses_upper_case_UUID_and_forward_slash()
    {
        var expected = Convert.ToHexStringLower(HMACSHA256.HashData(Fixtures.Key,
            Encoding.UTF8.GetBytes(Fixtures.EntryId.ToString("D").ToUpperInvariant() + "/a.txt")))[..32];
        Assert.Equal(expected, AttachmentCrypto.NameTag(Fixtures.EntryId, "a.txt", Fixtures.Key));
        // NFC and NFD spellings are different names; never normalize silently.
        Assert.NotEqual(AttachmentCrypto.NameTag(Fixtures.EntryId, "é.txt".Normalize(NormalizationForm.FormC), Fixtures.Key),
                        AttachmentCrypto.NameTag(Fixtures.EntryId, "é.txt".Normalize(NormalizationForm.FormD), Fixtures.Key));
    }

    [Fact]
    public void New_key_file_verifies()
    {
        var salt = RandomNumberGenerator.GetBytes(16);
        var key = RandomNumberGenerator.GetBytes(32);
        Assert.True(AttachmentCrypto.KeyMatches(key, AttachmentCrypto.NewKeyFile(key, salt)));
    }
}

public class BinaryPlistTests
{
    [Fact]
    public void Round_trips_nested_values()
    {
        var value = new Dictionary<string, object>
        {
            ["ascii"] = "hello", ["thai"] = "ไทย 😀", ["data"] = new byte[300], ["yes"] = true, ["no"] = false,
            ["n"] = 70_000L, ["list"] = new List<object> { new List<object> { "a", "b" }, "c" },
            ["long"] = new string('z', 40),
        };
        var back = (Dictionary<string, object>)BinaryPlist.Read(BinaryPlist.Write(value));
        Assert.Equal("hello", back["ascii"]);
        Assert.Equal("ไทย 😀", back["thai"]);
        Assert.Equal(300, ((byte[])back["data"]).Length);
        Assert.Equal(true, back["yes"]);
        Assert.Equal(false, back["no"]);
        Assert.Equal(70_000L, back["n"]);
        Assert.Equal("b", ((List<object>)((List<object>)back["list"])[0])[1]);
        Assert.Equal(new string('z', 40), back["long"]);
    }

    [Fact]
    public void Rejects_garbage() =>
        Assert.Throws<InvalidDataException>(() => BinaryPlist.Read("not a plist at all, definitely not"u8));
}

public class WindowsFileNameTests
{
    [Theory]
    [InlineData("รายงาน ไทย.txt", null)]
    [InlineData("CON.txt", "CON is a reserved name on Windows")]
    [InlineData("lpt1", "lpt1 is a reserved name on Windows")]
    [InlineData("A:B.txt", "contains the character :")]
    [InlineData("name.", "ends with a dot or a space")]
    [InlineData("name ", "ends with a dot or a space")]
    [InlineData("console.txt", null)]
    public void Detects_names_Windows_cannot_store(string name, string? problem) =>
        Assert.Equal(problem, WindowsFileNames.Problem(name));

    [Fact]
    public void Detects_case_collisions() =>
        Assert.Single(WindowsFileNames.CaseCollisions(["Report.txt", "report.txt", "other.txt"]));
}
