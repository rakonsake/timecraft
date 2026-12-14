using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace TimeCraft.Core;

/// <summary>
/// The encryption the Mac's AttachmentSync.swift uses (0.9.12), byte for byte:
/// - key: PBKDF2-HMAC-SHA256, 600,000 rounds, UTF-8 passphrase, 16-byte salt, 32-byte key
/// - attachments-key.json: {"salt": base64, "check": base64(AES-GCM seal of "TimeCraft", no AAD), "version": 1}
/// - .tcf file: "TCF1" + nonce(12) + ciphertext + tag(16); AAD = "TCF1" + upper-case UUID text;
///   plaintext = binary property list {name, bytes, deleted?, edges?}
/// - names: first 16 bytes of HMAC-SHA256(key, UTF-8 text) as 32 lower-case hex digits
/// </summary>
public static class AttachmentCrypto
{
    public const string FolderName = "Encrypted Attachments";
    public const string KeyFileName = "attachments-key.json";
    public const int Rounds = 600_000;
    static readonly byte[] Magic = "TCF1"u8.ToArray();
    static readonly byte[] CheckPlain = "TimeCraft"u8.ToArray();

    public sealed class KeyFile
    {
        [JsonPropertyName("version")] public int Version { get; set; } = 1;
        [JsonPropertyName("salt")] public byte[] Salt { get; set; } = [];
        [JsonPropertyName("check")] public byte[] Check { get; set; } = [];
    }

    /// <summary>One version of one attached document, as sealed inside a .tcf file.</summary>
    public sealed class Sealed
    {
        public string Name { get; set; } = "";
        public byte[] Bytes { get; set; } = [];
        public bool? Deleted { get; set; }
        /// <summary>[revision, parent] pairs, nearest first (0.9.11+). Null in older versions.</summary>
        public List<string[]>? Edges { get; set; }
    }

    public static byte[] DeriveKey(string passphrase, byte[] salt) =>
        Rfc2898DeriveBytes.Pbkdf2(Encoding.UTF8.GetBytes(passphrase), salt, Rounds, HashAlgorithmName.SHA256, 32);

    public static KeyFile ReadKeyFile(byte[] json) =>
        JsonSerializer.Deserialize<KeyFile>(json) ?? throw new InvalidDataException("Empty key file.");

    public static KeyFile NewKeyFile(byte[] key, byte[] salt) => new() { Salt = salt, Check = SealCombined(key, CheckPlain, null) };

    /// <summary>True when the key opens the folder's verifier.</summary>
    public static bool KeyMatches(byte[] key, KeyFile file)
    {
        try { return OpenCombined(key, file.Check, null).AsSpan().SequenceEqual(CheckPlain); }
        catch (CryptographicException) { return false; }
    }

    public static byte[] Seal(Sealed s, Guid entryId, byte[] key)
    {
        var plain = BinaryPlist.Write(ToPlist(s));
        return [.. Magic, .. SealCombined(key, plain, Aad(entryId))];
    }

    public static Sealed Open(byte[] file, Guid entryId, byte[] key)
    {
        if (file.Length < Magic.Length + 28 || !file.AsSpan(0, 4).SequenceEqual(Magic))
            throw new InvalidDataException("Not a TimeCraft attachment.");
        var plain = OpenCombined(key, file[4..], Aad(entryId));
        return FromPlist(BinaryPlist.Read(plain));
    }

    static byte[] Aad(Guid entryId) => [.. Magic, .. Encoding.UTF8.GetBytes(GuidText.Upper(entryId))];

    /// <summary>CryptoKit's AES.GCM "combined" layout: nonce(12) + ciphertext + tag(16).</summary>
    public static byte[] SealCombined(byte[] key, byte[] plain, byte[]? aad)
    {
        var nonce = RandomNumberGenerator.GetBytes(12);
        var cipher = new byte[plain.Length];
        var tag = new byte[16];
        using var gcm = new AesGcm(key, 16);
        gcm.Encrypt(nonce, plain, cipher, tag, aad);
        return [.. nonce, .. cipher, .. tag];
    }

    public static byte[] OpenCombined(byte[] key, byte[] combined, byte[]? aad)
    {
        if (combined.Length < 28) throw new CryptographicException("Ciphertext too short.");
        var nonce = combined.AsSpan(0, 12);
        var tag = combined.AsSpan(combined.Length - 16);
        var cipher = combined.AsSpan(12, combined.Length - 28);
        var plain = new byte[cipher.Length];
        using var gcm = new AesGcm(key, 16);
        gcm.Decrypt(nonce, cipher, tag, plain, aad);
        return plain;
    }

    /// <summary>The opaque per-document tag in a .tcf file name. Always "/" as separator, even on Windows.</summary>
    public static string NameTag(Guid entryId, string fileName, byte[] key) =>
        Tag(GuidText.Upper(entryId) + "/" + fileName, key);

    public static string VersionTag(Guid entryId, string fileName, byte[] content, byte[] key) =>
        Tag("v1|" + GuidText.Upper(entryId) + "/" + fileName + "|" + Convert.ToHexStringLower(SHA256.HashData(content)), key);

    public static string KeyId(byte[] key) => Tag("key-id", key);

    static string Tag(string text, byte[] key) =>
        Convert.ToHexStringLower(HMACSHA256.HashData(key, Encoding.UTF8.GetBytes(text)).AsSpan(0, 16));

    /// <summary>Parts of "&lt;tag&gt;-&lt;milliseconds&gt;-&lt;revision&gt;-&lt;parent&gt;.tcf".</summary>
    public static (string Tag, long Millis, string Revision, string Parent)? ParseFileName(string name)
    {
        if (!name.EndsWith(".tcf", StringComparison.Ordinal)) return null;
        var parts = name[..^4].Split('-');
        if (parts.Length != 4 || !long.TryParse(parts[1], out var ms)) return null;
        return (parts[0], ms, parts[2], parts[3]);
    }

    static Dictionary<string, object> ToPlist(Sealed s)
    {
        var d = new Dictionary<string, object>(StringComparer.Ordinal) { ["name"] = s.Name, ["bytes"] = s.Bytes };
        if (s.Deleted is { } del) d["deleted"] = del;
        if (s.Edges is { } edges) d["edges"] = edges.Select(e => (object)e.Cast<object>().ToList()).ToList();
        return d;
    }

    static Sealed FromPlist(object root)
    {
        if (root is not Dictionary<string, object> d || d.GetValueOrDefault("name") is not string name || d.GetValueOrDefault("bytes") is not byte[] bytes)
            throw new InvalidDataException("Attachment contents are not in the expected form.");
        var s = new Sealed { Name = name, Bytes = bytes, Deleted = d.GetValueOrDefault("deleted") as bool? };
        if (d.GetValueOrDefault("edges") is List<object> edges)
            s.Edges = edges.Select(e => e is List<object> pair ? pair.Select(x => x as string ?? throw new InvalidDataException("Bad edge.")).ToArray()
                                                            : throw new InvalidDataException("Bad edge.")).ToList();
        return s;
    }
}
