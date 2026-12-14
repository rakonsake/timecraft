using System.Runtime.InteropServices;
using static TimeCraft.Windows.Native.Win32;

namespace TimeCraft.Windows.Native;

/// <summary>
/// A hidden message-only window on the UI thread. It owns the tray icon and the global hotkey,
/// so their messages arrive through the UI thread's normal message loop.
/// </summary>
internal sealed class MessageWindow : IDisposable
{
    const uint TrayMessage = WM_APP + 1;
    const int HotkeyId = 0x5443; // "TC"
    readonly WndProc proc; // kept alive for the window's lifetime
    readonly IntPtr hwnd;
    IntPtr iconIdle, iconRunning, currentIcon;
    bool trayAdded;
    bool hotkeyRegistered;

    public event Action? TrayClicked;
    public event Action? TrayMenuRequested;
    public event Action? HotkeyPressed;
    public event Action? TaskbarCreated;

    readonly uint taskbarCreatedMessage = RegisterWindowMessage("TaskbarCreated");

    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern uint RegisterWindowMessage(string name);

    public IntPtr Handle => hwnd;

    public MessageWindow()
    {
        proc = Proc;
        var cls = new WNDCLASSEX
        {
            cbSize = (uint)Marshal.SizeOf<WNDCLASSEX>(),
            lpfnWndProc = Marshal.GetFunctionPointerForDelegate(proc),
            hInstance = GetModuleHandle(null),
            lpszClassName = "TimeCraftMessageWindow",
        };
        RegisterClassEx(ref cls);
        // A normal (hidden) top-level window, not HWND_MESSAGE: Explorer's TaskbarCreated broadcast must reach it.
        hwnd = CreateWindowEx(0, cls.lpszClassName, "TimeCraft", 0, 0, 0, 0, 0, IntPtr.Zero, IntPtr.Zero, cls.hInstance, IntPtr.Zero);
        var dir = AppContext.BaseDirectory;
        iconIdle = LoadIcon(Path.Combine(dir, "Assets", "TimeCraft.ico"));
        iconRunning = LoadIcon(Path.Combine(dir, "Assets", "TimeCraftRunning.ico"));
    }

    static IntPtr LoadIcon(string path)
    {
        var size = GetSystemMetrics(49); // SM_CXSMICON
        return File.Exists(path) ? LoadImage(IntPtr.Zero, path, IMAGE_ICON, size, size, LR_LOADFROMFILE) : IntPtr.Zero;
    }

    NOTIFYICONDATA Data(uint flags) => new()
    {
        cbSize = (uint)Marshal.SizeOf<NOTIFYICONDATA>(),
        hWnd = hwnd,
        uID = 1,
        uFlags = flags,
        uCallbackMessage = TrayMessage,
        hIcon = currentIcon,
        szTip = "", szInfo = "", szInfoTitle = "",
        uVersion = NOTIFYICON_VERSION_4,
    };

    public void ShowTray(string tooltip, bool running)
    {
        currentIcon = running && iconRunning != IntPtr.Zero ? iconRunning : iconIdle;
        var d = Data(NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP);
        d.szTip = tooltip.Length > 127 ? tooltip[..127] : tooltip;
        if (!trayAdded)
        {
            trayAdded = Shell_NotifyIcon(NIM_ADD, ref d);
            if (trayAdded) Shell_NotifyIcon(NIM_SETVERSION, ref d);
        }
        else if (!Shell_NotifyIcon(NIM_MODIFY, ref d))
        {
            trayAdded = Shell_NotifyIcon(NIM_ADD, ref d);
            if (trayAdded) Shell_NotifyIcon(NIM_SETVERSION, ref d);
        }
    }

    public void Notify(string title, string message)
    {
        if (!trayAdded) return;
        var d = Data(NIF_INFO);
        d.szInfoTitle = title.Length > 63 ? title[..63] : title;
        d.szInfo = message.Length > 255 ? message[..255] : message;
        d.dwInfoFlags = NIIF_INFO;
        Shell_NotifyIcon(NIM_MODIFY, ref d);
    }

    /// <summary>Ctrl+Alt+Shift+T. Returns false if another app already uses it.</summary>
    public bool SetHotkey(bool enabled)
    {
        if (hotkeyRegistered) { UnregisterHotKey(hwnd, HotkeyId); hotkeyRegistered = false; }
        if (enabled) hotkeyRegistered = RegisterHotKey(hwnd, HotkeyId, MOD_CONTROL | MOD_ALT | MOD_SHIFT | MOD_NOREPEAT, 'T');
        return !enabled || hotkeyRegistered;
    }

    /// <summary>Shows a native popup menu at the cursor; returns the chosen item's id, or 0.</summary>
    public int ShowMenu(IEnumerable<(int Id, string Text, bool Enabled)> items)
    {
        var menu = CreatePopupMenu();
        try
        {
            foreach (var (id, text, enabled) in items)
            {
                if (id == 0) AppendMenu(menu, MF_SEPARATOR, UIntPtr.Zero, null);
                else AppendMenu(menu, MF_STRING | (enabled ? 0 : MF_GRAYED), (UIntPtr)id, text);
            }
            GetCursorPos(out var p);
            SetForegroundWindow(hwnd);
            var chosen = TrackPopupMenuEx(menu, TPM_RIGHTBUTTON | TPM_RETURNCMD | TPM_BOTTOMALIGN, p.X, p.Y, hwnd, IntPtr.Zero);
            PostMessage(hwnd, 0, IntPtr.Zero, IntPtr.Zero); // lets the menu close properly
            return chosen;
        }
        finally { DestroyMenu(menu); }
    }

    IntPtr Proc(IntPtr h, uint msg, IntPtr wParam, IntPtr lParam)
    {
        if (msg == TrayMessage)
        {
            var ev = (int)((long)lParam & 0xFFFF);
            // NOTIFYICON_VERSION_4: a left click arrives as NIN_SELECT, a right click as WM_CONTEXTMENU.
            if (ev is NIN_SELECT or NIN_KEYSELECT) TrayClicked?.Invoke();
            else if (ev == WM_CONTEXTMENU) TrayMenuRequested?.Invoke();
            return IntPtr.Zero;
        }
        if (msg == WM_HOTKEY && (int)wParam == HotkeyId) { HotkeyPressed?.Invoke(); return IntPtr.Zero; }
        if (msg == taskbarCreatedMessage && taskbarCreatedMessage != 0) { trayAdded = false; TaskbarCreated?.Invoke(); return IntPtr.Zero; }
        return DefWindowProc(h, msg, wParam, lParam);
    }

    public void Dispose()
    {
        if (trayAdded) { var d = Data(0); Shell_NotifyIcon(NIM_DELETE, ref d); trayAdded = false; }
        SetHotkey(false);
        if (iconIdle != IntPtr.Zero) DestroyIcon(iconIdle);
        if (iconRunning != IntPtr.Zero) DestroyIcon(iconRunning);
        iconIdle = iconRunning = IntPtr.Zero;
        DestroyWindow(hwnd);
    }
}
