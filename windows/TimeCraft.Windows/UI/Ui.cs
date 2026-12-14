using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Shapes;
using Windows.Storage.Pickers;
using Windows.UI;

namespace TimeCraft.Windows.UI;

/// <summary>Small builders so pages read as layout, plus dialogs and file pickers.</summary>
internal static class Ui
{
    public static Window Window { get; set; } = null!;
    public static IntPtr Hwnd => WinRT.Interop.WindowNative.GetWindowHandle(Window);
    static readonly SemaphoreSlim DialogGate = new(1, 1);

    public static TextBlock Text(string text, double? size = null, bool bold = false, bool secondary = false, bool wrap = false)
    {
        var t = new TextBlock { Text = text, TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center };
        if (size is { } s) t.FontSize = s;
        if (bold) t.FontWeight = FontWeights.SemiBold;
        if (secondary) t.Opacity = 0.7;
        if (wrap) { t.TextWrapping = TextWrapping.WrapWholeWords; t.TextTrimming = TextTrimming.None; }
        return t;
    }

    public static TextBlock Heading(string text) => Text(text, 24, bold: true);
    public static TextBlock Subheading(string text) => Text(text, 17, bold: true);

    public static StackPanel Row(params UIElement?[] children) => Stack(Orientation.Horizontal, 8, children);
    public static StackPanel Col(params UIElement?[] children) => Stack(Orientation.Vertical, 8, children);

    public static StackPanel Stack(Orientation o, double spacing, params UIElement?[] children)
    {
        var p = new StackPanel { Orientation = o, Spacing = spacing };
        foreach (var c in children) if (c is not null) p.Children.Add(c);
        return p;
    }

    public static FontIcon Icon(string glyph, double size = 16) => new() { Glyph = glyph, FontSize = size, FontFamily = new FontFamily("Segoe Fluent Icons,Segoe MDL2 Assets") };

    public static Button Button(string text, Action onClick, string? glyph = null, string? tooltip = null, bool accent = false)
    {
        object content = glyph is null ? text : Row(Icon(glyph), Text(text));
        if (glyph is not null && text.Length == 0) content = Icon(glyph);
        var b = new Button { Content = content };
        if (accent) b.Style = (Style)Application.Current.Resources["AccentButtonStyle"];
        b.Click += (_, _) => onClick();
        var tip = tooltip ?? (text.Length == 0 ? null : null);
        if (tip is not null) ToolTipService.SetToolTip(b, tip);
        if (text.Length == 0 && tooltip is not null) Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(b, tooltip);
        return b;
    }

    public static Button IconButton(string glyph, string name, Action onClick)
    {
        var b = Button("", onClick, glyph, name);
        b.Padding = new Thickness(8, 6, 8, 6);
        return b;
    }

    public static FrameworkElement Labeled(string label, FrameworkElement control, double labelWidth = 150)
    {
        var g = new Grid { ColumnSpacing = 12 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(labelWidth) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var l = Text(label, wrap: true);
        Grid.SetColumn(control, 1);
        g.Children.Add(l);
        g.Children.Add(control);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(control, label);
        return g;
    }

    public static Border Card(UIElement child, double padding = 16) => new()
    {
        Child = child,
        Padding = new Thickness(padding),
        CornerRadius = new CornerRadius(8),
        Background = (Brush)Application.Current.Resources["CardBackgroundFillColorDefaultBrush"],
        BorderBrush = (Brush)Application.Current.Resources["CardStrokeColorDefaultBrush"],
        BorderThickness = new Thickness(1),
    };

    public static Color ColorFrom(string hex)
    {
        var s = hex.Trim().TrimStart('#');
        if (s.Length != 6 || !uint.TryParse(s, System.Globalization.NumberStyles.HexNumber, null, out var v)) v = 0x3B82F6;
        return Color.FromArgb(255, (byte)(v >> 16), (byte)(v >> 8), (byte)v);
    }

    public static SolidColorBrush Brush(string hex) => new(ColorFrom(hex));

    public static Ellipse Dot(string hex, double size = 10) => new() { Width = size, Height = size, Fill = Brush(hex), VerticalAlignment = VerticalAlignment.Center };

    public static ScrollViewer Scroll(UIElement content) => new()
    {
        Content = content,
        HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
        VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
    };

    public static ComboBox Combo<T>(IEnumerable<(T Value, string Label)> items, T selected, Action<T> changed, double width = 220)
    {
        var list = items.ToList();
        var c = new ComboBox { MinWidth = width };
        foreach (var (_, label) in list) c.Items.Add(label);
        c.SelectedIndex = Math.Max(0, list.FindIndex(i => EqualityComparer<T>.Default.Equals(i.Value, selected)));
        c.SelectionChanged += (_, _) => { if (c.SelectedIndex >= 0) changed(list[c.SelectedIndex].Value); };
        return c;
    }

    public static ToggleSwitch Toggle(bool on, Action<bool> changed, string? onText = null, string? offText = null)
    {
        var t = new ToggleSwitch { IsOn = on };
        if (onText is not null) t.OnContent = onText;
        if (offText is not null) t.OffContent = offText;
        t.Toggled += (_, _) => changed(t.IsOn);
        return t;
    }

    public static CheckBox Check(string text, bool on, Action<bool> changed)
    {
        var c = new CheckBox { Content = text, IsChecked = on };
        c.Checked += (_, _) => changed(true);
        c.Unchecked += (_, _) => changed(false);
        return c;
    }

    public static NumberBox Number(double value, double min, double max, Action<double> changed, double step = 1)
    {
        var n = new NumberBox { Value = value, Minimum = min, Maximum = max, SmallChange = step, SpinButtonPlacementMode = NumberBoxSpinButtonPlacementMode.Compact, MinWidth = 120 };
        n.ValueChanged += (_, e) => { if (!double.IsNaN(e.NewValue)) changed(e.NewValue); };
        return n;
    }

    // MARK: Dialogs

    /// <summary>Shows one dialog at a time (WinUI allows only one open ContentDialog).</summary>
    public static async Task<ContentDialogResult> ShowAsync(ContentDialog d)
    {
        await DialogGate.WaitAsync();
        try
        {
            d.XamlRoot = Window.Content.XamlRoot;
            d.RequestedTheme = (Window.Content as FrameworkElement)?.ActualTheme ?? ElementTheme.Default;
            d.FontSize = AppState.Current.Prefs.FontSize;
            if (d.DefaultButton == ContentDialogButton.None && d.PrimaryButtonText.Length > 0) d.DefaultButton = ContentDialogButton.Primary;
            return await d.ShowAsync();
        }
        finally { DialogGate.Release(); }
    }

    public static Task<ContentDialogResult> ShowAsync(string title, object content, string primary = "Save", string close = "Cancel", string? secondary = null)
    {
        var d = new ContentDialog { Title = title, Content = content, PrimaryButtonText = primary, CloseButtonText = close };
        if (secondary is not null) d.SecondaryButtonText = secondary;
        return ShowAsync(d);
    }

    public static async Task<bool> Confirm(string title, string message, string action = "Delete")
    {
        var d = new ContentDialog { Title = title, Content = Text(message, wrap: true), PrimaryButtonText = action, CloseButtonText = "Cancel", DefaultButton = ContentDialogButton.Close };
        return await ShowAsync(d) == ContentDialogResult.Primary;
    }

    public static Task Info(string title, string message) =>
        ShowAsync(new ContentDialog { Title = title, Content = Text(message, wrap: true), CloseButtonText = "OK" });

    // MARK: Files

    public static async Task<string?> PickSaveFile(string suggestedName, string typeLabel, string extension)
    {
        var p = new FileSavePicker { SuggestedFileName = suggestedName, SuggestedStartLocation = PickerLocationId.DocumentsLibrary };
        p.FileTypeChoices.Add(typeLabel, [extension]);
        WinRT.Interop.InitializeWithWindow.Initialize(p, Hwnd);
        var f = await p.PickSaveFileAsync();
        return f?.Path;
    }

    public static async Task<string?> PickOpenFile(params string[] extensions)
    {
        var p = new FileOpenPicker { SuggestedStartLocation = PickerLocationId.DocumentsLibrary };
        foreach (var e in extensions) p.FileTypeFilter.Add(e);
        WinRT.Interop.InitializeWithWindow.Initialize(p, Hwnd);
        var f = await p.PickSingleFileAsync();
        return f?.Path;
    }

    public static async Task<string?> PickFolder()
    {
        var p = new FolderPicker { SuggestedStartLocation = PickerLocationId.ComputerFolder };
        p.FileTypeFilter.Add("*");
        WinRT.Interop.InitializeWithWindow.Initialize(p, Hwnd);
        var f = await p.PickSingleFolderAsync();
        return f?.Path;
    }

    /// <summary>Writes a file picked by the person and reports any error.</summary>
    public static async Task<bool> SaveBytes(string suggestedName, string typeLabel, string extension, byte[] bytes)
    {
        var path = await PickSaveFile(suggestedName, typeLabel, extension);
        if (path is null) return false;
        try
        {
            await File.WriteAllBytesAsync(path, bytes);
            return true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            await Info("Could not save the file", e.Message);
            return false;
        }
    }

    public static string LocalDateTime(DateTimeOffset d) => d.ToLocalTime().ToString("g", System.Globalization.CultureInfo.CurrentCulture);
    public static string LocalTime(DateTimeOffset d) => d.ToLocalTime().ToString("t", System.Globalization.CultureInfo.CurrentCulture);
    public static string LocalDate(DateTimeOffset d) => d.ToLocalTime().ToString("D", System.Globalization.CultureInfo.CurrentCulture);
}
