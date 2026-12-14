using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Markup;
using Microsoft.UI.Xaml.XamlTypeInfo;

namespace TimeCraft.Windows;

/// <summary>
/// The WinUI application. There is no App.xaml: the standard control styles are merged in code and
/// this class supplies their XAML type information, which the XAML compiler would otherwise generate.
/// </summary>
public sealed partial class App : Application, IXamlMetadataProvider
{
    readonly XamlControlsXamlMetaDataProvider controls = new();
    MainWindow? window;

    public App()
    {
        UnhandledException += (_, e) =>
        {
            e.Handled = true;
            CrashLog.Write(e.Exception);
        };
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        Resources.MergedDictionaries.Add(new XamlControlsResources());
        window = new MainWindow();
        window.Start(showWindow: !Program.StartMinimized);
    }

    public IXamlType GetXamlType(Type type) => controls.GetXamlType(type);
    public IXamlType GetXamlType(string fullName) => controls.GetXamlType(fullName);
    public XmlnsDefinition[] GetXmlnsDefinitions() => controls.GetXmlnsDefinitions();
}

internal static class CrashLog
{
    public static void Write(Exception e)
    {
        try
        {
            var folder = TimeCraft.Core.DataStore.DefaultFolder();
            Directory.CreateDirectory(folder);
            File.AppendAllText(Path.Combine(folder, "errors.log"), $"{DateTimeOffset.Now:O} {e}\n\n");
        }
        catch (Exception) { }
    }
}
