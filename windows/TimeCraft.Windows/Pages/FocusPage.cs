using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Shapes;
using TimeCraft.Core;
using TimeCraft.Windows.UI;

namespace TimeCraft.Windows.Pages;

/// <summary>Focus sessions: countdown, controls, today's intervals and focus patterns.</summary>
public sealed class FocusPage : PageBase
{
    readonly TextBlock phase = Ui.Text("", 18, bold: true);
    readonly TextBlock countdown = Ui.Text("25:00", 64, bold: true);
    readonly ProgressRing ring = new() { IsIndeterminate = false, Width = 220, Height = 220, Maximum = 100 };
    readonly TextBlock today = Ui.Text("", 15);
    readonly StackPanel controls = new() { Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Center };
    readonly ComboBox taskBox = new() { MinWidth = 320, PlaceholderText = "No task (focus without recording)" };
    readonly ComboBox presetBox = new() { MinWidth = 220 };
    readonly StackPanel todayList = new() { Spacing = 4 };
    readonly Grid week = new() { Height = 120, ColumnSpacing = 6 };
    readonly Grid hours = new() { Height = 100, ColumnSpacing = 2 };
    List<TaskItem> tasks = [];
    List<FocusPreset> presets = [];

    public FocusPage()
    {
        var dial = new Grid { HorizontalAlignment = HorizontalAlignment.Center };
        dial.Children.Add(ring);
        var centre = Ui.Col(phase, countdown);
        centre.HorizontalAlignment = HorizontalAlignment.Center;
        centre.VerticalAlignment = VerticalAlignment.Center;
        phase.HorizontalAlignment = countdown.HorizontalAlignment = HorizontalAlignment.Center;
        dial.Children.Add(centre);
        today.HorizontalAlignment = HorizontalAlignment.Center;
        var pickers = Ui.Row(taskBox, presetBox);
        pickers.HorizontalAlignment = HorizontalAlignment.Center;
        var left = Ui.Col(dial, today, pickers, controls);
        left.Spacing = 14;
        var right = Ui.Col(
            Ui.Card(Ui.Col(Ui.Text("Today", bold: true), todayList)),
            Ui.Card(Ui.Col(Ui.Text("Completed intervals, last 7 days", bold: true), week)),
            Ui.Card(Ui.Col(Ui.Text("When you focus (last 30 days, by hour)", bold: true), hours)));
        right.Spacing = 12;
        var g = new Grid { ColumnSpacing = 24 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        Grid.SetColumn(right, 1);
        g.Children.Add(left);
        g.Children.Add(right);
        Content = Ui.Scroll(Ui.Col(Ui.Heading("Focus"), g));
    }

    public override void Refresh()
    {
        var f = App.Focus;
        var settings = Tr.Settings.Focus;
        tasks = Tr.TaskChoices(f.TaskId);
        taskBox.Items.Clear();
        taskBox.Items.Add("No task (focus without recording)");
        foreach (var t in tasks) taskBox.Items.Add(Tr.Path(t.Id));
        var current = f.TaskId ?? Tr.RunningEntries.LastOrDefault()?.TaskId ?? Tr.LastTaskId;
        taskBox.SelectedIndex = current is { } c ? tasks.FindIndex(t => t.Id == c) + 1 : 0;
        presets = settings.Presets;
        presetBox.Items.Clear();
        foreach (var p in presets) presetBox.Items.Add(p.ToString());
        presetBox.SelectedIndex = Math.Max(0, presets.FindIndex(p => p.Id == (f.IsActive ? f.Preset.Id : settings.SelectedPreset.Id)));
        taskBox.IsEnabled = presetBox.IsEnabled = !f.IsActive;

        controls.Children.Clear();
        if (!settings.Enabled)
        {
            controls.Children.Add(Ui.Text("Focus is turned off in Settings › Focus.", secondary: true));
        }
        else if (!f.IsActive)
        {
            controls.Children.Add(Ui.Button("Start focus", StartFocus, "", accent: true));
        }
        else
        {
            controls.Children.Add(f.IsPaused
                ? Ui.Button(f.IsReady ? "Start " + FocusEngine.Title(f.Phase!.Value).ToLowerInvariant() : "Resume", f.Resume, "", accent: true)
                : Ui.Button("Pause", f.Pause, ""));
            controls.Children.Add(Ui.Button("Skip", f.Skip, ""));
            controls.Children.Add(Ui.Button("End session", f.Stop, ""));
        }

        var day = DateTime.Today;
        var done = Tr.CompletedFocusCount(day);
        today.Text = $"{done} of {settings.DailyTarget} focus intervals today";

        todayList.Children.Clear();
        var todays = Tr.Data.FocusIntervals.Where(i => i.Start.ToLocalTime().Date == day).OrderByDescending(i => i.Start).ToList();
        if (todays.Count == 0) todayList.Children.Add(Ui.Text("No intervals yet today.", secondary: true));
        foreach (var i in todays.Take(20))
        {
            var mark = i.Completed ? "✓" : "–";
            var what = i.TaskId is { } t ? Tr.Path(t) : "No task";
            todayList.Children.Add(Ui.Text($"{mark} {Ui.LocalTime(i.Start)}  {FocusEngine.Title(i.Phase)} · {Tr.Format((i.End - i.Start).TotalSeconds)} · {what}", secondary: !i.Completed));
        }

        Bars(week, Enumerable.Range(0, 7).Select(n => day.AddDays(n - 6)).Select(d => (d.ToString("ddd"), (double)Tr.CompletedFocusCount(d))).ToList(), labels: true);
        var since = Clock.Now().AddDays(-30);
        var byHour = new double[24];
        foreach (var i in Tr.Data.FocusIntervals.Where(i => i.Phase == FocusPhase.Work && i.Completed && i.Start >= since)) byHour[i.Start.ToLocalTime().Hour]++;
        Bars(hours, byHour.Select((v, h) => ($"{h:00}:00", v)).ToList(), labels: false);
        Tick();
    }

    void StartFocus()
    {
        var task = taskBox.SelectedIndex > 0 ? tasks[taskBox.SelectedIndex - 1].Id : (Guid?)null;
        var preset = presetBox.SelectedIndex >= 0 && presetBox.SelectedIndex < presets.Count ? presets[presetBox.SelectedIndex].Id : (Guid?)null;
        if (task is { } t) App.Timers.Start(t, withFocus: true, presetId: preset);
        else App.Focus.StartWork(null, preset);
    }

    static void Bars(Grid grid, List<(string Label, double Value)> data, bool labels)
    {
        grid.Children.Clear();
        grid.ColumnDefinitions.Clear();
        grid.RowDefinitions.Clear();
        grid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        if (labels) grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var max = Math.Max(1, data.Count == 0 ? 1 : data.Max(d => d.Value));
        for (var i = 0; i < data.Count; i++)
        {
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var (label, value) = data[i];
            var bar = new Rectangle { VerticalAlignment = VerticalAlignment.Bottom, RadiusX = 2, RadiusY = 2, Fill = (Microsoft.UI.Xaml.Media.Brush)Application.Current.Resources["AccentFillColorDefaultBrush"] };
            var cell = new Grid { Background = new Microsoft.UI.Xaml.Media.SolidColorBrush(Microsoft.UI.Colors.Transparent) };
            cell.Children.Add(bar);
            cell.SizeChanged += (_, e) => bar.Height = value > 0 ? Math.Max(2, e.NewSize.Height * value / max) : 0;
            ToolTipService.SetToolTip(cell, $"{label}: {value:0}");
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(cell, $"{label}: {value:0}");
            Grid.SetColumn(cell, i);
            grid.Children.Add(cell);
            if (labels)
            {
                var t = Ui.Text(label, 11, secondary: true);
                t.HorizontalAlignment = HorizontalAlignment.Center;
                Grid.SetColumn(t, i);
                Grid.SetRow(t, 1);
                grid.Children.Add(t);
            }
        }
    }

    public override void Tick()
    {
        var f = App.Focus;
        if (f.Phase is { } p)
        {
            phase.Text = FocusEngine.Title(p) + (f.IsReady ? " · ready" : f.IsPaused ? " · paused" : "") + (f.TaskId is { } t ? "" : "");
            countdown.Text = Dialogs.Countdown(f.Remaining());
            ring.Value = f.Progress() * 100;
        }
        else
        {
            var preset = presetBox.SelectedIndex >= 0 && presetBox.SelectedIndex < presets.Count ? presets[presetBox.SelectedIndex] : Tr.Settings.Focus.SelectedPreset;
            phase.Text = "Ready to focus";
            countdown.Text = $"{preset.WorkMinutes}:00";
            ring.Value = 0;
        }
    }
}
