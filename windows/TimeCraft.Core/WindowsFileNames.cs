namespace TimeCraft.Core;

/// <summary>
/// Checks whether a document name from another device can be stored as-is on Windows.
/// The synced (logical) name is never changed: an unsafe name is reported, not renamed or deleted.
/// Rules: https://learn.microsoft.com/windows/win32/fileio/naming-a-file
/// </summary>
public static class WindowsFileNames
{
    static readonly HashSet<string> Reserved = new(StringComparer.OrdinalIgnoreCase)
    {
        "CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$", "CLOCK$",
        "COM0", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9", "COM¹", "COM²", "COM³",
        "LPT0", "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9", "LPT¹", "LPT²", "LPT³",
    };

    /// <summary>Null when the name is safe; otherwise a short reason in English.</summary>
    public static string? Problem(string name)
    {
        if (string.IsNullOrEmpty(name)) return "empty name";
        if (name.Length > 255) return "longer than 255 characters";
        foreach (var c in name)
        {
            if (c < 32) return "contains a control character";
            if ("<>:\"/\\|?*".Contains(c)) return $"contains the character {c}";
        }
        if (name.EndsWith('.') || name.EndsWith(' ')) return "ends with a dot or a space";
        var stem = name.Split('.')[0].TrimEnd(' ');
        if (Reserved.Contains(stem)) return $"{stem} is a reserved name on Windows";
        return null;
    }

    /// <summary>
    /// Names in one folder that differ only by letter case collide on Windows and default macOS.
    /// Names that differ only by Unicode normalization (NFC "Café" vs NFD "Cafe\u0301") are distinct on NTFS
    /// but collide on APFS, so they are reported too. Names are never normalized silently: the name tag hashes
    /// the exact bytes, as the Mac does.
    /// </summary>
    public static IEnumerable<IGrouping<string, string>> CaseCollisions(IEnumerable<string> names) =>
        names.GroupBy(n => n.Normalize(System.Text.NormalizationForm.FormC).ToUpperInvariant())
             .Where(g => g.Distinct(StringComparer.Ordinal).Count() > 1);
}
