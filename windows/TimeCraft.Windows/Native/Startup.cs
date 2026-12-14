using Microsoft.Win32;

namespace TimeCraft.Windows.Native;

/// <summary>Open at sign-in through the per-user Run key (no admin rights, no scheduled task).</summary>
internal static class Startup
{
    const string Key = @"Software\Microsoft\Windows\CurrentVersion\Run";
    const string Name = "TimeCraft";

    static string Command => $"\"{Environment.ProcessPath}\" --minimized";

    public static bool IsEnabled
    {
        get
        {
            using var k = Registry.CurrentUser.OpenSubKey(Key);
            return k?.GetValue(Name) is string s && s.Length > 0;
        }
    }

    public static void Set(bool enabled)
    {
        using var k = Registry.CurrentUser.CreateSubKey(Key);
        if (enabled) k.SetValue(Name, Command);
        else k.DeleteValue(Name, throwOnMissingValue: false);
    }

    /// <summary>Points the entry at this copy of the app, in case the folder moved.</summary>
    public static void Refresh()
    {
        if (IsEnabled) Set(true);
    }
}
