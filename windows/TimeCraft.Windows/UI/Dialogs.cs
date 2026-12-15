using System.Globalization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using TimeCraft.Core;

namespace TimeCraft.Windows.UI;

/// <summary>Editors and prompts shown as dialogs.</summary>
internal static class Dialogs
{
    static AppState App => AppState.Current;
    static Tracker Tr => App.Tracker;

    public static string Countdown(double seconds)
    {
        var s = (int)Math.Ceiling(Math.Max(0, seconds));
        return $"{s / 60}:{s % 60:00}";
    }

    internal static DateTimeOffset Combine(DateTimeOffset date, TimeSpan time)
    {
        var local = DateTime.SpecifyKind(date.Date + new TimeSpan(time.Hours, time.Minutes, 0), DateTimeKind.Unspecified);
        return new DateTimeOffset(local, TimeZoneInfo.Local.GetUtcOffset(local));
    }

    static bool SameMinute(DateTimeOffset recorded, DateTimeOffset picked)
    {
        var r = recorded.ToLocalTime();
        return Combine(r, r.TimeOfDay) == picked;
    }

    static async Task<bool> GuardReadOnly()
    {
        if (!Tr.ReadOnly) return false;
        await Ui.Info("Read-only", Tr.Store.LoadError ?? "Your data could not be read. Restore a backup in Settings first.");
        return true;
    }

    static ComboBox TaskPicker(Guid? selected, out List<TaskItem> choices)
    {
        choices = Tr.TaskChoices(selected);
        var box = new ComboBox { MinWidth = 320, PlaceholderText = "Choose a task" };
        foreach (var t in choices) box.Items.Add(Tr.Path(t.Id));
        var list = choices;
        box.SelectedIndex = selected is { } id ? list.FindIndex(t => t.Id == id) : -1;
        return box;
    }

    // MARK: Time entries

    /// <summary>Edits an entry, or adds a new one when <paramref name="existing"/> is null.</summary>
    public static async Task EditEntry(TimeEntry? existing, Guid? taskId = null)
    {
        if (await GuardReadOnly()) return;
        var choices0 = Tr.TaskChoices(existing?.TaskId ?? taskId);
        if (choices0.Count == 0)
        {
            await Ui.Info("No tasks yet", "Add a project and a task in Projects first.");
            return;
        }
        var e = existing is null
            ? Tracker.Manual(taskId ?? Tr.LastTaskId ?? choices0[0].Id)
            : Clone(existing);
        var task = TaskPicker(e.TaskId, out var choices);
        var startLocal = e.Start.ToLocalTime();
        var date = new CalendarDatePicker { Date = startLocal.Date, MinWidth = 200 };
        var start = new TimePicker { Time = startLocal.TimeOfDay, MinuteIncrement = 1 };
        var end = new TimePicker { Time = (e.End ?? Clock.Now()).ToLocalTime().TimeOfDay, MinuteIncrement = 1, IsEnabled = !e.IsRunning };
        var duration = Ui.Text("", secondary: true);
        var note = new TextBox { Text = e.Note, AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MinHeight = 60, PlaceholderText = "What did you work on?" };
        var tags = new TextBox { Text = Tags.Text(e.Tags), PlaceholderText = "meeting, research" };
        ToolTipService.SetToolTip(tags, "Separate tags with commas. The task's own tags are added automatically.");
        Guid? roleId = e.RoleId;
        var roleHost = new ContentControl();
        void UpdateRole()
        {
            var tid = task.SelectedIndex >= 0 ? choices[task.SelectedIndex].Id : e.TaskId;
            var team = Tr.TeamOfTask(tid);
            var roles = team is { } t ? App.Teams.Roles(t) : Array.Empty<TeamRole>();
            if (team is null || roles.Count == 0) { roleHost.Content = null; return; }
            var items = new List<(Guid?, string)> { (null, "No role") };
            items.AddRange(roles.Select(r => ((Guid?)r.Id, r.Name)));
            if (roleId is { } cur && !roles.Any(r => r.Id == cur)) roleId = null;
            roleHost.Content = Ui.Labeled("Role (" + (App.Teams.TeamName(team.Value) ?? "team") + ")", Ui.Combo(items, roleId, v => roleId = v));
        }
        task.SelectionChanged += (_, _) => UpdateRole();
        UpdateRole();
        var billed = new CheckBox { Content = "Billed", IsChecked = e.Billed };
        var paid = new CheckBox { Content = "Paid", IsChecked = e.Paid };
        var rating = new RatingControl { Value = e.Rating ?? -1, MaxRating = 5, IsClearEnabled = true, HorizontalAlignment = HorizontalAlignment.Left };
        var diary = new TextBox { Text = e.Diary, AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MinHeight = 80, PlaceholderText = "How did it go? (private: not exported)" };

        (DateTimeOffset s, DateTimeOffset? en) Times()
        {
            var d = date.Date ?? startLocal;
            var s = Combine(d, start.Time);
            if (e.IsRunning) return (s, null);
            var en = Combine(d, end.Time);
            if (en < s) en = en.AddDays(1); // past midnight
            return (s, en);
        }
        void UpdateDuration()
        {
            var (s, en) = Times();
            duration.Text = en is { } x ? "Duration " + Tr.Format((x - s).TotalSeconds) + (x.Date != s.Date ? " (ends the next day)" : "") : "Running";
        }
        date.DateChanged += (_, _) => UpdateDuration();
        start.TimeChanged += (_, _) => UpdateDuration();
        end.TimeChanged += (_, _) => UpdateDuration();
        UpdateDuration();

        var form = Ui.Col(
            Ui.Labeled("Task", task),
            roleHost,
            Ui.Labeled("Date", date),
            Ui.Labeled("Start", start),
            Ui.Labeled("End", end),
            duration,
            Ui.Labeled("Note", note),
            Ui.Labeled("Tags", tags),
            Ui.Row(billed, paid),
            Ui.Subheading("Diary"),
            Ui.Labeled("Rating", rating),
            Ui.Labeled("Diary", diary));
        form.MinWidth = 520;
        var title = existing is null ? "New Time Entry" : e.IsRunning ? "Running Entry" : "Edit Time Entry";
        if (await Ui.ShowAsync(title, Ui.Scroll(form)) != ContentDialogResult.Primary) return;
        if (task.SelectedIndex < 0) return;
        var (ns, ne) = Times();
        e.TaskId = choices[task.SelectedIndex].Id;
        var entryTeam = Tr.TeamOfTask(e.TaskId);
        e.RoleId = entryTeam is null ? null : roleId;
        if (entryTeam is { } et && e.MemberId is null) e.MemberId = App.Teams.Space(et)?.Me;
        if (entryTeam is null) e.MemberId = null;
        // The pickers show minutes only: keep the recorded seconds unless the person moved the time.
        e.Start = SameMinute(e.Start, ns) ? e.Start : ns;
        e.End = e.End is { } oldEnd && ne is { } newEnd && SameMinute(oldEnd, newEnd) ? oldEnd : ne;
        e.Note = note.Text.Trim();
        e.Tags = Tags.Parse(tags.Text);
        e.Paid = paid.IsChecked == true;
        e.Billed = billed.IsChecked == true || e.Paid;
        e.Rating = rating.Value >= 1 ? (int)Math.Round(rating.Value) : null;
        e.Diary = diary.Text.Trim();
        if (existing is null) Tr.Upsert(e);
        else Tr.Change(_ => Copy(e, existing));
    }

    static TimeEntry Clone(TimeEntry e) => new()
    {
        Id = e.Id, TaskId = e.TaskId, Start = e.Start, End = e.End, Note = e.Note, Billed = e.Billed, Paid = e.Paid,
        Diary = e.Diary, Rating = e.Rating, Tags = [.. e.Tags], Extra = e.Extra, MemberId = e.MemberId, RoleId = e.RoleId,
    };

    static void Copy(TimeEntry from, TimeEntry to)
    {
        to.TaskId = from.TaskId;
        to.Start = Tracker.WholeSeconds(from.Start);
        to.End = from.End is { } x ? Tracker.WholeSeconds(x) : null;
        to.Note = from.Note; to.Billed = from.Billed; to.Paid = from.Paid;
        to.Diary = from.Diary; to.Rating = from.Rating; to.Tags = from.Tags;
        to.MemberId = from.MemberId; to.RoleId = from.RoleId;
    }

    public static async Task MoveStart(Guid entryId)
    {
        if (Tr.Entry(entryId) is not { } e) return;
        var minutes = new NumberBox { Value = 5, Minimum = 1, Maximum = 24 * 60, SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Inline, Header = "Minutes" };
        var content = Ui.Col(Ui.Text("Started " + Ui.LocalTime(e.Start) + ". Move the start earlier by:", wrap: true), minutes);
        if (await Ui.ShowAsync("Started Earlier", content, "Move") != ContentDialogResult.Primary || double.IsNaN(minutes.Value)) return;
        Tr.MoveStart(entryId, -minutes.Value * 60);
    }

    public static async Task Diary(TimeEntry e)
    {
        if (Tr.ReadOnly || Tr.Entry(e.Id) is null) return;
        var rating = new RatingControl { Value = e.Rating ?? -1, MaxRating = 5, IsClearEnabled = true, HorizontalAlignment = HorizontalAlignment.Left };
        var diary = new TextBox { Text = e.Diary, AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MinHeight = 100, MinWidth = 420, PlaceholderText = "What went well? What got in the way?" };
        var content = Ui.Col(
            Ui.Text($"{Tr.Path(e.TaskId)} · {Tr.Format(Tr.Duration(e))}", secondary: true),
            Ui.Labeled("How focused were you?", rating, 180),
            diary,
            Ui.Text("Diary text stays on this PC unless you share it in Settings › Sync. It is never exported.", 12, secondary: true, wrap: true));
        if (await Ui.ShowAsync("How did it go?", content, "Save", "Skip") != ContentDialogResult.Primary) return;
        if (Tr.Entry(e.Id) is not { } live) return;
        Tr.Change(_ =>
        {
            live.Rating = rating.Value >= 1 ? (int)Math.Round(rating.Value) : null;
            live.Diary = diary.Text.Trim();
        });
    }

    public static async Task IdleReturn(DateTimeOffset since)
    {
        if (Tr.RunningEntries.Count == 0) return;
        var minutes = (int)Math.Round((Clock.Now() - since).TotalMinutes);
        var d = new ContentDialog
        {
            Title = "You were away",
            Content = Ui.Text($"No keyboard or mouse input since {Ui.LocalTime(since)} ({minutes} min) while a timer was running.", wrap: true),
            PrimaryButtonText = "Keep the time",
            SecondaryButtonText = "Discard and continue",
            CloseButtonText = "Discard and stop",
            DefaultButton = ContentDialogButton.Primary,
        };
        var choice = await Ui.ShowAsync(d) switch
        {
            ContentDialogResult.Primary => IdleChoice.Keep,
            ContentDialogResult.Secondary => IdleChoice.DiscardAndContinue,
            _ => IdleChoice.Discard,
        };
        IdleMonitor.Apply(choice, since, App.Timers);
    }

    // MARK: Clients, projects, tasks

    public static async Task EditClient(Client? existing)
    {
        if (await GuardReadOnly()) return;
        var name = new TextBox { Text = existing?.Name ?? "", PlaceholderText = "Client name", MinWidth = 320 };
        var notes = new TextBox { Text = existing?.Notes ?? "", AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MinHeight = 60 };
        if (await Ui.ShowAsync(existing is null ? "New Client" : "Edit Client", Ui.Col(Ui.Labeled("Name", name), Ui.Labeled("Notes", notes))) != ContentDialogResult.Primary) return;
        if (name.Text.Trim().Length == 0) return;
        if (existing is null) Tr.Upsert(new Client { Name = name.Text.Trim(), Notes = notes.Text.Trim() });
        else Tr.Change(_ => { existing.Name = name.Text.Trim(); existing.Notes = notes.Text.Trim(); });
    }

    static (string, string)[] RoundingChoices => [("none", "No rounding"), ("down", "Round down"), ("up", "Round up"), ("nearest", "Round to nearest")];
    static RoundingMethod ParseRounding(string s) => s switch { "down" => RoundingMethod.Down, "up" => RoundingMethod.Up, "nearest" => RoundingMethod.Nearest, _ => RoundingMethod.None };
    static string RoundingKey(RoundingMethod m) => m.ToString().ToLowerInvariant();

    public static async Task EditProject(Project? existing, Guid? clientId = null)
    {
        if (await GuardReadOnly()) return;
        var p = existing ?? new Project { ClientId = clientId, ColorHex = Tracker.ProjectColors[Tr.Data.Projects.Count % Tracker.ProjectColors.Length] };
        var name = new TextBox { Text = p.Name, PlaceholderText = "Project name", MinWidth = 320 };
        Guid? team = p.TeamId;
        var adminTeams = App.Teams.Spaces.Where(x => x.IsAdmin).ToList();
        var teamRow = existing is null && adminTeams.Count > 0
            ? Ui.Labeled("Belongs to", Ui.Combo(new[] { ((Guid?)null, "Personal") }.Concat(adminTeams.Select(x => ((Guid?)x.Id, x.Name))), team, v => team = v))
            : p.TeamId is { } tid ? Ui.Labeled("Belongs to", Ui.Text((App.Teams.Space(tid)?.Name ?? "Team")
                + (App.Teams.Space(tid)?.IsAdmin == true ? "" : " (only the team's owner or admins change team projects; your changes are not sent)"), wrap: true)) : null;
        var clients = new List<(Guid?, string)> { (null, "No client") };
        clients.AddRange(Tr.Data.Clients.Where(c => c.TeamId is null || c.TeamId == p.TeamId || existing is null)
            .OrderBy(c => c.Name, StringComparer.CurrentCultureIgnoreCase).Select(c => ((Guid?)c.Id, c.Name + (c.TeamId is { } ct ? $" ({App.Teams.Space(ct)?.Name ?? "team"})" : ""))));
        Guid? client = p.ClientId;
        var clientBox = Ui.Combo(clients, client, v => client = v);
        var color = p.ColorHex;
        var colors = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        foreach (var hex in Tracker.ProjectColors)
        {
            var b = new RadioButton { Content = Ui.Dot(hex, 16), GroupName = "color", IsChecked = string.Equals(hex, color, StringComparison.OrdinalIgnoreCase), MinWidth = 0 };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(b, "Color " + hex);
            var h = hex;
            b.Checked += (_, _) => color = h;
            colors.Children.Add(b);
        }
        var rate = new NumberBox { Value = p.DefaultHourlyRate, Minimum = 0, SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Hidden, MinWidth = 140 };
        var roundMin = new NumberBox { Value = p.DefaultRoundingMinutes, Minimum = 0, Maximum = 240, SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Compact };
        var method = RoundingKey(p.DefaultRoundingMethod);
        var roundBox = Ui.Combo(RoundingChoices, method, v => method = v);
        var planned = new NumberBox { Value = p.PlannedHours ?? double.NaN, Minimum = 0, PlaceholderText = "optional", SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Hidden };
        var budget = new NumberBox { Value = p.PlannedBudget ?? double.NaN, Minimum = 0, PlaceholderText = "optional", SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Hidden };
        var due = new CalendarDatePicker { Date = p.DueDate?.ToLocalTime(), PlaceholderText = "No due date" };
        var notes = new TextBox { Text = p.Notes, AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MinHeight = 60 };
        var form = Ui.Col(
            Ui.Labeled("Name", name), teamRow, Ui.Labeled("Client", clientBox), Ui.Labeled("Color", colors),
            Ui.Labeled($"Hourly rate ({Tr.Settings.CurrencyCode})", rate),
            Ui.Labeled("Rounding", Ui.Row(roundBox, roundMin, Ui.Text("minutes"))),
            Ui.Labeled("Planned hours", planned), Ui.Labeled("Budget", budget), Ui.Labeled("Due", due), Ui.Labeled("Notes", notes));
        form.MinWidth = 520;
        if (await Ui.ShowAsync(existing is null ? "New Project" : "Edit Project", Ui.Scroll(form)) != ContentDialogResult.Primary) return;
        if (name.Text.Trim().Length == 0) return;
        void Apply(Project x)
        {
            x.Name = name.Text.Trim();
            if (existing is null) x.TeamId = team;
            // A project uses clients of its own kind: personal clients for personal projects, the team's for team projects.
            x.ClientId = client is { } cid && Tr.Client(cid)?.TeamId != x.TeamId ? null : client;
            x.ColorHex = color;
            x.DefaultHourlyRate = double.IsNaN(rate.Value) ? 0 : rate.Value;
            x.DefaultRoundingMinutes = double.IsNaN(roundMin.Value) ? 0 : (int)roundMin.Value;
            x.DefaultRoundingMethod = ParseRounding(method);
            x.PlannedHours = double.IsNaN(planned.Value) ? null : planned.Value;
            x.PlannedBudget = double.IsNaN(budget.Value) ? null : budget.Value;
            x.DueDate = due.Date is { } d ? Tracker.WholeSeconds(new DateTimeOffset(d.Date, d.Offset)) : null;
            x.Notes = notes.Text.Trim();
        }
        if (existing is null) { Apply(p); Tr.Upsert(p); }
        else Tr.Change(_ => Apply(existing));
    }

    public static async Task EditTask(TaskItem? existing, Guid projectId)
    {
        if (await GuardReadOnly()) return;
        var t = existing ?? new TaskItem { ProjectId = projectId };
        var name = new TextBox { Text = t.Name, PlaceholderText = "Task name", MinWidth = 320 };
        var projects = Tr.Data.Projects.Where(p => !p.Archived || p.Id == t.ProjectId)
            .Select(p => (p.Id, string.Join(" › ", new[] { Tr.Client(p.ClientId)?.Name, p.Name }.Where(s => !string.IsNullOrEmpty(s))))).OrderBy(x => x.Item2).ToList();
        var project = t.ProjectId;
        var projectBox = Ui.Combo(projects, project, v => project = v);
        var billable = new CheckBox { Content = "Billable", IsChecked = t.Billable };
        var completed = new CheckBox { Content = "Completed", IsChecked = t.Completed };
        var rate = new NumberBox { Value = t.HourlyRate ?? double.NaN, Minimum = 0, PlaceholderText = "project rate", SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Hidden };
        var method = t.RoundingMethod is { } m ? RoundingKey(m) : "project";
        var roundBox = Ui.Combo(new[] { ("project", "Use the project's rule") }.Concat(RoundingChoices), method, v => method = v);
        var roundMin = new NumberBox { Value = t.RoundingMinutes ?? 0, Minimum = 0, Maximum = 240, SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Compact };
        var tags = new TextBox { Text = Tags.Text(t.Tags), PlaceholderText = "design, client work" };
        var planned = new NumberBox { Value = t.PlannedHours ?? double.NaN, Minimum = 0, PlaceholderText = "optional", SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Hidden };
        var estimate = new NumberBox { Value = t.EstimatedIntervals ?? double.NaN, Minimum = 0, PlaceholderText = "optional", SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Hidden };
        var presets = new List<(Guid?, string)> { (null, "Default preset") };
        presets.AddRange(Tr.Settings.Focus.Presets.Select(p => ((Guid?)p.Id, p.ToString())));
        Guid? preset = t.FocusPresetId;
        var presetBox = Ui.Combo(presets, preset, v => preset = v);
        var due = new CalendarDatePicker { Date = t.DueDate?.ToLocalTime(), PlaceholderText = "No due date" };
        var notes = new TextBox { Text = t.Notes, AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, MinHeight = 60 };
        var form = Ui.Col(
            Ui.Labeled("Name", name), Ui.Labeled("Project", projectBox), Ui.Row(billable, completed),
            Ui.Labeled($"Hourly rate ({Tr.Settings.CurrencyCode})", rate),
            Ui.Labeled("Rounding", Ui.Row(roundBox, roundMin, Ui.Text("minutes"))),
            Ui.Labeled("Tags", tags), Ui.Labeled("Planned hours", planned), Ui.Labeled("Focus intervals", estimate),
            Ui.Labeled("Focus preset", presetBox), Ui.Labeled("Due", due), Ui.Labeled("Notes", notes));
        form.MinWidth = 540;
        if (await Ui.ShowAsync(existing is null ? "New Task" : "Edit Task", Ui.Scroll(form)) != ContentDialogResult.Primary) return;
        if (name.Text.Trim().Length == 0) return;
        void Apply(TaskItem x)
        {
            x.Name = name.Text.Trim();
            x.ProjectId = project;
            x.Billable = billable.IsChecked == true;
            x.Completed = completed.IsChecked == true;
            x.HourlyRate = double.IsNaN(rate.Value) ? null : rate.Value;
            x.RoundingMethod = method == "project" ? null : ParseRounding(method);
            x.RoundingMinutes = method == "project" ? null : (int)(double.IsNaN(roundMin.Value) ? 0 : roundMin.Value);
            x.Tags = Tags.Parse(tags.Text);
            x.PlannedHours = double.IsNaN(planned.Value) ? null : planned.Value;
            x.EstimatedIntervals = double.IsNaN(estimate.Value) ? null : (int)estimate.Value;
            x.FocusPresetId = preset;
            x.DueDate = due.Date is { } d ? Tracker.WholeSeconds(new DateTimeOffset(d.Date, d.Offset)) : null;
            x.Notes = notes.Text.Trim();
        }
        if (existing is null) { Apply(t); Tr.Upsert(t); }
        else Tr.Change(_ => Apply(existing));
    }

    // MARK: CSV import

    public static async Task ImportCsv()
    {
        if (await GuardReadOnly()) return;
        var path = await Ui.PickOpenFile(".csv", ".txt", ".tsv");
        if (path is null) return;
        List<List<string>> table;
        try { table = Csv.Parse(await File.ReadAllTextAsync(path)); }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or System.Text.DecoderFallbackException)
        {
            await Ui.Info("Could not read the file", ex.Message);
            return;
        }
        if (table.Count == 0) { await Ui.Info("Empty file", "The file has no rows."); return; }
        var header = table[0];
        var mapping = header.Select(CsvMapper.Guess).ToList();
        var hasHeader = mapping.Any(m => m != ImportField.Ignore);
        var order = DateOrder.Ymd;
        var preview = Ui.Text("", wrap: true);
        var fields = Enum.GetValues<ImportField>().Select(f => (f, CsvMapper.Label(f))).ToList();
        var mappingPanel = new StackPanel { Spacing = 6 };
        void UpdatePreview()
        {
            var (rows, problems) = CsvMapper.Rows(table, mapping, order, hasHeader);
            var plan = ImportEngine.Plan(rows, Tr.Data);
            preview.Text = plan.Summary + (problems.Count > 0 ? $"\n{problems.Count} lines skipped: " + string.Join("; ", problems.Take(3)) + (problems.Count > 3 ? " …" : "") : "");
        }
        for (var i = 0; i < header.Count; i++)
        {
            var col = i;
            var sample = table.Count > 1 && col < table[1].Count ? table[1][col] : "";
            mappingPanel.Children.Add(Ui.Labeled(hasHeader ? header[col] : $"Column {col + 1} ({sample})",
                Ui.Combo(fields, mapping[col], v => { mapping[col] = v; UpdatePreview(); }), 200));
        }
        var orderBox = Ui.Combo(new[] { (DateOrder.Ymd, "Year-Month-Day"), (DateOrder.Dmy, "Day/Month/Year"), (DateOrder.Mdy, "Month/Day/Year") }, order, v => { order = v; UpdatePreview(); });
        var headerBox = Ui.Check("First row is a header", hasHeader, v => { hasHeader = v; UpdatePreview(); });
        UpdatePreview();
        var content = Ui.Col(
            Ui.Text(Path.GetFileName(path), bold: true),
            Ui.Labeled("Date order", orderBox, 200), headerBox, Ui.Subheading("Columns"), mappingPanel, Ui.Subheading("Result"), preview,
            Ui.Text("Buddhist-era years (2569) are converted. Sessions already in TimeCraft are skipped. A backup is made first.", 12, secondary: true, wrap: true));
        content.MinWidth = 560;
        if (await Ui.ShowAsync("Import CSV", Ui.Scroll(content), "Import") != ContentDialogResult.Primary) return;
        var (finalRows, _) = CsvMapper.Rows(table, mapping, order, hasHeader);
        var finalPlan = ImportEngine.Plan(finalRows, Tr.Data);
        if (finalPlan.Entries.Count == 0) { await Ui.Info("Nothing to import", finalPlan.Summary); return; }
        try
        {
            ImportEngine.Apply(finalPlan, Tr);
            await Ui.Info("Import finished", "Imported " + finalPlan.Summary + ".");
        }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException or InvalidOperationException)
        {
            await Ui.Info("Import failed", ex.Message);
        }
    }

    public static string Plural(int n, string word) => n.ToString(CultureInfo.CurrentCulture) + " " + word + (n == 1 ? "" : "s");
    public static string Plural(int n, string one, string many) => n.ToString(CultureInfo.CurrentCulture) + " " + (n == 1 ? one : many);
}
