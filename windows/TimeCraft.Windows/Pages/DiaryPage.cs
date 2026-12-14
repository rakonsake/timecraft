using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using TimeCraft.Core;
using TimeCraft.Windows.UI;

namespace TimeCraft.Windows.Pages;

/// <summary>Diary notes and focus ratings written after recordings. Searches diary text too.</summary>
public sealed class DiaryPage : PageBase
{
    readonly FilterBar filter;
    readonly StackPanel list = new() { Spacing = 10 };
    readonly TextBlock summary = Ui.Text("", secondary: true);
    bool onlyWritten = true;
    bool refreshing;

    public DiaryPage()
    {
        var f = new EntryFilter { SearchDiary = true, Range = new RangeSelection { Preset = RangePreset.Last30 } };
        filter = new FilterBar(f, () => { if (!refreshing) Refresh(); }, billing: false);
        var body = Ui.Col(
            Ui.Heading("Diary"), filter.View,
            Ui.Row(Ui.Check("Only sessions with a note or rating", true, v => { onlyWritten = v; Refresh(); }), summary),
            list);
        body.Spacing = 12;
        Content = Ui.Scroll(body);
    }

    public override void Refresh()
    {
        refreshing = true;
        filter.Refresh(Tr);
        refreshing = false;
        list.Children.Clear();
        var entries = Tr.Filtered(filter.Filter).Where(e => !e.IsRunning && (!onlyWritten || e.Diary.Length > 0 || e.Rating is not null)).Take(500).ToList();
        var rated = entries.Where(e => e.Rating is not null).ToList();
        summary.Text = Dialogs.Plural(entries.Count, "session") + (rated.Count > 0 ? $" · average rating {rated.Average(e => e.Rating!.Value):0.0} of 5" : "");
        if (entries.Count == 0)
            list.Children.Add(Ui.Text("No diary notes here yet. After you stop a timer, TimeCraft asks how it went (change this in Settings › General).", secondary: true, wrap: true));
        foreach (var e in entries)
        {
            var entry = e;
            var head = Ui.Row(
                Ui.Dot(Tr.ColorHex(e.TaskId)),
                Ui.Text(Tr.Path(e.TaskId), bold: true),
                Ui.Text($"{Ui.LocalDateTime(e.Start)} · {Tr.Format(Tr.Duration(e))}", secondary: true),
                e.Rating is { } r ? Ui.Text(new string('★', r) + new string('☆', 5 - r)) : null,
                Ui.IconButton("", "Edit diary", () => _ = Dialogs.Diary(entry)));
            var text = Ui.Text(e.Diary.Length > 0 ? e.Diary : "(no diary text)", wrap: true, secondary: e.Diary.Length == 0);
            text.IsTextSelectionEnabled = true;
            list.Children.Add(Ui.Card(Ui.Col(head, e.Note.Length > 0 ? Ui.Text(e.Note, secondary: true, wrap: true) : null, text), 12));
        }
    }
}
