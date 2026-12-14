using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using TimeCraft.Core;
using TimeCraft.Windows.UI;

namespace TimeCraft.Windows.Pages;

/// <summary>Range, client/project, billing and smart search controls shared by entries, reports and diary.</summary>
internal sealed class FilterBar
{
    public EntryFilter Filter { get; }
    public FrameworkElement View { get; }
    readonly Action changed;
    readonly ComboBox projectBox = new() { MinWidth = 200 };
    readonly ComboBox sourceBox = new() { MinWidth = 150, Visibility = Visibility.Collapsed };
    List<(string? Key, string Label)> sources = [];
    readonly CalendarDatePicker from = new(), to = new();
    readonly StackPanel custom;
    List<(Guid? Client, Guid? Project, string Label)> scopes = [];

    public FilterBar(EntryFilter filter, Action changed, bool billing = true, bool search = true)
    {
        Filter = filter;
        this.changed = changed;
        var ranges = Enum.GetValues<RangePreset>().Select(p => (p, RangeSelection.Label(p)));
        var rangeBox = Ui.Combo(ranges, filter.Range.Preset, v => { filter.Range.Preset = v; UpdateCustom(); changed(); }, 150);
        from.Date = filter.Range.CustomStart;
        to.Date = filter.Range.CustomEnd;
        from.DateChanged += (_, e) => { if (e.NewDate is { } d) { filter.Range.CustomStart = d.Date; changed(); } };
        to.DateChanged += (_, e) => { if (e.NewDate is { } d) { filter.Range.CustomEnd = d.Date; changed(); } };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(from, "From");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(to, "To");
        custom = Ui.Row(from, Ui.Text("to"), to);
        projectBox.SelectionChanged += (_, _) =>
        {
            if (projectBox.SelectedIndex < 0 || projectBox.SelectedIndex >= scopes.Count) return;
            var s = scopes[projectBox.SelectedIndex];
            if (filter.ClientId == s.Client && filter.ProjectId == s.Project) return;
            filter.ClientId = s.Client;
            filter.ProjectId = s.Project;
            changed();
        };
        sourceBox.SelectionChanged += (_, _) =>
        {
            if (sourceBox.SelectedIndex < 0 || sourceBox.SelectedIndex >= sources.Count) return;
            var key = sources[sourceBox.SelectedIndex].Key;
            if (filter.Source == key) return;
            filter.Source = key;
            changed();
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(sourceBox, "Source");
        ToolTipService.SetToolTip(sourceBox, "Personal time or a team's time");
        var panel = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        panel.Children.Add(rangeBox);
        panel.Children.Add(custom);
        panel.Children.Add(sourceBox);
        panel.Children.Add(projectBox);
        if (billing)
            panel.Children.Add(Ui.Combo(Enum.GetValues<BillingFilter>().Select(b => (b, EntryFilter.Label(b))), filter.Billing, v => { filter.Billing = v; changed(); }, 170));
        if (search)
        {
            var box = new AutoSuggestBox { PlaceholderText = "Search (#tag, project:, >1h, is:billed …)", MinWidth = 300, QueryIcon = new SymbolIcon(Symbol.Find), Text = filter.Query };
            ToolTipService.SetToolTip(box, SmartQuery.Help);
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(box, "Search entries");
            box.TextChanged += (_, _) => { filter.Query = box.Text; changed(); };
            panel.Children.Add(box);
        }
        View = new ScrollViewer { Content = panel, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled, Padding = new Thickness(0, 0, 0, 6) };
        UpdateCustom();
    }

    void UpdateCustom() => custom.Visibility = Filter.Range.Preset == RangePreset.Custom ? Visibility.Visible : Visibility.Collapsed;

    /// <summary>Rebuilds the client/project list from the data.</summary>
    public void Refresh(Tracker tr)
    {
        scopes = [(null, null, "All clients and projects")];
        foreach (var c in tr.Data.Clients.OrderBy(c => c.Name, StringComparer.CurrentCultureIgnoreCase))
        {
            scopes.Add((c.Id, null, c.Name));
            foreach (var p in tr.Data.Projects.Where(p => p.ClientId == c.Id).OrderBy(p => p.Name, StringComparer.CurrentCultureIgnoreCase))
                scopes.Add((null, p.Id, "    " + p.Name));
        }
        foreach (var p in tr.Data.Projects.Where(p => p.ClientId is null || tr.Client(p.ClientId) is null).OrderBy(p => p.Name, StringComparer.CurrentCultureIgnoreCase))
            scopes.Add((null, p.Id, p.Name));
        var index = scopes.FindIndex(s => s.Client == Filter.ClientId && s.Project == Filter.ProjectId);
        if (index < 0) { Filter.ClientId = null; Filter.ProjectId = null; index = 0; }
        projectBox.Items.Clear();
        foreach (var s in scopes) projectBox.Items.Add(s.Label);
        projectBox.SelectedIndex = index;

        var teams = tr.Data.Projects.Select(p => p.TeamId).OfType<Guid>().Distinct()
            .Select(t => (Key: (string?)GuidText.Lower(t), Label: tr.Teams?.TeamName(t) ?? "Team")).OrderBy(x => x.Label, StringComparer.CurrentCultureIgnoreCase).ToList();
        sources = [(null, "All sources"), ("personal", "Personal")];
        sources.AddRange(teams);
        var si = sources.FindIndex(x => x.Key == Filter.Source);
        if (si < 0) { Filter.Source = null; si = 0; }
        sourceBox.Items.Clear();
        foreach (var x in sources) sourceBox.Items.Add(x.Label);
        sourceBox.SelectedIndex = si;
        sourceBox.Visibility = teams.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
    }
}
