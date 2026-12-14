using System.Text.Json;
using TimeCraft.Core;

namespace TimeCraft.Windows;

/// <summary>Windows-only preferences, kept beside data.json in windows-settings.json (never synced).</summary>
public sealed class Prefs
{
    public double FontSize { get; set; } = 14;
    public bool CloseToTray { get; set; } = true;
    public bool SyncAutomatically { get; set; } = true;
    public string? FontFamily { get; set; }
    public int WindowWidth { get; set; } = 1180;
    public int WindowHeight { get; set; } = 760;

    static readonly JsonSerializerOptions Options = new() { WriteIndented = true };

    public static string PathIn(string folder) => Path.Combine(folder, "windows-settings.json");

    public static Prefs Load(string folder)
    {
        try
        {
            var p = PathIn(folder);
            return File.Exists(p) ? JsonSerializer.Deserialize<Prefs>(File.ReadAllBytes(p), Options) ?? new() : new();
        }
        catch (Exception e) when (e is JsonException or IOException or UnauthorizedAccessException) { return new(); }
    }

    public void Save(string folder)
    {
        try { AtomicFile.Write(PathIn(folder), JsonSerializer.SerializeToUtf8Bytes(this, Options)); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }
}
