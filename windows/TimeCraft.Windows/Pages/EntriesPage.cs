using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using TimeCraft.Core;
using TimeCraft.Windows.UI;

namespace TimeCraft.Windows.Pages;

/// <summary>Time entries by day, with filters, smart search, bulk billing and export.</summary>
public sealed class EntriesPage : PageBase
{
    const int Limit = 1500;
    readonly FilterBar filter;
    readonly ListView list = new() { SelectionMode = ListViewSelectionMode.Extended };
    readonly TextBlock footer = Ui.Text("", secondary: true);
    readonly List<(ListViewItem Item, TimeEntry Entry)> rows = [];
    readonly Dictionary<Guid, TextBlock> runningTimes = [];
    bool refreshing;

    public EntriesPage()
    {
        filter = new FilterBar(new EntryFilter(), () => { if (!refreshing) Refresh(); });
        var actions = Ui.Row(
            Ui.Button("New", () => _ = Dialogs.EditEntry(null), "", accent: true),
            Ui.Button("Edit", () => { if (Selected().FirstOrDefault() is { } e) _ = Dialogs.EditEntry(e); }, ""),
            Ui.Button("Delete", () => _ = DeleteSelected(), ""),
            Ui.Button("Mark billed", () => Mark(billed: true), ""),
            Ui.Button("Mark paid", () => Mark(paid: true), ""),
            Ui.Button("Mark unbilled", () => Mark(unbilled: true), ""),
            Ui.Button("Export CSV…", () => _ = Export(json: false), ""),
            Ui.Button("Export JSON…", () => _ = Export(json: true), ""),
            Ui.Button("Import CSV…", () => _ = Dialogs.ImportCsv(), ""));
        list.DoubleTapped += (_, _) => { if (Selected().FirstOrDefault() is { } e) _ = Dialogs.EditEntry(e); };
        list.KeyDown += (_, e) => { if (e.Key == global::Windows.System.VirtualKey.Delete) { _ = DeleteSelected(); e.Handled = true; } };
        list.SelectionChanged += (_, _) => UpdateFooter();
        var layout = new Grid { RowSpacing = 10 };
        for (var i = 0; i < 4; i++) layout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        layout.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        layout.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var actionScroll = new ScrollViewer { Content = actions, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled };
        UIElement[] parts = [Ui.Heading("Time Entries"), filter.View, actionScroll, new Border(), list, footer];
        for (var i = 0; i < parts.Length; i++) { Grid.SetRow((FrameworkElement)parts[i], i); layout.Children.Add(parts[i]); }
        Content = layout;
    }

    List<TimeEntry> Selected() => list.SelectedItems.OfType<ListViewItem>()
        .Select(i => rows.FirstOrDefault(r => r.Item == i).Entry).Where(e => e is not null).ToList();

    public override void Refresh()
    {
        refreshing = true;
        filter.Refresh(Tr);
        refreshing = false;
        var selectedIds = Selected().Select(e => e.Id).ToHashSet();
        list.Items.Clear();
        rows.Clear();
        runningTimes.Clear();
        var entries = Tr.Filtered(filter.Filter);
        DateTime? day = null;
        foreach (var e in entries.Take(Limit))
        {
            var d = e.Start.ToLocalTime().Date;
            if (day != d)
            {
                day = d;
                var dayTotal = entries.Where(x => x.Start.ToLocalTime().Date == d).Sum(x => Tr.Duration(x));
                list.Items.Add(new ListViewItem
                {
                    Content = Ui.Row(Ui.Text(d.ToString("D"), bold: true), Ui.Text(Tr.Format(dayTotal), secondary: true)),
                    IsEnabled = false, Margin = new Thickness(0, 8, 0, 0),
                });
            }
            var item = new ListViewItem { Content = Row(e), HorizontalContentAlignment = HorizontalAlignment.Stretch };
            list.Items.Add(item);
            rows.Add((item, e));
            if (selectedIds.Contains(e.Id)) list.SelectedItems.Add(item);
        }
        if (entries.Count == 0) list.Items.Add(new ListViewItem { Content = Ui.Text("No time entries match. Change the range or search, or add one with New.", secondary: true), IsEnabled = false });
        UpdateFooter(entries);
    }

    List<TimeEntry> shown = [];
    void UpdateFooter(List<TimeEntry>? entries = null)
    {
        if (entries is not null) shown = entries;
        var sel = Selected();
        var basis = sel.Count > 0 ? sel : shown;
        var total = basis.Sum(e => Tr.Duration(e));
        var amount = basis.Sum(e => Tr.Amount(e));
        var text = $"{Dialogs.Plural(basis.Count, "entry")}{(sel.Count > 0 ? " selected" : "")} · {Tr.Format(total)}";
        if (Tr.Settings.ShowRevenue && amount > 0) text += " · " + Tr.Money(amount);
        if (shown.Count > Limit) text += $" · showing the newest {Limit}; narrow the range to see more";
        footer.Text = text;
    }

    FrameworkElement Row(TimeEntry e)
    {
        var g = new Grid { ColumnSpacing = 12 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(130) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(90) });
        var times = Ui.Text(Ui.LocalTime(e.Start) + " – " + (e.End is { } end ? Ui.LocalTime(end) : "now"), secondary: true);
        var tags = Tr.TagsFor(e);
        var title = Ui.Text(Tr.Path(e.TaskId), bold: true);
        var sub = string.Join(" · ", new[] { e.Note, tags.Count > 0 ? "#" + string.Join(" #", tags) : "", e.Rating is { } r ? new string('★', r) : "" }.Where(s => s.Length > 0));
        var desc = Ui.Col(title, sub.Length > 0 ? Ui.Text(sub, secondary: true) : null);
        desc.Spacing = 0;
        var status = new List<string>();
        if (e.Paid) status.Add("Paid"); else if (e.Billed) status.Add("Billed");
        if (e.Diary.Length > 0) status.Add("Diary");
        var badges = Ui.Text(string.Join(" · ", status), 12, secondary: true);
        var duration = Ui.Text(Tr.Format(Tr.Duration(e), withSeconds: e.IsRunning), bold: true);
        duration.HorizontalAlignment = HorizontalAlignment.Right;
        if (e.IsRunning) runningTimes[e.Id] = duration;
        UIElement[] cells = [Ui.Dot(Tr.ColorHex(e.TaskId)), times, desc, badges, duration];
        for (var i = 0; i < cells.Length; i++) { Grid.SetColumn((FrameworkElement)cells[i], i); g.Children.Add(cells[i]); }
        return g;
    }

    public override void Tick()
    {
        foreach (var (id, t) in runningTimes)
            if (Tr.Entry(id) is { IsRunning: true } e) t.Text = Tr.Format(Tr.Duration(e), withSeconds: true);
    }

    async Task DeleteSelected()
    {
        var sel = Selected();
        if (sel.Count == 0 || Tr.ReadOnly) return;
        if (!await Ui.Confirm("Delete entries?", $"Delete {Dialogs.Plural(sel.Count, "time entry")}? Focus intervals recorded with them are removed too.")) return;
        foreach (var e in sel.Where(e => e.IsRunning)) App.Timers.Stop(e.Id);
        Tr.DeleteEntries(sel.Select(e => e.Id).ToList());
    }

    void Mark(bool billed = false, bool paid = false, bool unbilled = false)
    {
        var sel = Selected().Where(e => !e.IsRunning).Select(e => e.Id).ToList();
        if (sel.Count == 0 || Tr.ReadOnly) return;
        Tr.UpdateEntries(sel, e =>
        {
            if (unbilled) { e.Billed = false; e.Paid = false; }
            if (billed) e.Billed = true;
            if (paid) { e.Paid = true; e.Billed = true; }
        });
    }

    async Task Export(bool json)
    {
        var sel = Selected();
        var entries = (sel.Count > 0 ? sel : Tr.Filtered(filter.Filter)).OrderBy(e => e.Start).ToList();
        if (entries.Count == 0) { await Ui.Info("Nothing to export", "No entries match the current filter."); return; }
        var name = "TimeCraft-entries-" + filter.Filter.Range.FileLabel();
        if (json) await Ui.SaveBytes(name, "JSON", ".json", Exporter.Json(Tr, entries));
        else await Ui.SaveBytes(name, "CSV (Excel)", ".csv", Exporter.Csv(Tr, entries));
    }
}
