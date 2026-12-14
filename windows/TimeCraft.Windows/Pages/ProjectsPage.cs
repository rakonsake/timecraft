using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using TimeCraft.Core;
using TimeCraft.Windows.UI;

namespace TimeCraft.Windows.Pages;

/// <summary>Clients, projects and tasks, with a play button on every task.</summary>
public sealed class ProjectsPage : PageBase
{
    readonly StackPanel list = new() { Spacing = 12 };
    readonly StackPanel recent = new() { Orientation = Orientation.Horizontal, Spacing = 8 };
    readonly TextBox search = new() { PlaceholderText = "Find a task or project", MinWidth = 260 };
    readonly CheckBox focusBox = new() { Content = "Focus" };
    readonly ComboBox presetBox = new() { MinWidth = 200 };
    readonly Dictionary<Guid, TextBlock> taskTimes = [];
    readonly HashSet<Guid> collapsed = [];
    bool showArchived, showCompleted = true;
    List<FocusPreset> presets = [];

    public ProjectsPage()
    {
        search.TextChanged += (_, _) => Refresh();
        ToolTipService.SetToolTip(focusBox, "Start a focus session (work and break intervals) when you press play");
        focusBox.Checked += (_, _) => { if (!Tr.ReadOnly && !Tr.Settings.Focus.FocusOnStart) Tr.Change(_ => Tr.Settings.Focus.FocusOnStart = true); };
        focusBox.Unchecked += (_, _) => { if (!Tr.ReadOnly && Tr.Settings.Focus.FocusOnStart) Tr.Change(_ => Tr.Settings.Focus.FocusOnStart = false); };
        presetBox.SelectionChanged += (_, _) =>
        {
            if (!Tr.ReadOnly && presetBox.SelectedIndex >= 0 && presetBox.SelectedIndex < presets.Count && Tr.Settings.Focus.SelectedPresetId != presets[presetBox.SelectedIndex].Id)
                Tr.Change(_ => Tr.Settings.Focus.SelectedPresetId = presets[presetBox.SelectedIndex].Id);
        };
        var toolbar = Ui.Row(
            Ui.Button("New Client", () => _ = Dialogs.EditClient(null), ""),
            Ui.Button("New Project", () => _ = Dialogs.EditProject(null), "", accent: true),
            Ui.Button("New Entry", () => _ = Dialogs.EditEntry(null), ""),
            search,
            Ui.Check("Archived", false, v => { showArchived = v; Refresh(); }),
            Ui.Check("Completed tasks", true, v => { showCompleted = v; Refresh(); }));
        var focusRow = Ui.Row(focusBox, presetBox);
        var layout = new Grid { RowSpacing = 12 };
        layout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        layout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        layout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        layout.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        var head = Ui.Row(Ui.Heading("Projects"), focusRow);
        head.Spacing = 24;
        layout.Children.Add(head);
        Grid.SetRow(toolbar, 1);
        layout.Children.Add(toolbar);
        var recentScroll = new ScrollViewer { Content = recent, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled };
        Grid.SetRow(recentScroll, 2);
        layout.Children.Add(recentScroll);
        var scroll = Ui.Scroll(list);
        Grid.SetRow(scroll, 3);
        layout.Children.Add(scroll);
        Content = layout;
    }

    public override void Refresh()
    {
        var f = Tr.Settings.Focus;
        focusBox.Visibility = presetBox.Visibility = f.Enabled ? Visibility.Visible : Visibility.Collapsed;
        focusBox.IsChecked = f.FocusOnStart;
        presets = f.Presets;
        presetBox.Items.Clear();
        foreach (var p in presets) presetBox.Items.Add(p.ToString());
        presetBox.SelectedIndex = Math.Max(0, presets.FindIndex(p => p.Id == f.SelectedPreset.Id));

        recent.Children.Clear();
        foreach (var t in Tr.RecentTasks(8))
        {
            var id = t.Id;
            var active = App.Timers.IsActive(id);
            var b = Ui.Button(Tr.Path(id), () => App.Timers.Toggle(id), active ? "" : "", active ? "Stop" : "Start");
            recent.Children.Add(b);
        }

        list.Children.Clear();
        taskTimes.Clear();
        var q = search.Text.Trim();
        bool Match(string s) => q.Length == 0 || s.Contains(q, StringComparison.CurrentCultureIgnoreCase);

        if (Tr.Data.Projects.Count == 0)
        {
            list.Children.Add(Ui.Card(Ui.Col(
                Ui.Subheading("Welcome to TimeCraft"),
                Ui.Text("Add a project, then add tasks to it. Press ▶ on a task to start its timer. Press Ctrl+Alt+Shift+T anywhere to stop the timer or restart the last task.", wrap: true),
                Ui.Row(Ui.Button("New Project", () => _ = Dialogs.EditProject(null), "", accent: true),
                       Ui.Button("Import CSV…", () => _ = Dialogs.ImportCsv(), "")))));
            return;
        }

        var groups = Tr.Data.Projects
            .Where(p => showArchived || !p.Archived)
            .GroupBy(p => p.ClientId)
            .OrderBy(g => g.Key is null ? 1 : 0).ThenBy(g => Tr.Client(g.Key)?.Name ?? "", StringComparer.CurrentCultureIgnoreCase);
        var shownClients = new HashSet<Guid>();
        foreach (var g in groups)
        {
            var client = Tr.Client(g.Key);
            var projects = g.OrderBy(p => p.Archived).ThenBy(p => p.Name, StringComparer.CurrentCultureIgnoreCase)
                .Where(p => Match(p.Name) || Match(client?.Name ?? "") || Tr.TasksFor(p.Id).Any(t => Match(t.Name))).ToList();
            if (projects.Count == 0) continue;
            if (client is not null) shownClients.Add(client.Id);
            list.Children.Add(ClientHeader(client));
            foreach (var p in projects) list.Children.Add(ProjectCard(p, q.Length > 0 && !Match(p.Name) && !Match(client?.Name ?? "") ? Match : null));
        }
        foreach (var c in Tr.Data.Clients.Where(c => !shownClients.Contains(c.Id) && Match(c.Name)).OrderBy(c => c.Name))
            list.Children.Add(ClientHeader(c));
    }

    FrameworkElement ClientHeader(Client? c)
    {
        if (c is null) return Ui.Text("No client", 15, bold: true, secondary: true);
        var menu = new MenuFlyout();
        AddItem(menu, "New project for this client", () => _ = Dialogs.EditProject(null, c.Id));
        AddItem(menu, "Edit client", () => _ = Dialogs.EditClient(c));
        AddItem(menu, "Delete client", async () =>
        {
            if (await Ui.Confirm("Delete client?", $"\"{c.Name}\" is removed. Its projects stay, without a client.")) Tr.DeleteClient(c.Id);
        });
        var more = new Button { Content = Ui.Icon(""), Flyout = menu, Padding = new Thickness(6, 2, 6, 2) };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(more, "Client actions");
        return Ui.Row(Ui.Text(c.Name, 15, bold: true), more);
    }

    static void AddItem(MenuFlyout menu, string text, Action action)
    {
        var i = new MenuFlyoutItem { Text = text };
        i.Click += (_, _) => action();
        menu.Items.Add(i);
    }

    FrameworkElement ProjectCard(Project p, Func<string, bool>? taskFilter)
    {
        var (seconds, amount) = Tr.ProjectTotals(p.Id);
        var s = Tr.Settings;
        var summary = new List<string> { Tr.Format(seconds) };
        if (p.PlannedHours is { } ph && ph > 0) summary.Add($"of {ph:0.#} h planned");
        if (s.ShowRevenue && amount > 0) summary.Add(Tr.Money(amount));
        if (p.PlannedBudget is { } pb && pb > 0) summary.Add("budget " + Tr.Money(pb));
        if (p.DueDate is { } due) summary.Add("due " + due.ToLocalTime().ToString("d"));
        if (p.Archived) summary.Add("archived");

        var menu = new MenuFlyout();
        var team = p.TeamId is { } tid ? App.Teams.Space(tid) : null;
        // Team projects: the team's permissions decide; changes made anyway would be undone at the next sync.
        var canChange = p.TeamId is null || team?.CanChangeProjects == true;
        var canTasks = p.TeamId is null || team?.CanAddTasks(p.Id) == true;
        if (canTasks) AddItem(menu, "New task", () => _ = Dialogs.EditTask(null, p.Id));
        if (canChange) AddItem(menu, "Edit project", () => _ = Dialogs.EditProject(p));
        if (team is not null) AddItem(menu, "People on this project…", () => _ = TeamDialogs.ProjectPeople(team, p.Id));
        else if (App.Teams.Spaces.Any(x => x.IsAdmin)) AddItem(menu, "Move to a team…", () => _ = TeamDialogs.MoveToTeam(p));
        if (canChange) AddItem(menu, p.Archived ? "Unarchive" : "Archive", () => Tr.SetArchived(p.Id, !p.Archived));
        if (canChange) AddItem(menu, "Delete project", async () =>
        {
            var n = Tr.EntryCount(p.Id);
            if (await Ui.Confirm("Delete project?", $"\"{p.Name}\", its tasks and {Dialogs.Plural(n, "time entry")} are deleted. A backup is kept in Settings › Backups."))
            {
                App.SaveNow();
                try { Tr.Store.BackupNow(); } catch (IOException) { }
                Tr.DeleteProject(p.Id);
            }
        });
        var more = new Button { Content = Ui.Icon(""), Flyout = menu, Padding = new Thickness(6, 2, 6, 2) };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(more, "Project actions");
        var addTask = Ui.IconButton("", "New task", () => _ = Dialogs.EditTask(null, p.Id));
        addTask.IsEnabled = canTasks;

        var tasks = Tr.TasksFor(p.Id).Where(t => (showCompleted || !t.Completed) && (taskFilter is null || taskFilter(t.Name))).ToList();
        var body = new StackPanel { Spacing = 2 };
        foreach (var t in tasks) body.Children.Add(TaskRow(t));
        if (tasks.Count == 0) body.Children.Add(Ui.Text("No tasks yet. Add one with +.", secondary: true));
        if (p.PlannedHours is { } planned && planned > 0)
            body.Children.Insert(0, new ProgressBar { Value = Math.Min(100, seconds / 36 / planned), Maximum = 100, Margin = new Thickness(0, 0, 0, 6) });

        var isCollapsed = collapsed.Contains(p.Id);
        var toggle = Ui.IconButton(isCollapsed ? "" : "", isCollapsed ? "Expand" : "Collapse", () =>
        {
            if (!collapsed.Add(p.Id)) collapsed.Remove(p.Id);
            Refresh();
        });
        var title = Ui.Text(p.Name, 16, bold: true);
        if (p.Archived) title.Opacity = 0.6;
        var teamTag = team is null ? null : TeamDialogs.RoleTag(new TeamRole { Name = team.Name, ColorHex = "#4338CA" });
        if (teamTag is not null) ToolTipService.SetToolTip(teamTag, "Belongs to the team " + team!.Name);
        var header = Ui.Row(toggle, Ui.Dot(p.ColorHex, 12), title, teamTag, Ui.Text(string.Join(" · ", summary), secondary: true), addTask, more);
        body.Visibility = isCollapsed ? Visibility.Collapsed : Visibility.Visible;
        return Ui.Card(Ui.Col(header, body), 12);
    }

    FrameworkElement TaskRow(TaskItem t)
    {
        var id = t.Id;
        var active = App.Timers.IsActive(id);
        var play = Ui.IconButton(active ? "" : "", active ? "Stop " + t.Name : "Start " + t.Name, () => App.Timers.Toggle(id));
        if (active) play.Style = (Style)Application.Current.Resources["AccentButtonStyle"];
        play.IsEnabled = !Tr.ReadOnly && !t.Completed;
        var name = Ui.Text(t.Name);
        if (t.Completed) { name.Opacity = 0.55; name.TextDecorations = global::Windows.UI.Text.TextDecorations.Strikethrough; }
        var details = new List<string>();
        if (t.Tags.Count > 0) details.Add("#" + string.Join(" #", t.Tags));
        if (!t.Billable) details.Add("non-billable");
        var focusDone = Tr.CompletedFocusCount(id);
        if (focusDone > 0 || t.EstimatedIntervals is not null) details.Add($"{focusDone}{(t.EstimatedIntervals is { } est ? "/" + est : "")} focus");
        var time = Ui.Text(Tr.Format(Tr.TotalSeconds(id)), secondary: true);
        taskTimes[id] = time;

        // Team tasks: only managers change them (contributors may still add tasks if the team allows it).
        var team = Tr.TeamOfTask(id) is { } tid ? App.Teams.Space(tid) : null;
        var canEdit = team is null || team.CanChangeTasks(t.ProjectId);
        var menu = new MenuFlyout();
        AddItem(menu, "Add time entry…", () => _ = Dialogs.EditEntry(null, id));
        if (canEdit) AddItem(menu, "Edit task", () => _ = Dialogs.EditTask(t, t.ProjectId));
        if (canEdit) AddItem(menu, t.Completed ? "Mark as not completed" : "Mark as completed", () =>
        {
            if (!t.Completed && Tr.RunningEntry(id) is { } r) App.Timers.Stop(r.Id);
            Tr.Change(_ => t.Completed = !t.Completed);
        });
        if (canEdit) AddItem(menu, "Delete task", async () =>
        {
            var n = Tr.Data.Entries.Count(e => e.TaskId == id);
            if (await Ui.Confirm("Delete task?", $"\"{t.Name}\" and {Dialogs.Plural(n, "time entry")} are deleted."))
            {
                App.SaveNow();
                try { Tr.Store.BackupNow(); } catch (IOException) { }
                Tr.DeleteTask(id);
            }
        });
        var more = new Button { Content = Ui.Icon(""), Flyout = menu, Padding = new Thickness(6, 2, 6, 2), Background = null, BorderThickness = new Thickness(0) };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(more, "Task actions for " + t.Name);

        var g = new Grid { ColumnSpacing = 10, Padding = new Thickness(4, 2, 4, 2) };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var label = Ui.Row(name, details.Count > 0 ? Ui.Text(string.Join(" · ", details), 12, secondary: true) : null);
        Grid.SetColumn(label, 1);
        Grid.SetColumn(time, 2);
        Grid.SetColumn(more, 3);
        g.Children.Add(play);
        g.Children.Add(label);
        g.Children.Add(time);
        g.Children.Add(more);
        if (canEdit) g.DoubleTapped += (_, _) => _ = Dialogs.EditTask(t, t.ProjectId);
        return g;
    }

    public override void Tick()
    {
        foreach (var e in Tr.RunningEntries)
            if (taskTimes.TryGetValue(e.TaskId, out var t)) t.Text = Tr.Format(Tr.TotalSeconds(e.TaskId));
    }
}
