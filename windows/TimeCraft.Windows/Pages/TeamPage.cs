using System.Globalization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using TimeCraft.Core;
using TimeCraft.Windows.UI;

namespace TimeCraft.Windows.Pages;

/// <summary>One team's dashboard: who worked on what, in which role, for how long (TeamDashboardView on the Mac).</summary>
public sealed class TeamPage(Guid teamId) : PageBase
{
    public Guid TeamId { get; } = teamId;
    TeamPeriod period = TeamPeriod.Week;
    TeamGrouping grouping = TeamGrouping.People;
    readonly List<(TimeEntry Entry, TextBlock Text)> liveRows = [];

    TeamSpace? Space => App.Teams.Space(TeamId);

    public override void Refresh()
    {
        liveRows.Clear();
        if (Space is not { } space) { Content = Ui.Text("This team is no longer on this PC.", secondary: true); return; }
        if (space.Team is { } s && space.Me is { } me) Content = Ui.Scroll(Dashboard(space, s, me));
        else Content = Waiting(space);
    }

    public override void Tick()
    {
        var now = Clock.Now();
        foreach (var (e, t) in liveRows) t.Text = "● " + Tr.Format((now - e.Start).TotalSeconds);
    }

    FrameworkElement Waiting(TeamSpace space)
    {
        var refused = space.WasRefused;
        var col = Ui.Col(
            Ui.Heading(space.Name),
            Ui.Icon("", 40),
            Ui.Text(refused ? $"Your request to join {space.Name} was declined, or this PC was removed." : "Waiting for an owner or admin to approve this PC.", 16, wrap: true),
            refused ? null : Ui.Text("Device code: " + space.MyCode, 22, bold: true),
            refused ? null : Ui.Text("Tell the admin this code so they can check it matches before approving.", 12, secondary: true, wrap: true),
            Ui.Button("Check Now", () => App.SyncTeams(announce: true), ""),
            space.LastError is { } err ? Ui.Text(err, wrap: true) : null);
        col.HorizontalAlignment = HorizontalAlignment.Center;
        col.VerticalAlignment = VerticalAlignment.Center;
        col.MaxWidth = 520;
        return col;
    }

    static FrameworkElement Stat(string value, string label) =>
        Ui.Card(Ui.Stack(Orientation.Vertical, 2, Ui.Text(value, 22, bold: true), Ui.Text(label, 12, secondary: true)), 12);

    FrameworkElement Dashboard(TeamSpace space, TeamState s, Guid me)
    {
        var now = Clock.Now();
        var range = TeamReports.Interval(period, now, CultureInfo.CurrentCulture.DateTimeFormat.FirstDayOfWeek);
        var entries = TeamReports.InRange(s, me, range, now);
        var total = entries.Sum(e => TeamReports.Duration(e, s, now, range));
        var live = TeamReports.Live(s, me);
        var page = Ui.Col();
        page.Spacing = 14;

        var level = TeamDialogs.Label(space.MyLevel ?? TeamLevel.Member);
        page.Children.Add(Ui.Row(Ui.Heading(space.Name), Ui.Text(level, secondary: true)));
        if (space.IsAdmin && space.OpenRequests.Any())
        {
            var n = space.OpenRequests.Count();
            page.Children.Add(new InfoBar
            {
                IsOpen = true, IsClosable = false, Severity = InfoBarSeverity.Warning,
                Message = Dialogs.Plural(n, "request", "requests") + " to join the team",
                ActionButton = Ui.Button("Review…", () => _ = TeamDialogs.People(space)),
            });
        }
        foreach (var problem in space.Problems().Concat(space.LastError is { } e ? new[] { e } : Array.Empty<string>()))
            page.Children.Add(new InfoBar { IsOpen = true, IsClosable = false, Severity = InfoBarSeverity.Warning, Message = problem });
        if (space.RecoveryNotice is { } notice)
        {
            var rb = new InfoBar { IsOpen = true, IsClosable = true, Severity = InfoBarSeverity.Warning, Title = "Rebuilt from the team folder", Message = notice };
            rb.Closed += (_, _) => space.RecoveryNotice = null;
            page.Children.Add(rb);
        }
        if (space.SharedAdded.Count > 0)
        {
            var bar = new InfoBar
            {
                IsOpen = true, IsClosable = true, Severity = InfoBarSeverity.Informational, Title = "Added to your time",
                Message = string.Join("\n", space.SharedAdded.Select(w => AppState.SharedWorkLine(space, w)))
                    + "\nNot there? Delete the entry in Time Entries; it will not come back.",
            };
            bar.Closed += (_, _) => space.SharedAdded.Clear();
            page.Children.Add(bar);
        }

        page.Children.Add(Ui.Row(
            Ui.Combo(Enum.GetValues<TeamPeriod>().Select(p => (p, TeamReports.Label(p))), period, v => { period = v; Refresh(); }, 140),
            Ui.Combo(Enum.GetValues<TeamGrouping>().Select(g => (g, "By " + g.ToString().ToLowerInvariant())), grouping, v => { grouping = v; Refresh(); }, 140),
            Ui.Button("Export CSV…", () => _ = Ui.SaveBytes($"{space.Name} {TeamReports.Label(period)}.csv", "CSV", ".csv",
                TeamReports.Csv(entries, s, me, space.Name, Clock.Now(), range)), ""),
            s.Tasks.Values.Any(t => s.Access(me, t.ProjectId)?.CanLog() == true)
                ? Ui.Button("Log Shared Work…", () => _ = TeamDialogs.SharedWork(space), "") : null,
            Ui.Button("People & Roles", () => _ = TeamDialogs.People(space), ""),
            space.IsAdmin ? Ui.Button("Team Settings", () => _ = TeamDialogs.Settings(space), "") : null,
            Ui.IconButton("", "Sync now", () => App.SyncTeams(announce: true))));

        var stats = new Grid { ColumnSpacing = 10 };
        for (var i = 0; i < 3; i++) stats.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var cards = new[]
        {
            Stat(Tr.Format(total), TeamReports.Label(period).ToLowerInvariant() + ", whole team"),
            Stat($"{live.Count} / {s.Members.Values.Count(m => m.RemovedAt is null)}", "working now"),
            Stat(s.Projects.Values.Count(p => !p.Archived).ToString(CultureInfo.CurrentCulture), "team projects"),
        };
        for (var i = 0; i < cards.Length; i++) { Grid.SetColumn(cards[i], i); stats.Children.Add(cards[i]); }
        page.Children.Add(stats);

        if (live.Count > 0)
        {
            page.Children.Add(Ui.Subheading("Working now"));
            foreach (var x in live)
            {
                var m = x.MemberId is { } mid && s.Members.TryGetValue(mid, out var mm) ? mm : null;
                var where = s.Tasks.TryGetValue(x.TaskId, out var t) ? (s.Projects.TryGetValue(t.ProjectId, out var p) ? p.Name : "") + " › " + t.Name : "—";
                var time = Ui.Text("● " + Tr.Format((now - x.Start).TotalSeconds));
                time.Foreground = Ui.Brush("#16A34A");
                liveRows.Add((x, time));
                page.Children.Add(Ui.Row(TeamDialogs.Avatar(m), Ui.Text(m?.Name ?? "?", bold: true), Ui.Text(where, secondary: true),
                    x.RoleId is { } rid && s.Roles.TryGetValue(rid, out var role) ? TeamDialogs.RoleTag(role) : null, time));
            }
        }

        page.Children.Add(Ui.Subheading("Time by " + grouping.ToString().ToLowerInvariant()));
        var rows = TeamReports.Rows(entries, s, grouping, now, range);
        if (rows.Count == 0) page.Children.Add(Ui.Text("No time in this period.", secondary: true));
        var max = Math.Max(1, rows.Select(r => r.Seconds).DefaultIfEmpty(1).Max());
        foreach (var r in rows)
        {
            var g = new Grid { ColumnSpacing = 10 };
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(16) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(170) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(80) });
            var bar = new ProgressBar { Maximum = max, Value = r.Seconds, Foreground = Ui.Brush(r.Color), VerticalAlignment = VerticalAlignment.Center, MinHeight = 8 };
            var label = Ui.Text(r.Name);
            var value = Ui.Text(Tr.Format(r.Seconds));
            value.HorizontalAlignment = HorizontalAlignment.Right;
            Grid.SetColumn(label, 1); Grid.SetColumn(bar, 2); Grid.SetColumn(value, 3);
            g.Children.Add(Ui.Dot(r.Color));
            g.Children.Add(label); g.Children.Add(bar); g.Children.Add(value);
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(g, $"{r.Name}: {Tr.Format(r.Seconds)}");
            page.Children.Add(g);
        }

        var (projects, people) = TeamReports.Matrix(entries, s, now, range);
        if (projects.Count > 0 && people.Count > 1)
        {
            page.Children.Add(Ui.Subheading("People × projects"));
            var grid = new Grid { ColumnSpacing = 16, RowSpacing = 6 };
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            foreach (var _ in projects) grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            for (var i = 0; i <= people.Count; i++) grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            void Put(UIElement el, int row, int col) { Grid.SetRow((FrameworkElement)el, row); Grid.SetColumn((FrameworkElement)el, col); grid.Children.Add(el); }
            for (var c = 0; c < projects.Count; c++) Put(Ui.Text(projects[c].Name, bold: true), 0, c + 1);
            for (var r = 0; r < people.Count; r++)
            {
                Put(Ui.Row(TeamDialogs.Avatar(people[r].Member, 20), Ui.Text(people[r].Member.Name)), r + 1, 0);
                for (var c = 0; c < projects.Count; c++)
                {
                    var v = people[r].Seconds[c];
                    Put(Ui.Text(v > 0 ? Tr.Format(v) : "–", secondary: v <= 0), r + 1, c + 1);
                }
            }
            page.Children.Add(new ScrollViewer { Content = grid, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled });
        }
        if (space.State.LastSync is { } last) page.Children.Add(Ui.Text("Last sync " + Ui.LocalTime(last), 12, secondary: true));
        return page;
    }
}
