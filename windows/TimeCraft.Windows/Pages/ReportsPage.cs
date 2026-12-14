using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Shapes;
using TimeCraft.Core;
using TimeCraft.Windows.UI;

namespace TimeCraft.Windows.Pages;

/// <summary>Totals by client, project, task, day or tag, a daily chart, and exports.</summary>
public sealed class ReportsPage : PageBase
{
    readonly FilterBar filter;
    readonly StackPanel tiles = new() { Orientation = Orientation.Horizontal, Spacing = 12 };
    readonly Grid chart = new() { Height = 170, ColumnSpacing = 2 };
    readonly StackPanel table = new() { Spacing = 4 };
    ReportGrouping grouping = ReportGrouping.Project;
    bool markBilled;
    bool refreshing;

    public ReportsPage()
    {
        var f = new EntryFilter { Range = new RangeSelection { Preset = RangePreset.ThisMonth } };
        filter = new FilterBar(f, () => { if (!refreshing) Refresh(); });
        var groupBox = Ui.Combo(Enum.GetValues<ReportGrouping>().Select(g => (g, "By " + g.ToString().ToLowerInvariant())), grouping, v => { grouping = v; Refresh(); }, 150);
        var options = Ui.Row(groupBox,
            Ui.Check("Non-billable tasks", true, v => { f.IncludeNonBillable = v; Refresh(); }),
            Ui.Button("Entries CSV…", () => _ = Export(json: false), ""),
            Ui.Button("Entries JSON…", () => _ = Export(json: true), ""),
            Ui.Button("Summary CSV…", () => _ = ExportSummary(), ""),
            Ui.Check("Mark exported entries as billed", false, v => markBilled = v));
        var body = Ui.Col(
            Ui.Heading("Reports"), filter.View,
            new ScrollViewer { Content = options, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled },
            tiles, Ui.Card(Ui.Col(Ui.Text("Hours per day", bold: true), chart)), table,
            Ui.Text("Daily figures split a session at midnight. Entry exports and billing count the whole session on its start date.", 12, secondary: true, wrap: true));
        body.Spacing = 14;
        Content = Ui.Scroll(body);
    }

    public override void Refresh()
    {
        refreshing = true;
        filter.Refresh(Tr);
        refreshing = false;
        var sessions = Tr.Filtered(filter.Filter, includeOverlaps: true);
        var range = filter.Filter.Range.Interval();
        var parts = Tr.ReportDays(sessions, range);
        var rows = Tr.BuildRows(parts, grouping);
        var s = Tr.Settings;

        tiles.Children.Clear();
        double total = parts.Sum(p => p.Seconds);
        double billable = parts.Where(p => Tr.IsBillable(p.Entry)).Sum(p => p.Seconds);
        Tile("Total", Tr.Format(total));
        Tile("Billable", Tr.Format(billable));
        if (s.ShowRevenue)
        {
            var revenue = rows.Sum(r => grouping == ReportGrouping.Tag ? 0 : r.Amount);
            if (grouping == ReportGrouping.Tag) revenue = Tr.BuildRows(parts, ReportGrouping.Project).Sum(r => r.Amount);
            var unbilled = Tr.BuildRows(parts, ReportGrouping.Project).Sum(r => r.UnbilledAmount);
            Tile("Revenue", Tr.Money(revenue));
            Tile("Unbilled", Tr.Money(unbilled));
        }
        var days = Reports.DayTotals(parts, range);
        var workdays = days.Count(d => d.Day.DayOfWeek is not DayOfWeek.Saturday and not DayOfWeek.Sunday && d.Day <= DateTime.Today);
        if (workdays > 0) Tile("Average per workday", Tr.Format(total / workdays));
        Tile("Focus intervals", Tr.Data.FocusIntervals.Count(i => i.Phase == FocusPhase.Work && i.Completed && (range is not { } r || (i.Start >= r.Start && i.Start < r.End))).ToString());

        DrawChart(days);

        table.Children.Clear();
        var max = rows.Count == 0 ? 1 : rows.Max(r => r.Seconds);
        if (rows.Count == 0) table.Children.Add(Ui.Text("No time in this period.", secondary: true));
        foreach (var r in rows)
        {
            var g = new Grid { ColumnSpacing = 12 };
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(2, GridUnitType.Star) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(3, GridUnitType.Star) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(90) });
            g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(130) });
            var name = Ui.Row(Ui.Dot(r.ColorHex), Ui.Text(r.Name));
            var bar = new Rectangle { Height = 14, RadiusX = 3, RadiusY = 3, Fill = Ui.Brush(r.ColorHex), HorizontalAlignment = HorizontalAlignment.Left };
            var barHost = new Grid();
            barHost.Children.Add(bar);
            barHost.SizeChanged += (_, e) => bar.Width = Math.Max(2, e.NewSize.Width * r.Seconds / max);
            var hours = Ui.Text(Tr.Format(r.Seconds), bold: true);
            var money = Ui.Text(s.ShowRevenue && r.Amount > 0 ? Tr.Money(r.Amount) : "", secondary: true);
            UIElement[] cells = [name, barHost, hours, money];
            for (var i = 0; i < cells.Length; i++) { Grid.SetColumn((FrameworkElement)cells[i], i); g.Children.Add(cells[i]); }
            table.Children.Add(g);
        }
    }

    void Tile(string title, string value)
    {
        var c = Ui.Card(Ui.Col(Ui.Text(title, 12, secondary: true), Ui.Text(value, 22, bold: true)), 12);
        c.MinWidth = 150;
        tiles.Children.Add(c);
    }

    void DrawChart(List<(DateTime Day, double Hours)> days)
    {
        chart.Children.Clear();
        chart.ColumnDefinitions.Clear();
        if (days.Count == 0) { chart.Children.Add(Ui.Text("No data", secondary: true)); return; }
        // Long periods: one bar per week or month so bars stay readable.
        var buckets = days.Count <= 62 ? days.Select(d => (Label: d.Day.ToString("d MMM"), Hours: d.Hours)).ToList()
            : days.Count <= 400 ? days.GroupBy(d => d.Day.AddDays(-(((int)d.Day.DayOfWeek + 6) % 7))).Select(g => (Label: "Week of " + g.Key.ToString("d MMM"), Hours: g.Sum(x => x.Hours))).ToList()
            : days.GroupBy(d => new DateTime(d.Day.Year, d.Day.Month, 1)).Select(g => (Label: g.Key.ToString("MMM yyyy"), Hours: g.Sum(x => x.Hours))).ToList();
        var max = Math.Max(Tr.Settings.WorkingDayHours, buckets.Max(b => b.Hours));
        if (max <= 0) max = 1;
        for (var i = 0; i < buckets.Count; i++)
        {
            chart.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var (label, hours) = buckets[i];
            var bar = new Rectangle { VerticalAlignment = VerticalAlignment.Bottom, RadiusX = 2, RadiusY = 2, Fill = (Microsoft.UI.Xaml.Media.Brush)Application.Current.Resources["AccentFillColorDefaultBrush"] };
            var cell = new Grid { Background = new Microsoft.UI.Xaml.Media.SolidColorBrush(Microsoft.UI.Colors.Transparent) };
            cell.Children.Add(bar);
            cell.SizeChanged += (_, e) => bar.Height = Math.Max(hours > 0 ? 2 : 0, e.NewSize.Height * hours / max);
            ToolTipService.SetToolTip(cell, $"{label}: {Tr.Format(hours * 3600)}");
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(cell, $"{label}: {Tr.Format(hours * 3600)}");
            Grid.SetColumn(cell, i);
            chart.Children.Add(cell);
        }
    }

    async Task Export(bool json)
    {
        var entries = Tr.Filtered(filter.Filter).OrderBy(e => e.Start).ToList();
        if (entries.Count == 0) { await Ui.Info("Nothing to export", "No entries in this period."); return; }
        var name = "TimeCraft-entries-" + filter.Filter.Range.FileLabel();
        var saved = json ? await Ui.SaveBytes(name, "JSON", ".json", Exporter.Json(Tr, entries))
                         : await Ui.SaveBytes(name, "CSV (Excel)", ".csv", Exporter.Csv(Tr, entries));
        // Only mark entries as billed when the file was really written.
        if (saved && markBilled && !Tr.ReadOnly) Tr.UpdateEntries(entries.Where(e => !e.IsRunning).Select(e => e.Id), e => e.Billed = true);
    }

    async Task ExportSummary()
    {
        var parts = Tr.ReportDays(Tr.Filtered(filter.Filter, includeOverlaps: true), filter.Filter.Range.Interval());
        var rows = Tr.BuildRows(parts, grouping);
        await Ui.SaveBytes("TimeCraft-summary-" + filter.Filter.Range.FileLabel(), "CSV (Excel)", ".csv", Exporter.SummaryCsv(rows, grouping));
    }
}
