using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;

namespace TimeCraft.Windows;

public static class Program
{
    internal static bool StartMinimized { get; private set; }
    /// <summary>CI: open every section with sample data, write the result to this file, then exit.</summary>
    internal static string? SmokeTestResult { get; private set; }
    internal static int ExitCode { get; set; }
    internal static EventWaitHandle? ShowSignal { get; private set; }
    static Mutex? single;

    [STAThread]
    static int Main(string[] args)
    {
        StartMinimized = args.Contains("--minimized");
        var smoke = Array.IndexOf(args, "--smoke-test");
        if (smoke >= 0 && smoke + 1 < args.Length) SmokeTestResult = Path.GetFullPath(args[smoke + 1]);
        // One copy per user: a second launch asks the first to show its window, then exits.
        var name = "TimeCraft-" + Environment.UserName + (SmokeTestResult is null ? "" : "-smoke");
        single = new Mutex(true, name + "-instance", out var first);
        ShowSignal = new EventWaitHandle(false, EventResetMode.AutoReset, name + "-show");
        if (!first)
        {
            ShowSignal.Set();
            return 0;
        }
        WinRT.ComWrappersSupport.InitializeComWrappers();
        Application.Start(p =>
        {
            var context = new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread());
            SynchronizationContext.SetSynchronizationContext(context);
            _ = new App();
        });
        GC.KeepAlive(single);
        return ExitCode;
    }
}
