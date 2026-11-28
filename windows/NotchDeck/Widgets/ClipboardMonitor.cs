using System;
using System.Collections.ObjectModel;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows;
using System.Windows.Input;
using NotchDeck.Core;
using NotchDeck.Interop;

namespace NotchDeck.Widgets;

public sealed record ClipItem(string Text, DateTime CopiedAt)
{
    public string Preview
    {
        get
        {
            var line = Text.Replace("\r", " ").Replace("\n", " ").Replace("\t", " ").Trim();
            return line.Length > 120 ? line[..120] + "…" : line;
        }
    }
    public string TimeText => CopiedAt.ToString("HH:mm");
}

/// <summary>
/// The last 25 pieces of text you copied, kept in memory only. Content that password
/// managers flag as private (ExcludeClipboardContentFromMonitorProcessing,
/// CanIncludeInClipboardHistory = 0) is skipped.
/// </summary>
public sealed class ClipboardMonitor : ObservableObject
{
    private const int MaxItems = 25;
    private MessageWindow? _window;

    public ObservableCollection<ClipItem> Items { get; } = new();

    public ICommand CopyCommand { get; }
    public ICommand ClearCommand { get; }

    public ClipboardMonitor()
    {
        CopyCommand = new RelayCommand(p => { if (p is ClipItem item) Copy(item); });
        ClearCommand = new RelayCommand(() => Items.Clear());
    }

    public void Start(MessageWindow window)
    {
        if (_window is not null) return;
        _window = window;
        _window.Message += OnMessage;
        if (!Native.AddClipboardFormatListener(window.Handle))
            Log.Write($"AddClipboardFormatListener failed: {Marshal.GetLastWin32Error()}");
    }

    public void Stop()
    {
        if (_window is null) return;
        Native.RemoveClipboardFormatListener(_window.Handle);
        _window.Message -= OnMessage;
        _window = null;
        Items.Clear();
    }

    private void OnMessage(int msg, IntPtr wParam, IntPtr lParam)
    {
        if (msg == Native.WM_CLIPBOARDUPDATE) Capture();
    }

    private void Capture()
    {
        // Another app may still have the clipboard open; retry briefly.
        for (int attempt = 0; attempt < 3; attempt++)
        {
            try
            {
                var data = Clipboard.GetDataObject();
                if (data is null) return;
                if (IsPrivate(data)) return;
                if (!data.GetDataPresent(DataFormats.UnicodeText)) return;
                if (data.GetData(DataFormats.UnicodeText) is not string text || string.IsNullOrWhiteSpace(text)) return;
                Add(text);
                return;
            }
            catch (ExternalException)
            {
                Thread.Sleep(40);
            }
        }
    }

    private static bool IsPrivate(IDataObject data)
    {
        if (data.GetDataPresent("ExcludeClipboardContentFromMonitorProcessing")) return true;
        if (data.GetDataPresent("Clipboard Viewer Ignore")) return true;
        if (data.GetDataPresent("CanIncludeInClipboardHistory") &&
            data.GetData("CanIncludeInClipboardHistory") is MemoryStream ms &&
            ms.Length >= 4 && BitConverter.ToInt32(ms.ToArray(), 0) == 0)
            return true;
        return false;
    }

    private void Add(string text)
    {
        var existing = Items.FirstOrDefault(i => i.Text == text);
        if (existing is not null) Items.Remove(existing);
        Items.Insert(0, new ClipItem(text, DateTime.Now));
        while (Items.Count > MaxItems) Items.RemoveAt(Items.Count - 1);
    }

    private static void Copy(ClipItem item)
    {
        try { Clipboard.SetText(item.Text); }
        catch (ExternalException ex) { Log.Write("Couldn't set clipboard: " + ex.Message); }
    }
}
