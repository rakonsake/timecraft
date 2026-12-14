namespace TimeCraft.Core;

/// <summary>
/// Pomodoro-style focus sessions tied to time recording (FocusEngine and TimerControl in Focus.swift).
/// A work interval records time on its task; when it ends, recording stops and a break begins.
/// Call <see cref="Tick"/> about once a second from the UI thread.
/// </summary>
public sealed class FocusEngine(Tracker tracker)
{
    readonly Tracker tr = tracker;
    DateTimeOffset? phaseStart;
    readonly List<Guid> currentEntryIds = [];

    public FocusPhase? Phase { get; private set; }
    public DateTimeOffset? EndsAt { get; private set; }
    public double? PausedRemaining { get; private set; }
    public int CycleCount { get; private set; }
    public Guid? TaskId { get; private set; }
    public FocusPreset Preset { get; private set; } = new();

    /// <summary>Raised when an interval ends by itself: title and message for a notification.</summary>
    public event Action<string, string>? Alarm;
    /// <summary>Raised whenever the state changes.</summary>
    public event Action? StateChanged;

    FocusSettings Settings => tr.Settings.Focus;
    public bool IsActive => Phase is not null;
    public bool IsPaused => PausedRemaining is not null;
    /// <summary>A phase is prepared but has not started (waiting for the user).</summary>
    public bool IsReady => PausedRemaining is not null && phaseStart is null;
    public bool IsWorking => Phase == FocusPhase.Work && phaseStart is not null && PausedRemaining is null;

    public double Length(FocusPhase p, FocusPreset? preset = null)
    {
        var pr = preset ?? Preset;
        return p switch
        {
            FocusPhase.Work => Math.Max(1, pr.WorkMinutes) * 60,
            FocusPhase.ShortBreak => Math.Max(1, pr.ShortBreakMinutes) * 60,
            _ => Math.Max(1, pr.LongBreakMinutes) * 60,
        };
    }

    public double Remaining(DateTimeOffset? now = null)
    {
        if (PausedRemaining is { } p) return p;
        return EndsAt is { } e ? Math.Max(0, (e - (now ?? Clock.Now())).TotalSeconds) : 0;
    }

    public double Progress(DateTimeOffset? now = null) => Phase is { } p ? 1 - Remaining(now) / Length(p) : 0;

    public static string Title(FocusPhase p) => p switch { FocusPhase.Work => "Focus", FocusPhase.ShortBreak => "Short break", _ => "Long break" };

    // MARK: Controls

    public void StartWork(Guid? taskId, Guid? presetId = null)
    {
        if (tr.ReadOnly || !Settings.Enabled) return;
        if (IsActive) FinishCurrentWithoutAdvancing();
        CycleCount = 0;
        Preset = Settings.Preset(presetId);
        TaskId = taskId;
        Begin(FocusPhase.Work);
    }

    public void Pause()
    {
        if (Phase is null || EndsAt is not { } e || PausedRemaining is not null) return;
        PausedRemaining = Math.Max(0, (e - Clock.Now()).TotalSeconds);
        EndsAt = null;
        if (Phase == FocusPhase.Work) StopTaskTimer(prompt: false);
        StateChanged?.Invoke();
    }

    public void Resume()
    {
        if (Phase is not { } p || PausedRemaining is not { } r) return;
        phaseStart ??= Clock.NowWholeSeconds();
        EndsAt = Clock.Now().AddSeconds(r);
        PausedRemaining = null;
        if (p == FocusPhase.Work) StartRecording();
        StateChanged?.Invoke();
    }

    public void Skip()
    {
        if (IsReady) Advance(Phase ?? FocusPhase.Work, countedWork: false, announce: false);
        else Finish(completed: false);
    }

    /// <summary>Ends the whole session.</summary>
    public void Stop()
    {
        if (Phase is null) return;
        FinishCurrentWithoutAdvancing();
        Reset();
    }

    public void Reset()
    {
        Phase = null;
        EndsAt = null;
        PausedRemaining = null;
        phaseStart = null;
        CycleCount = 0;
        StateChanged?.Invoke();
    }

    public void Tick(DateTimeOffset? now = null)
    {
        if (Phase is null || EndsAt is not { } e || PausedRemaining is not null) return;
        if ((now ?? Clock.Now()) >= e) Finish(completed: true);
    }

    // MARK: Internals

    void StartRecording()
    {
        if (TaskId is not { } t) return;
        tr.Start(t);
        if (tr.RunningEntry(t) is { } e && !currentEntryIds.Contains(e.Id)) currentEntryIds.Add(e.Id);
    }

    void Begin(FocusPhase p)
    {
        Phase = p;
        phaseStart = Clock.NowWholeSeconds();
        EndsAt = Clock.Now().AddSeconds(Length(p));
        PausedRemaining = null;
        currentEntryIds.Clear();
        if (p == FocusPhase.Work) StartRecording();
        StateChanged?.Invoke();
    }

    void Prepare(FocusPhase p)
    {
        Phase = p;
        phaseStart = null;
        EndsAt = null;
        currentEntryIds.Clear();
        PausedRemaining = Length(p);
        StateChanged?.Invoke();
    }

    void Record(bool completed)
    {
        if (Phase is not { } p || phaseStart is not { } s) return;
        var now = Clock.NowWholeSeconds();
        var end = EndsAt is { } e && e < now ? Tracker.WholeSeconds(e) : now;
        var links = currentEntryIds.Where(id => tr.Entry(id) is not null).ToList();
        tr.Change(d => d.FocusIntervals.Add(new FocusInterval
        {
            TaskId = TaskId, Phase = p, Start = s, End = end < s ? s : end, Completed = completed, EntryIds = links,
        }));
    }

    void FinishCurrentWithoutAdvancing()
    {
        if (Phase is not { } p) return;
        if (phaseStart is not null) Record(completed: false);
        if (p == FocusPhase.Work) StopTaskTimer(prompt: phaseStart is not null);
    }

    void Finish(bool completed)
    {
        if (Phase is not { } p) return;
        // If the PC slept past the end of the interval, stop recording at the planned end.
        var now = Clock.Now();
        var stopAt = EndsAt is { } e && e < now ? e : now;
        Record(completed);
        if (p == FocusPhase.Work) StopTaskTimer(prompt: true, at: stopAt);
        Advance(p, countedWork: p == FocusPhase.Work && completed, announce: completed);
    }

    void Advance(FocusPhase after, bool countedWork, bool announce)
    {
        if (after == FocusPhase.Work)
        {
            if (countedWork) CycleCount++;
            var isLong = CycleCount >= Math.Max(1, Preset.IntervalsBeforeLongBreak);
            if (isLong) CycleCount = 0;
            var next = isLong ? FocusPhase.LongBreak : FocusPhase.ShortBreak;
            if (announce)
            {
                var done = tr.CompletedFocusCount(Clock.Now().LocalDateTime.Date);
                Alarm?.Invoke("Focus interval done", $"{done} of {Settings.DailyTarget} today. Time for a {(isLong ? "long" : "short")} break.");
            }
            if (Settings.AutoStartBreaks) Begin(next); else Prepare(next);
        }
        else
        {
            if (announce) Alarm?.Invoke("Break is over", "Ready for the next focus interval?");
            if (Settings.AutoStartWork) Begin(FocusPhase.Work); else Prepare(FocusPhase.Work);
        }
    }

    void StopTaskTimer(bool prompt, DateTimeOffset? at = null)
    {
        if (TaskId is { } t && tr.RunningEntry(t) is { } r) tr.Stop(r.Id, at, prompt);
    }
}

/// <summary>The one place timers start and stop from the UI, so a focus session and its recording stay together.</summary>
public sealed class TimerControl(Tracker tracker, FocusEngine focus)
{
    public Tracker Tracker { get; } = tracker;
    public FocusEngine Focus { get; } = focus;

    /// <summary>Starts recording on a task. With Focus on (or <paramref name="withFocus"/>), starts a focus session too.</summary>
    public void Start(Guid taskId, bool? withFocus = null, Guid? presetId = null)
    {
        var f = Tracker.Settings.Focus;
        if (f.Enabled && (withFocus ?? f.FocusOnStart))
        {
            var presets = f.Presets;
            var taskPreset = Tracker.Task(taskId)?.FocusPresetId is { } id && presets.Any(p => p.Id == id) ? id : (Guid?)null;
            Focus.StartWork(taskId, presetId ?? taskPreset ?? f.SelectedPresetId);
        }
        else
        {
            if (Focus.IsActive && !Tracker.Settings.AllowSimultaneousTimers) Focus.Stop();
            Tracker.Start(taskId);
        }
    }

    public void Stop(Guid entryId)
    {
        if (Tracker.Entry(entryId) is not { } e) return;
        if (Focus.IsActive && Focus.TaskId == e.TaskId) Focus.Stop();
        else Tracker.Stop(entryId);
    }

    public void Toggle(Guid taskId)
    {
        if (Tracker.RunningEntry(taskId) is { } r) Stop(r.Id);
        else if (Focus.IsActive && Focus.TaskId == taskId) Focus.Stop();
        else Start(taskId);
    }

    public void StopAll()
    {
        if (Focus.IsActive) Focus.Stop();
        Tracker.StopAll();
    }

    /// <summary>Global hotkey: stop whatever runs, or restart the last task.</summary>
    public void ToggleLast()
    {
        if (Focus.IsActive || Tracker.RunningEntries.Count > 0) StopAll();
        else if (Tracker.LastTaskId is { } last) Start(last);
    }

    public bool IsActive(Guid taskId) => Tracker.RunningEntry(taskId) is not null || (Focus.IsActive && Focus.TaskId == taskId);
}
