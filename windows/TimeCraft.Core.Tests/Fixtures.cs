namespace TimeCraft.Core.Tests;

/// <summary>Files made by the real macOS 0.9.12 code (shared/fixtures/windows-review-0.9.12). Test-only data.</summary>
static class Fixtures
{
    public const string Passphrase = "TC-TEST-ONLY-ไทย-2026";
    public static readonly Guid EntryId = Guid.Parse("2E69C0F0-2C51-4DD1-87C3-D0DED3454AD7");
    public static readonly Guid ProjectId = Guid.Parse("239E4CB0-9C5B-480E-89A9-82B1C15A719E");
    public static readonly Guid TaskId = Guid.Parse("8FDA3154-058A-4491-9183-BDAB5A2F0C8E");
    public const string MacDevice = "86582bb9-b97e-47d9-8fbd-b8559000ee23";

    public static string Root => Path.Combine(AppContext.BaseDirectory, "fixtures", "windows-review-0.9.12");
    public static string SyncFolder => Path.Combine(Root, "TimeCraft Sync");
    public static string DataJson => Path.Combine(Root, "data.json");
    public static string MacLog => Path.Combine(SyncFolder, MacDevice + ".jsonl");
    public static string Encrypted => Path.Combine(SyncFolder, "Encrypted Attachments");

    static byte[]? key;
    public static byte[] Key => key ??= AttachmentCrypto.DeriveKey(Passphrase,
        AttachmentCrypto.ReadKeyFile(File.ReadAllBytes(Path.Combine(Encrypted, "attachments-key.json"))).Salt);

    /// <summary>A throwaway directory, removed when disposed.</summary>
    public sealed class TempDir : IDisposable
    {
        public string Path { get; } = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "tc-test-" + Guid.NewGuid().ToString("N"));
        public TempDir() => Directory.CreateDirectory(Path);
        public string Sub(string name) { var p = System.IO.Path.Combine(Path, name); Directory.CreateDirectory(p); return p; }
        public void Dispose() { try { Directory.Delete(Path, recursive: true); } catch (IOException) { } }
    }

    public static void CopyDirectory(string from, string to)
    {
        Directory.CreateDirectory(to);
        foreach (var f in Directory.GetFiles(from)) File.Copy(f, System.IO.Path.Combine(to, System.IO.Path.GetFileName(f)));
        foreach (var d in Directory.GetDirectories(from)) CopyDirectory(d, System.IO.Path.Combine(to, System.IO.Path.GetFileName(d)));
    }
}
