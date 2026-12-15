using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using TimeCraft.Core;
using TimeCraft.Windows.Native;
using TimeCraft.Windows.Pages;
using TimeCraft.Windows.UI;
using Windows.System;

namespace TimeCraft.Windows;

/// <summary>The main window: navigation, the running-timer bar, tray icon, hotkey and app-wide prompts.</summary>
public sealed class MainWindow : Window
{
    readonly AppState app;
    readonly NavigationView nav = new() { IsSettingsVisible = false, PaneDisplayMode = NavigationViewPaneDisplayMode.Left, IsBackButtonVisible = NavigationViewBackButtonVisible.Collapsed, OpenPaneLength = 210 };
    readonly Grid root = new();
    readonly StackPanel runningBar = new() { Spacing = 6 };
    readonly Border runningHost;
    readonly InfoBar banner = new() { IsOpen = false, IsClosable = true };
    readonly Dictionary<string, PageBase> pages = [];
    readonly MessageWindow native = new();
    PageBase? current;
    bool quitting;

    static readonly (string Tag, string Title, string Glyph)[] Sections =
    [
        ("projects", "Projects", ""),
        ("entries", "Time Entries", ""),
        ("reports", "Reports", ""),
        ("focus", "Focus", ""),
        ("diary", "Diary", ""),
        ("settings", "Settings", ""),
    ];

    public MainWindow()
    {
        Ui.Window = this;
        app = AppState.Create(DispatcherQueue);
        Title = "TimeCraft";
        AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "Assets", "TimeCraft.ico"));
        AppWindow.Resize(new global::Windows.Graphics.SizeInt32(Math.Max(800, app.Prefs.WindowWidth), Math.Max(560, app.Prefs.WindowHeight)));
        SystemBackdrop = new MicaBackdrop();

        foreach (var (tag, title, glyph) in Sections)
            nav.MenuItems.Add(new NavigationViewItem { Content = title, Tag = tag, Icon = new FontIcon { Glyph = glyph } });
        nav.SelectionChanged += (_, e) => { if (e.SelectedItem is NavigationViewItem i && i.Tag is string t) Show(t); };

        runningHost = new Border { Child = runningBar, Padding = new Thickness(16, 10, 16, 10), Visibility = Visibility.Collapsed };
        var content = new Grid();
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        content.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        Grid.SetRow(banner, 1);
        content.Children.Add(runningHost);
        content.Children.Add(banner);
        var pageHost = new ContentControl { HorizontalContentAlignment = HorizontalAlignment.Stretch, VerticalContentAlignment = VerticalAlignment.Stretch };
        Grid.SetRow(pageHost, 2);
        content.Children.Add(pageHost);
        nav.Content = content;
        root.Children.Add(nav);
        Content = root;
        pageHostRef = pageHost;

        AddShortcuts();
        ApplyAppearance();

        app.DataChanged += () => { current?.Refresh(); UpdateRunning(); };
        app.Ticked += () => { current?.Tick(); UpdateRunningTimes(); UpdateTray(); };
        app.AppearanceChanged += ApplyAppearance;
        app.TeamsChanged += RefreshTeamNav;
        app.Notify += (title, body) => native.Notify(title, body);
        app.DiaryRequested += e => _ = Dialogs.Diary(e);
        app.IdleReturned += since => _ = Dialogs.IdleReturn(since);

        native.TrayClicked += ShowWindow;
        native.TrayMenuRequested += ShowTrayMenu;
        native.HotkeyPressed += () => app.Timers.ToggleLast();
        native.TaskbarCreated += UpdateTray;

        AppWindow.Closing += (_, e) =>
        {
            SaveWindowSize();
            if (!quitting && app.Prefs.CloseToTray)
            {
                e.Cancel = true;
                AppWindow.Hide();
                return;
            }
            Quit();
        };
        Closed += (_, _) => Quit();

        ListenForSecondLaunch();
    }

    readonly ContentControl pageHostRef;

    public void Start(bool showWindow)
    {
        nav.SelectedItem = nav.MenuItems[0];
        RefreshTeamNav();
        UpdateRunning();
        UpdateTray();
        if (!native.SetHotkey(app.Tracker.Settings.HotkeyEnabled))
            ShowBanner("Ctrl+Alt+Shift+T is used by another app, so the TimeCraft hotkey is off.", InfoBarSeverity.Warning);
        if (app.Store.LoadFailed)
            ShowBanner((app.Store.LoadError ?? "Your data could not be read.") + " Restore a backup in Settings › Backups. Nothing is saved until then.", InfoBarSeverity.Error);
        if (Program.SmokeTestResult is { } result)
        {
            Activate();
            SmokeTest.Run(this, result);
            return;
        }
        Startup.Refresh();
        if (showWindow) Activate();
    }

    internal void QuitForTest()
    {
        quitting = true;
        Close();
    }

    public void ApplyHotkey() => native.SetHotkey(app.Tracker.Settings.HotkeyEnabled);

    void Show(string tag)
    {
        if (!pages.TryGetValue(tag, out var page))
        {
            page = tag.StartsWith("team:", StringComparison.Ordinal) && Guid.TryParse(tag[5..], out var team) ? new TeamPage(team) : tag switch
            {
                "entries" => new EntriesPage(),
                "reports" => new ReportsPage(),
                "focus" => new FocusPage(),
                "diary" => new DiaryPage(),
                "settings" => new SettingsPage(this),
                _ => new ProjectsPage(),
            };
            pages[tag] = page;
        }
        current = page;
        page.Refresh();
        pageHostRef.Content = page;
    }

    public void Navigate(string tag)
    {
        var item = nav.MenuItems.OfType<NavigationViewItem>().FirstOrDefault(i => (string)i.Tag == tag);
        if (item is not null) nav.SelectedItem = item;
    }

    /// <summary>One sidebar item per team, with a badge for open join requests.</summary>
    public void RefreshTeamNav()
    {
        foreach (var old in nav.MenuItems.OfType<NavigationViewItemBase>().Where(i => i.Tag is string t && t.StartsWith("team", StringComparison.Ordinal)).ToList())
            nav.MenuItems.Remove(old);
        var spaces = app.Teams.Spaces;
        if (spaces.Count == 0) return;
        nav.MenuItems.Add(new NavigationViewItemHeader { Content = "Teams", Tag = "team-header" });
        foreach (var s in spaces)
        {
            var tag = "team:" + GuidText.Lower(s.Id);
            var item = new NavigationViewItem { Content = s.Name, Tag = tag, Icon = new FontIcon { Glyph = "\uE716" } };
            var requests = s.IsAdmin ? s.OpenRequests.Count() : 0;
            if (requests > 0) item.InfoBadge = new InfoBadge { Value = requests };
            else if (s.Me is null) item.InfoBadge = new InfoBadge();
            nav.MenuItems.Add(item);
            if (current is TeamPage tp && tp.TeamId == s.Id) nav.SelectedItem = item;
        }
        foreach (var gone in pages.Where(p => p.Value is TeamPage tp && app.Teams.Space(tp.TeamId) is null).Select(p => p.Key).ToList())
        {
            if (pages[gone] == current) Navigate("projects");
            pages.Remove(gone);
        }
    }

    public void ShowBanner(string message, InfoBarSeverity severity = InfoBarSeverity.Informational)
    {
        banner.Message = message;
        banner.Severity = severity;
        banner.IsOpen = true;
    }

    void ApplyAppearance()
    {
        nav.FontSize = app.Prefs.FontSize;
        foreach (var p in pages.Values) p.FontSize = app.Prefs.FontSize;
        if (!string.IsNullOrEmpty(app.Prefs.FontFamily)) nav.FontFamily = new FontFamily(app.Prefs.FontFamily);
    }

    void AddShortcuts()
    {
        void Add(VirtualKey key, VirtualKeyModifiers mods, Action action)
        {
            var a = new KeyboardAccelerator { Key = key, Modifiers = mods };
            a.Invoked += (_, e) => { action(); e.Handled = true; };
            root.KeyboardAccelerators.Add(a);
        }
        for (var i = 0; i < Sections.Length; i++)
        {
            var tag = Sections[i].Tag;
            Add(VirtualKey.Number1 + i, VirtualKeyModifiers.Control, () => Navigate(tag));
        }
        Add((VirtualKey)187, VirtualKeyModifiers.Control, () => app.SetFontSize(app.Prefs.FontSize + 1)); // Ctrl+=
        Add(VirtualKey.Add, VirtualKeyModifiers.Control, () => app.SetFontSize(app.Prefs.FontSize + 1));
        Add((VirtualKey)189, VirtualKeyModifiers.Control, () => app.SetFontSize(app.Prefs.FontSize - 1)); // Ctrl+-
        Add(VirtualKey.Subtract, VirtualKeyModifiers.Control, () => app.SetFontSize(app.Prefs.FontSize - 1));
        Add(VirtualKey.Number0, VirtualKeyModifiers.Control, () => app.SetFontSize(14));
        Add(VirtualKey.N, VirtualKeyModifiers.Control, () => _ = Dialogs.EditEntry(null));
        Add(VirtualKey.S, VirtualKeyModifiers.Control | VirtualKeyModifiers.Shift, () => app.Timers.StopAll());
    }

    // MARK: Running timers

    readonly List<(TimeEntry Entry, TextBlock Time)> runningRows = [];
    TextBlock? focusText;

    void UpdateRunning()
    {
        runningBar.Children.Clear();
        runningRows.Clear();
        focusText = null;
        var tr = app.Tracker;
        var focus = app.Focus;
        foreach (var e in tr.RunningEntries)
        {
            var time = Ui.Text(tr.Format(Tracker.RawSeconds(e, Clock.Now()), withSeconds: true), 20, bold: true);
            time.FontFeatures();
            var id = e.Id;
            var row = Ui.Row(
                Ui.Dot(tr.ColorHex(e.TaskId), 12),
                Ui.Text(tr.Path(e.TaskId), bold: true),
                e.Note.Length > 0 ? Ui.Text("· " + e.Note, secondary: true) : null,
                time,
                Ui.Button("Stop", () => app.Timers.Stop(id), "", "Stop this timer"),
                Ui.Button("Earlier", () => _ = Dialogs.MoveStart(id), "", "Move the start time"));
            runningBar.Children.Add(row);
            runningRows.Add((e, time));
        }
        if (focus.IsActive)
        {
            focusText = Ui.Text(FocusLine(), bold: true);
            var buttons = Ui.Row(focusText,
                focus.IsPaused ? Ui.Button(focus.IsReady ? "Start" : "Resume", focus.Resume, "") : Ui.Button("Pause", focus.Pause, ""),
                Ui.Button("Skip", focus.Skip, ""),
                Ui.Button("End session", focus.Stop, ""));
            runningBar.Children.Add(buttons);
        }
        runningHost.Visibility = runningBar.Children.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        runningHost.Background = (Brush)Application.Current.Resources["LayerFillColorDefaultBrush"];
        UpdateTray();
    }

    string FocusLine()
    {
        var f = app.Focus;
        if (f.Phase is not { } p) return "";
        var task = f.TaskId is { } t ? " · " + app.Tracker.Path(t) : "";
        var state = f.IsReady ? " (ready)" : f.IsPaused ? " (paused)" : "";
        return $"{FocusEngine.Title(p)}{state} {Dialogs.Countdown(f.Remaining())}{task}";
    }

    void UpdateRunningTimes()
    {
        var now = Clock.Now();
        foreach (var (e, t) in runningRows) t.Text = app.Tracker.Format(Tracker.RawSeconds(e, now), withSeconds: true);
        if (focusText is not null) focusText.Text = FocusLine();
        if (runningRows.Any(r => !r.Entry.IsRunning) || runningRows.Count != app.Tracker.RunningEntries.Count) UpdateRunning();
    }

    // MARK: Tray

    string lastTip = "";
    bool lastRunning;

    void UpdateTray()
    {
        var tr = app.Tracker;
        var s = tr.Settings;
        var running = tr.RunningEntries;
        var parts = new List<string> { "TimeCraft" };
        if (running.Count > 0)
        {
            var e = running[^1];
            if (s.MenuShowRunningTime) parts.Add(tr.Format(Tracker.RawSeconds(e, Clock.Now())));
            parts.Add(tr.Path(e.TaskId));
        }
        else parts.Add("No timer running");
        if (s.MenuShowDailyTotal || running.Count == 0) parts.Add("Today " + tr.Format(tr.TodaySeconds()));
        if (app.Focus.IsActive) parts.Add(FocusLine());
        var tip = string.Join("\n", parts);
        if (tip == lastTip && lastRunning == running.Count > 0) return;
        lastTip = tip;
        lastRunning = running.Count > 0;
        native.ShowTray(tip, running.Count > 0);
    }

    void ShowTrayMenu()
    {
        var tr = app.Tracker;
        var items = new List<(int, string, bool)>();
        var recent = tr.RecentTasks(6);
        var running = tr.RunningEntries;
        foreach (var e in running) items.Add((100 + running.IndexOf(e), "Stop " + tr.Path(e.TaskId), true));
        if (running.Count > 0) items.Add((0, "", true));
        for (var i = 0; i < recent.Count; i++)
            items.Add((200 + i, (app.Timers.IsActive(recent[i].Id) ? "■ " : "▶ ") + tr.Path(recent[i].Id), true));
        if (recent.Count > 0) items.Add((0, "", true));
        items.Add((1, "Show TimeCraft", true));
        items.Add((2, "New time entry…", !tr.ReadOnly));
        items.Add((0, "", true));
        items.Add((3, "Quit TimeCraft", true));
        var chosen = native.ShowMenu(items);
        if (chosen >= 200 && chosen - 200 < recent.Count) app.Timers.Toggle(recent[chosen - 200].Id);
        else if (chosen >= 100 && chosen - 100 < running.Count) app.Timers.Stop(running[chosen - 100].Id);
        else if (chosen == 1) ShowWindow();
        else if (chosen == 2) { ShowWindow(); _ = Dialogs.EditEntry(null); }
        else if (chosen == 3) { quitting = true; Close(); }
    }

    public void ShowWindow()
    {
        AppWindow.Show();
        if (AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Minimized } op) op.Restore();
        Activate();
        Win32.SetForegroundWindow(Ui.Hwnd);
    }

    void ListenForSecondLaunch()
    {
        var signal = Program.ShowSignal;
        if (signal is null) return;
        var thread = new Thread(() =>
        {
            while (signal.WaitOne()) DispatcherQueue.TryEnqueue(ShowWindow);
        }) { IsBackground = true, Name = "TimeCraft show signal" };
        thread.Start();
    }

    void SaveWindowSize()
    {
        if (AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Restored })
        {
            app.Prefs.WindowWidth = AppWindow.Size.Width;
            app.Prefs.WindowHeight = AppWindow.Size.Height;
            app.SavePrefs();
        }
    }

    bool shutDown;
    void Quit()
    {
        if (shutDown) return;
        shutDown = true;
        quitting = true;
        app.Shutdown();
        native.Dispose();
        Application.Current.Exit();
    }
}

internal static class TextExtensions
{
    /// <summary>Tabular digits so running times do not jiggle.</summary>
    public static void FontFeatures(this TextBlock t) => t.FontFamily = new FontFamily("Segoe UI Variable Text, Segoe UI");
}
