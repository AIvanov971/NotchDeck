using System;
using System.Windows.Interop;

namespace NotchDeck.Interop;

/// <summary>
/// A hidden message-only window. Global hotkeys and the clipboard listener
/// deliver their notifications here.
/// </summary>
public sealed class MessageWindow : IDisposable
{
    private static readonly IntPtr HWND_MESSAGE = new(-3);
    private readonly HwndSource _source;

    public IntPtr Handle => _source.Handle;

    /// <summary>Raised on the UI thread for every message: (msg, wParam, lParam).</summary>
    public event Action<int, IntPtr, IntPtr>? Message;

    public MessageWindow()
    {
        var parameters = new HwndSourceParameters("NotchDeckMessages")
        {
            Width = 0,
            Height = 0,
            WindowStyle = 0,
            ParentWindow = HWND_MESSAGE,
        };
        _source = new HwndSource(parameters);
        _source.AddHook(WndProc);
    }

    private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        Message?.Invoke(msg, wParam, lParam);
        return IntPtr.Zero;
    }

    public void Dispose() => _source.Dispose();
}
