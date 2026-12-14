namespace TimeCraft.Core;

public enum IdleChoice { Keep, Discard, DiscardAndContinue }

/// <summary>
/// Notices idle time while a timer runs (Tyme-style "keep / stop at / stop and restart").
/// Feed it the seconds since the last keyboard or mouse input; it reports once when the person returns.
/// </summary>
public sealed class IdleMonitor
{
    DateTimeOffset? idleSince;

    /// <summary>Raised when input resumes after an idle stretch: when the idle time began.</summary>
    public event Action<DateTimeOffset>? Returned;

    public bool IsIdle => idleSince is not null;

    public void Update(double idleSeconds, int thresholdMinutes, bool timerRunning, DateTimeOffset? now = null)
    {
        var n = now ?? Clock.Now();
        if (thresholdMinutes <= 0 || !timerRunning) { idleSince = null; return; }
        if (idleSeconds >= thresholdMinutes * 60)
        {
            idleSince ??= Tracker.WholeSeconds(n.AddSeconds(-idleSeconds));
        }
        else if (idleSince is { } since && idleSeconds < 5)
        {
            idleSince = null;
            Returned?.Invoke(since);
        }
    }

    /// <summary>Applies the person's choice to the running recordings.</summary>
    public static void Apply(IdleChoice choice, DateTimeOffset idleStart, TimerControl timers)
    {
        if (choice == IdleChoice.Keep) return;
        var running = timers.Tracker.RunningEntries;
        var taskIds = running.Select(e => e.TaskId).ToList();
        if (timers.Focus.IsActive) timers.Focus.Stop();
        foreach (var e in running) timers.Tracker.Stop(e.Id, idleStart < e.Start ? e.Start : idleStart, prompt: choice == IdleChoice.Discard);
        if (choice == IdleChoice.DiscardAndContinue)
            foreach (var t in taskIds) timers.Tracker.Start(t);
    }
}
