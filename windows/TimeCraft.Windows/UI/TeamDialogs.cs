using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using TimeCraft.Core;

namespace TimeCraft.Windows.UI;

/// <summary>Team dialogs: create, join, people &amp; roles, approve, member, role, team settings, project people (TeamViews.swift).</summary>
internal static class TeamDialogs
{
    static AppState App => AppState.Current;

    public static string Label(TeamLevel l) => l switch
    {
        TeamLevel.Owner => "Owner", TeamLevel.Admin => "Admin", TeamLevel.Viewer => "Viewer", TeamLevel.Removed => "Removed", _ => "Member",
    };

    public static string Label(ProjectAccess a) => a switch { ProjectAccess.Manager => "Manager", ProjectAccess.Viewer => "Viewer", _ => "Contributor" };

    static TeamLevel[] LevelChoices(TeamSpace s) => s.MyLevel == TeamLevel.Owner ? [TeamLevel.Member, TeamLevel.Viewer, TeamLevel.Admin] : [TeamLevel.Member, TeamLevel.Viewer];

    /// <summary>Runs a team action and shows its error instead of crashing.</summary>
    static async Task Run(TeamSpace s, Action action)
    {
        string? failed = null;
        try { action(); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidOperationException) { failed = e.Message; }
        App.Tracker.NotifyReplaced();
        App.SyncTeams(announce: true);
        // The sync above starts with a clean error, so keep the action's own error.
        if ((failed ?? s.LastError) is { } err) await Ui.Info(s.Name, err);
    }

    static StackPanel ColorPicker(string current, Action<string> picked)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
        var group = "c" + Guid.NewGuid().ToString("N");
        foreach (var hex in Tracker.ProjectColors)
        {
            var b = new RadioButton { Content = Ui.Dot(hex, 16), GroupName = group, IsChecked = string.Equals(hex, current, StringComparison.OrdinalIgnoreCase), MinWidth = 0 };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(b, "Colour " + hex);
            var h = hex;
            b.Checked += (_, _) => picked(h);
            row.Children.Add(b);
        }
        return row;
    }

    public static FrameworkElement Avatar(TeamMember? m, double size = 26)
    {
        var parts = (m?.Name ?? "?").Split(' ', StringSplitOptions.RemoveEmptyEntries).Take(2).Select(p => char.ToUpperInvariant(p[0]));
        var initials = string.Concat(parts);
        var g = new Grid { Width = size, Height = size, VerticalAlignment = VerticalAlignment.Center };
        g.Children.Add(Ui.Dot(m?.ColorHex ?? "#64748B", size));
        var t = Ui.Text(initials.Length == 0 ? "?" : initials, size * 0.42, bold: true);
        t.Foreground = new Microsoft.UI.Xaml.Media.SolidColorBrush(Microsoft.UI.Colors.White);
        t.HorizontalAlignment = HorizontalAlignment.Center;
        g.Children.Add(t);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(g, m?.Name ?? "Unknown");
        return g;
    }

    public static FrameworkElement RoleTag(TeamRole r) => new Border
    {
        Child = Ui.Text(r.Name, 12),
        Padding = new Thickness(7, 1, 7, 1),
        CornerRadius = new CornerRadius(9),
        BorderThickness = new Thickness(1),
        BorderBrush = Ui.Brush(r.ColorHex),
        VerticalAlignment = VerticalAlignment.Center,
    };

    // MARK: Create and join

    public static async Task Create()
    {
        var name = new TextBox { PlaceholderText = "Studio", MinWidth = 300 };
        var me = new TextBox { Text = Environment.UserName, MinWidth = 300 };
        string? folder = null;
        var folderText = Ui.Text("No folder chosen", secondary: true);
        var error = Ui.Text("", wrap: true);
        error.Foreground = Ui.Brush("#DC2626");
        var pick = Ui.Button("Choose Folder…", async () =>
        {
            folder = await Ui.PickFolder();
            folderText.Text = folder ?? "No folder chosen";
        });
        var form = Ui.Col(
            Ui.Labeled("Team name", name), Ui.Labeled("Your name", me), Ui.Labeled("Folder", Ui.Row(pick, folderText)),
            Ui.Text($"Pick a folder in OneDrive, Dropbox or Google Drive. TimeCraft creates \"{TeamFolder.Name}\" inside it. Share that folder with your team, with permission to edit.", 12, secondary: true, wrap: true),
            error);
        form.MinWidth = 520;
        while (true)
        {
            if (await Ui.ShowAsync("Create a Team", form, "Create") != ContentDialogResult.Primary) return;
            if (folder is null || name.Text.Trim().Length == 0 || me.Text.Trim().Length == 0) { error.Text = "Fill in both names and choose a folder."; continue; }
            try
            {
                App.Teams.Create(name.Text.Trim(), me.Text.Trim(), folder, Environment.MachineName);
                App.SyncTeams(announce: true);
                return;
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidOperationException) { error.Text = e.Message; }
        }
    }

    public static async Task Join()
    {
        string? folder = null;
        (TeamGenesis Genesis, List<TeamMember> Members)? preview = null;
        Guid? existing = null;
        var folderText = Ui.Text("No folder chosen", secondary: true);
        var info = Ui.Col();
        var me = new TextBox { Text = Environment.UserName, MinWidth = 300 };
        var error = Ui.Text("", wrap: true);
        error.Foreground = Ui.Brush("#DC2626");
        void ShowPreview()
        {
            info.Children.Clear();
            if (preview is not { } p) return;
            info.Children.Add(Ui.Labeled("Team", Ui.Text(p.Genesis.Name, bold: true)));
            info.Children.Add(Ui.Labeled("Team code", Ui.Text(TeamCrypto.ShortCode(p.Genesis.Key), bold: true)));
            info.Children.Add(Ui.Text("Check the team code with the person who invited you.", 12, secondary: true, wrap: true));
            var choices = new List<(Guid?, string)> { (null, "New to this team") };
            choices.AddRange(p.Members.Select(m => ((Guid?)m.Id, m.Name + ", adding this PC")));
            info.Children.Add(Ui.Labeled("I am", Ui.Combo(choices, existing, v => { existing = v; me.IsEnabled = v is null; })));
            info.Children.Add(Ui.Labeled("Your name", me));
        }
        var pick = Ui.Button("Choose Shared Folder…", async () =>
        {
            folder = await Ui.PickFolder();
            folderText.Text = folder ?? "No folder chosen";
            error.Text = "";
            preview = folder is null ? null : TeamSpace.Preview(folder);
            if (folder is not null && preview is null)
                error.Text = $"No team found there. Pick the shared folder (or the \"{TeamFolder.Name}\" folder inside it) once it has downloaded.";
            ShowPreview();
        });
        var form = Ui.Col(Ui.Labeled("Folder", Ui.Row(pick, folderText)), info, error);
        form.MinWidth = 540;
        while (true)
        {
            if (await Ui.ShowAsync("Join a Team", form, "Ask to Join") != ContentDialogResult.Primary) return;
            if (folder is null || preview is not { } p) { error.Text = "Choose the shared team folder first."; continue; }
            var name = existing is { } id ? p.Members.First(m => m.Id == id).Name : me.Text.Trim();
            if (name.Length == 0) { error.Text = "Enter your name."; continue; }
            try
            {
                var s = App.Teams.Join(folder, name, existing, Environment.MachineName);
                App.SyncTeams(announce: true);
                await Ui.Info("Request sent", $"Tell an admin of {s.Name} this PC's code: {s.MyCode}. They check it matches before approving."
                    + (existing is null ? "" : " You can also approve this PC from one of your other devices."));
                return;
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidOperationException) { error.Text = e.Message; }
        }
    }

    // MARK: People and roles

    public static async Task People(TeamSpace space)
    {
        if (space.Team is not { } s) return;
        // WinUI shows one dialog at a time: a button here closes this dialog, runs its step, then reopens it.
        ContentDialog? dlg = null;
        Func<Task>? next = null;
        void Then(Func<Task> f) { next = f; dlg?.Hide(); }
        var panel = Ui.Col();
        panel.MinWidth = 560;
        var open = space.OpenRequests.ToList();
        if (open.Count > 0)
        {
            panel.Children.Add(Ui.Subheading("Requests to join"));
            foreach (var r in open)
            {
                var who = r.Member is { } rm && s.Members.TryGetValue(rm, out var em) ? em.Name + " (another device)" : r.Name;
                var canApprove = space.IsAdmin || (r.Member is not null && r.Member == space.Me);
                var approve = Ui.Button("Approve…", () => Then(() => Approve(space, r)), accent: true);
                approve.IsEnabled = canApprove;
                panel.Children.Add(Ui.Row(
                    Ui.Col(Ui.Text(who, bold: true), Ui.Text($"{r.DeviceName} · code {r.Code}", 12, secondary: true)),
                    space.IsAdmin ? Ui.Button("Decline", () => Then(() => Run(space, () => space.Refuse(r)))) : null,
                    approve));
            }
        }
        panel.Children.Add(Ui.Subheading("People"));
        foreach (var m in s.Members.Values.OrderBy(m => m.RemovedAt is null ? 0 : 1).ThenBy(m => m.Name, StringComparer.CurrentCulture))
        {
            var devices = s.Devices.Values.Count(d => d.MemberId == m.Id && d.RevokedAt is null);
            var mm = m;
            panel.Children.Add(Ui.Row(
                Avatar(m),
                Ui.Col(Ui.Text(m.Name + (m.Id == space.Me ? " (you)" : ""), bold: true),
                       Ui.Text(m.RemovedAt is null ? $"{Label(m.Level)} · {Dialogs.Plural(devices, "device")}" : "Removed", 12, secondary: true)),
                space.IsAdmin || m.Id == space.Me ? Ui.Button("Edit…", () => Then(() => EditMember(space, mm))) : null));
        }
        panel.Children.Add(Ui.Subheading("Roles"));
        foreach (var r in s.Roles.Values.Where(r => !r.Archived).OrderBy(r => r.Name, StringComparer.CurrentCulture))
        {
            var rr = r;
            panel.Children.Add(Ui.Row(RoleTag(r),
                r.HourlyRate is { } rate ? Ui.Text($"{rate:0.##} {App.Tracker.Settings.CurrencyCode}/h", secondary: true) : null,
                space.IsAdmin ? Ui.Button("Edit…", () => Then(() => EditRole(space, rr))) : null));
        }
        if (s.Roles.Count == 0) panel.Children.Add(Ui.Text("Roles say what someone was doing: Designer, Developer, QA…", secondary: true, wrap: true));
        if (space.IsAdmin) panel.Children.Add(Ui.Button("Add Role…", () => Then(() => EditRole(space, new TeamRole())), ""));
        if (space.Me is { } mine)
        {
            var own = s.Devices.Values.Where(d => d.MemberId == mine && d.RevokedAt is null).OrderBy(d => d.Name).ToList();
            if (own.Count > 0)
            {
                panel.Children.Add(Ui.Subheading("Your devices"));
                foreach (var d in own)
                {
                    var dd = d;
                    panel.Children.Add(Ui.Row(
                        Ui.Text(d.Name.Length == 0 ? d.Id : d.Name), Ui.Text(TeamCrypto.ShortCode(d.Key), 12, secondary: true),
                        d.Id == space.State.DeviceId ? Ui.Text("this PC", secondary: true) : Ui.Button("Remove", () => Then(async () =>
                        {
                            if (await Ui.Confirm($"Remove {dd.Name}?", "That device can no longer add time to the team.", "Remove"))
                                await Run(space, () => space.RevokeDevice(dd));
                        }))));
                }
            }
        }
        dlg = new ContentDialog { Title = "People & Roles", Content = Ui.Scroll(panel), CloseButtonText = "Done" };
        await Ui.ShowAsync(dlg);
        if (next is null) return;
        await next();
        await People(space);
    }

    public static async Task Approve(TeamSpace space, TeamJoinRequest r)
    {
        if (space.Team is not { } s) return;
        var existing = r.Member is { } rm && s.Members.TryGetValue(rm, out var em) ? em : null;
        var check = new CheckBox { Content = "The code matches" };
        var name = new TextBox { Text = r.Name, MinWidth = 260 };
        var level = TeamLevel.Member;
        var color = Tracker.ProjectColors[1];
        var picks = new Dictionary<Guid, ProjectAccess?>();
        var roles = new Dictionary<Guid, Guid?>();
        var form = Ui.Col(Ui.Text($"Ask {existing?.Name ?? r.Name} to read the device code on their screen. It must be {r.Code}.", wrap: true), check);
        if (existing is not null) form.Children.Add(Ui.Text($"Adds {r.DeviceName} as another device of {existing.Name}.", wrap: true));
        else
        {
            var projects = Ui.Col();
            form.Children.Add(Ui.Labeled("Name", name));
            if (space.IsAdmin)
                form.Children.Add(Ui.Labeled("Team access", Ui.Combo(LevelChoices(space).Select(l => (l, Label(l))), level, v => { level = v; projects.Visibility = v == TeamLevel.Admin ? Visibility.Collapsed : Visibility.Visible; })));
            form.Children.Add(Ui.Labeled("Colour", ColorPicker(color, v => color = v)));
            var roleChoices = new List<(Guid?, string)> { (null, "No role") };
            roleChoices.AddRange(s.Roles.Values.Where(x => !x.Archived).OrderBy(x => x.Name).Select(x => ((Guid?)x.Id, x.Name)));
            var accessChoices = new List<(ProjectAccess?, string)> { (null, "Not on it") };
            accessChoices.AddRange(Enum.GetValues<ProjectAccess>().Reverse().Select(a => ((ProjectAccess?)a, Label(a))));
            foreach (var p in s.Projects.Values.Where(p => !p.Archived).OrderBy(p => p.Name, StringComparer.CurrentCulture))
            {
                var id = p.Id;
                projects.Children.Add(Ui.Labeled(p.Name, Ui.Row(
                    Ui.Combo(accessChoices, null, v => picks[id] = v, 140),
                    Ui.Combo(roleChoices, null, v => roles[id] = v, 140))));
            }
            if (projects.Children.Count > 0) { form.Children.Add(Ui.Subheading("Projects")); form.Children.Add(projects); }
        }
        form.MinWidth = 540;
        while (true)
        {
            if (await Ui.ShowAsync("Approve " + (existing?.Name ?? r.Name), Ui.Scroll(form), "Approve") != ContentDialogResult.Primary) return;
            if (check.IsChecked != true) { await Ui.Info("Check the code first", $"Approve only after the person reads {r.Code} from their screen."); continue; }
            if (existing is null && name.Text.Trim().Length == 0) continue;
            break;
        }
        if (existing is not null) { await Run(space, () => space.Approve(r, null, Array.Empty<TeamAssign>())); return; }
        var m = new TeamMember { Id = Guid.NewGuid(), Name = name.Text.Trim(), ColorHex = color, Level = level, ShareLive = true };
        var assigns = level == TeamLevel.Admin ? [] : picks.Where(x => x.Value is not null)
            .Select(x => new TeamAssign { ProjectId = x.Key, MemberId = m.Id, Access = x.Value!.Value, RoleId = roles.GetValueOrDefault(x.Key) }).ToList();
        await Run(space, () => space.Approve(r, m, assigns));
    }

    public static async Task EditRole(TeamSpace space, TeamRole role)
    {
        var name = new TextBox { Text = role.Name, PlaceholderText = "Designer", MinWidth = 260 };
        var color = role.ColorHex;
        var rate = new NumberBox { Value = role.HourlyRate ?? double.NaN, Minimum = 0, PlaceholderText = "use the task's rate", SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Hidden };
        var archived = new CheckBox { Content = "Archived", IsChecked = role.Archived };
        var form = Ui.Col(Ui.Labeled("Name", name), Ui.Labeled("Colour", ColorPicker(color, v => color = v)),
            Ui.Labeled($"Hourly rate ({App.Tracker.Settings.CurrencyCode})", rate),
            Ui.Text("A role's own rate wins over the task's and the project's in team totals.", 12, secondary: true, wrap: true), archived);
        if (await Ui.ShowAsync(role.Name.Length == 0 ? "New Role" : "Edit Role", form) != ContentDialogResult.Primary || name.Text.Trim().Length == 0) return;
        var r = new TeamRole { Id = role.Id, Name = name.Text.Trim(), ColorHex = color, HourlyRate = double.IsNaN(rate.Value) ? null : rate.Value, Archived = archived.IsChecked == true };
        await Run(space, () => space.Save(r));
    }

    public static async Task EditMember(TeamSpace space, TeamMember m)
    {
        var draft = new TeamMember { Id = m.Id, Name = m.Name, ColorHex = m.ColorHex, Level = m.Level, ShareLive = m.ShareLive, RemovedAt = m.RemovedAt };
        var name = new TextBox { Text = m.Name, MinWidth = 260 };
        var form = Ui.Col(Ui.Labeled("Name", name), Ui.Labeled("Colour", ColorPicker(draft.ColorHex, v => draft.ColorHex = v)));
        var canSetLevel = space.IsAdmin && m.Level != TeamLevel.Owner && m.Id != space.Me && (space.MyLevel == TeamLevel.Owner || m.Level != TeamLevel.Admin);
        if (canSetLevel)
        {
            form.Children.Add(Ui.Labeled("Team access", Ui.Combo(LevelChoices(space).Select(l => (l, Label(l))), draft.Level, v => draft.Level = v)));
            form.Children.Add(Ui.Check("Removed from the team", m.RemovedAt is not null,
                v => draft.RemovedAt = v ? Math.Floor(Clock.Now().ToUnixTimeMilliseconds() / 1000.0) : null));
            form.Children.Add(Ui.Text("Removed people keep the time they logged before, but cannot add more.", 12, secondary: true, wrap: true));
        }
        else form.Children.Add(Ui.Labeled("Team access", Ui.Text(Label(m.Level))));
        if (m.Id == space.Me) form.Children.Add(Ui.Check("Show my running timer to the team", m.ShareLive, v => draft.ShareLive = v));
        if (await Ui.ShowAsync("Edit " + m.Name, form) != ContentDialogResult.Primary || name.Text.Trim().Length == 0) return;
        draft.Name = name.Text.Trim();
        await Run(space, () => space.Save(draft));
    }

    public static async Task Settings(TeamSpace space)
    {
        if (space.Team is not { } s) return;
        var t = new TeamSettings
        {
            Name = s.Settings.Name, MembersSeeAll = s.Settings.MembersSeeAll, NotesVisible = s.Settings.NotesVisible,
            LockDays = s.Settings.LockDays, ContributorsAddTasks = s.Settings.ContributorsAddTasks,
        };
        var name = new TextBox { Text = t.Name, MinWidth = 260 };
        var lockChoices = new[] { (0, "Never") }.Concat(new[] { 7, 14, 30, 60, 90 }.Select(d => (d, $"{d} days")));
        var form = Ui.Col(
            Ui.Labeled("Team name", name),
            Ui.Check("Contributors see everyone's time on their projects", t.MembersSeeAll, v => t.MembersSeeAll = v),
            Ui.Check("Contributors can add tasks to their projects", t.ContributorsAddTasks, v => t.ContributorsAddTasks = v),
            Ui.Check("Show notes to the team", t.NotesVisible, v => t.NotesVisible = v),
            Ui.Labeled("Lock entries older than", Ui.Combo(lockChoices, t.LockDays, v => t.LockDays = v)),
            Ui.Text("Anyone with access to the team folder can read its files. These settings only change what TimeCraft shows.", 12, secondary: true, wrap: true));
        form.MinWidth = 480;
        if (await Ui.ShowAsync("Team Settings", form) != ContentDialogResult.Primary || name.Text.Trim().Length == 0) return;
        t.Name = name.Text.Trim();
        await Run(space, () => space.Save(t));
    }

    /// <summary>Work done together (a meeting, an event, an errand): logged once for everyone on the project or the people chosen.</summary>
    public static async Task SharedWork(TeamSpace space)
    {
        if (space.Team is not { } s || space.Me is not { } me) return;
        var tasks = s.Tasks.Values.Where(t => !t.Completed && s.Access(me, t.ProjectId)?.CanLog() == true)
            .Select(t => (t.Id, (s.Projects.TryGetValue(t.ProjectId, out var p) ? p.Name : "") + " › " + t.Name))
            .OrderBy(x => x.Item2, StringComparer.CurrentCultureIgnoreCase).ToList();
        if (tasks.Count == 0) { await Ui.Info(space.Name, "There is no team task you can log time on."); return; }
        var taskId = tasks[0].Id;
        var nowLocal = Clock.Now().ToLocalTime();
        var date = new CalendarDatePicker { Date = nowLocal.Date, MinWidth = 200 };
        var start = new TimePicker { Time = nowLocal.AddHours(-1).TimeOfDay, MinuteIncrement = 1 };
        var end = new TimePicker { Time = nowLocal.TimeOfDay, MinuteIncrement = 1 };
        var note = new TextBox { PlaceholderText = "Meeting, event, errand…", MinWidth = 300 };
        var everyone = true;
        var includeMe = true;
        var chosen = new HashSet<Guid>();
        var meHost = new ContentControl();
        var peopleHost = new StackPanel { Spacing = 2 };
        List<TeamMember> People() => s.Members.Values
            .Where(m => m.RemovedAt is null && s.ProjectOfTask(taskId) is { } p && s.Access(m.Id, p)?.CanLog() == true)
            .OrderBy(m => m.Name, StringComparer.CurrentCultureIgnoreCase).ToList();
        void Fill()
        {
            // Managers (and admins) may log for others without taking part themselves.
            var manager = s.ProjectOfTask(taskId) is { } pid && s.Access(me, pid) == ProjectAccess.Manager;
            meHost.Content = manager
                ? Ui.Check("Include me (I took part)", includeMe, v => includeMe = v)
                : Ui.Text("Your own time is always included.", 12, secondary: true);
            peopleHost.Children.Clear();
            if (everyone) return;
            foreach (var m in People().Where(m => m.Id != me))
                peopleHost.Children.Add(Ui.Check(m.Name, chosen.Contains(m.Id), v => { if (v) chosen.Add(m.Id); else chosen.Remove(m.Id); }));
        }
        var form = Ui.Col(
            Ui.Text("For work done together, such as a meeting, an event or an errand. Each person's TimeCraft adds this time to their own entries; anyone can delete theirs.", 12, secondary: true, wrap: true),
            Ui.Labeled("Task", Ui.Combo(tasks, taskId, v => { taskId = v; Fill(); }, 300)),
            Ui.Labeled("Date", date),
            Ui.Labeled("Start", start),
            Ui.Labeled("End", end),
            Ui.Labeled("Note", note),
            Ui.Check("Everyone on this project", true, v => { everyone = v; Fill(); }),
            peopleHost,
            meHost);
        Fill();
        form.MinWidth = 480;
        if (await Ui.ShowAsync("Log Shared Work", Ui.Scroll(form), primary: "Log") != ContentDialogResult.Primary) return;
        var d = date.Date ?? nowLocal;
        var from = Dialogs.Combine(d, start.Time);
        var to = Dialogs.Combine(d, end.Time);
        if (to <= from) to = to.AddDays(1); // past midnight
        var people = everyone ? People().Select(m => m.Id).ToList() : chosen.ToList();
        await Run(space, () => space.LogSharedWork(taskId, from, to, note.Text.Trim(), people, includeMe));
    }

    /// <summary>Who is on a team project, with what access and role (managers and admins change it).</summary>
    public static async Task ProjectPeople(TeamSpace space, Guid projectId)
    {
        if (space.Team is not { } s || space.Me is not { } me) return;
        var canEdit = s.Access(me, projectId) == ProjectAccess.Manager;
        var panel = Ui.Col();
        panel.MinWidth = 600;
        var roleChoices = new List<(Guid?, string)> { (null, "No role") };
        roleChoices.AddRange(s.Roles.Values.Where(x => !x.Archived).OrderBy(x => x.Name).Select(x => ((Guid?)x.Id, x.Name)));
        var changes = new Dictionary<Guid, (ProjectAccess? Access, Guid? Role)>();
        foreach (var m in s.Members.Values.Where(m => m.RemovedAt is null).OrderBy(m => m.Name, StringComparer.CurrentCulture))
        {
            s.Assigns.TryGetValue(TeamAssign.Key(projectId, m.Id), out var a);
            var mm = m;
            (ProjectAccess? Access, Guid? Role) current = (a?.Access, a?.RoleId);
            var accessChoices = new List<(ProjectAccess?, string)> { (null, "Not on it") };
            accessChoices.AddRange(Enum.GetValues<ProjectAccess>().Reverse()
                .Where(x => space.IsAdmin || x != ProjectAccess.Manager || a?.Access == ProjectAccess.Manager).Select(x => ((ProjectAccess?)x, Label(x))));
            var access = Ui.Combo(accessChoices, a?.Access, v => changes[mm.Id] = (v, changes.GetValueOrDefault(mm.Id, current).Role), 140);
            access.IsEnabled = canEdit && (space.IsAdmin || !(m.Level.IsAdmin() || (a?.Access == ProjectAccess.Manager && m.Id != me)));
            var role = Ui.Combo(roleChoices, a?.RoleId, v => changes[mm.Id] = (changes.GetValueOrDefault(mm.Id, current).Access, v), 140);
            role.IsEnabled = canEdit;
            panel.Children.Add(Ui.Row(Avatar(m), Ui.Text(m.Name, bold: true),
                m.Level.IsAdmin() ? Ui.Text($"({Label(m.Level)}: manages every project)", 12, secondary: true) : null, access, role));
        }
        if (!canEdit) panel.Children.Add(Ui.Text("Only managers of this project, admins and the owner change who is on it.", secondary: true, wrap: true));
        var title = "People on " + (s.Projects.TryGetValue(projectId, out var p) ? p.Name : "this project");
        if (await Ui.ShowAsync(title, Ui.Scroll(panel), canEdit ? "Save" : "", canEdit ? "Cancel" : "Done") != ContentDialogResult.Primary) return;
        await Run(space, () =>
        {
            foreach (var (member, (acc, roleId)) in changes)
            {
                s.Assigns.TryGetValue(TeamAssign.Key(projectId, member), out var a);
                if (acc is { } x) space.Save(new TeamAssign { ProjectId = projectId, MemberId = member, Access = x, RoleId = roleId });
                else if (a is not null) space.Remove(a);
            }
        });
    }

    /// <summary>Moves a personal project into a team (admins), after a confirmation and a backup.</summary>
    public static async Task MoveToTeam(Project p)
    {
        var admin = App.Teams.Spaces.Where(s => s.IsAdmin).ToList();
        if (admin.Count == 0) { await Ui.Info("No team", "Create a team in Settings › Teams, or ask a team's admin to make you one."); return; }
        var target = admin[0];
        var form = Ui.Col(
            Ui.Labeled("Team", Ui.Combo(admin.Select(s => (s, s.Name)), target, v => target = v)),
            Ui.Text("Its tasks and your time on it go to the team folder, where the team can see them. Your other PCs and Macs on an older TimeCraft stop seeing it. A backup is made first.", wrap: true));
        if (await Ui.ShowAsync($"Move \"{p.Name}\" to a team?", form, "Move") != ContentDialogResult.Primary) return;
        App.SaveNow();
        await Run(target, () => target.Share(p.Id));
    }

    public static async Task Leave(TeamSpace space)
    {
        var d = new ContentDialog
        {
            Title = $"Leave {space.Name}?",
            Content = Ui.Text("This PC stops syncing with the team. What you logged stays in the team folder. You can keep a personal copy of your own hours.", wrap: true),
            PrimaryButtonText = "Leave and Keep My Hours",
            SecondaryButtonText = "Leave",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Close,
        };
        var r = await Ui.ShowAsync(d);
        if (r == ContentDialogResult.None) return;
        try
        {
            // A Focus session on one of this team's tasks ends with the team.
            if (App.Focus.IsActive && App.Focus.TaskId is { } ft && App.Tracker.TeamOfTask(ft) == space.Id) App.Focus.Stop();
            App.SaveNow();
            App.Teams.Leave(space, keepMine: r == ContentDialogResult.Primary);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or InvalidOperationException) { await Ui.Info("Could not leave", e.Message); }
        App.Tracker.NotifyReplaced();
        App.SyncTeams(announce: true);
    }

    public static string Invitation(TeamSpace s)
    {
        var folder = Path.GetFileName(Path.TrimEndingDirectorySeparator(s.FolderPath));
        if (folder == TeamFolder.Name) folder = Path.GetFileName(Path.GetDirectoryName(Path.TrimEndingDirectorySeparator(s.FolderPath))) ?? folder;
        return $"Join the TimeCraft team \"{s.Name}\": add the shared folder \"{folder}\" to your cloud drive, then in TimeCraft choose Settings › Teams › Join a Team. Team code: {TeamCrypto.ShortCode(s.Team?.Genesis.Key ?? "")}.";
    }
}
