using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using TimeCraft.Core;

namespace TimeCraft.Windows.Pages;

/// <summary>A section of the main window. Refresh rebuilds from the data; Tick updates running times.</summary>
public abstract class PageBase : UserControl
{
    protected static AppState App => AppState.Current;
    protected static Tracker Tr => App.Tracker;

    protected PageBase()
    {
        FontSize = App.Prefs.FontSize;
        Padding = new Thickness(24, 16, 24, 16);
    }

    public abstract void Refresh();
    public virtual void Tick() { }
}
