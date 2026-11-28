using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using NotchDeck.Core;
using NotchDeck.Interop;

namespace NotchDeck.Widgets;

public sealed class ShelfItem
{
    public ShelfItem(string path)
    {
        Path = path;
        Name = System.IO.Path.GetFileName(path.TrimEnd('\\'));
        if (string.IsNullOrEmpty(Name)) Name = path;
        Icon = LoadIcon(path);
    }

    public string Path { get; }
    public string Name { get; }
    public ImageSource? Icon { get; }

    private static ImageSource? LoadIcon(string path)
    {
        var info = new Native.SHFILEINFO();
        IntPtr result = Native.SHGetFileInfo(path, 0, ref info, (uint)Marshal.SizeOf(info), Native.SHGFI_ICON | Native.SHGFI_LARGEICON);
        if (result == IntPtr.Zero || info.hIcon == IntPtr.Zero) return null;
        try
        {
            var source = Imaging.CreateBitmapSourceFromHIcon(info.hIcon, Int32Rect.Empty, BitmapSizeOptions.FromEmptyOptions());
            source.Freeze();
            return source;
        }
        finally
        {
            Native.DestroyIcon(info.hIcon);
        }
    }
}

/// <summary>A temporary place to park files: drop them on the island, drag them out later.</summary>
public sealed class ShelfModel : ObservableObject
{
    public ObservableCollection<ShelfItem> Items { get; } = new();

    public ICommand RemoveCommand { get; }
    public ICommand ClearCommand { get; }
    public ICommand RevealCommand { get; }

    public ShelfModel()
    {
        RemoveCommand = new RelayCommand(p => { if (p is ShelfItem item) Items.Remove(item); });
        ClearCommand = new RelayCommand(() => Items.Clear());
        RevealCommand = new RelayCommand(p =>
        {
            if (p is ShelfItem item && (File.Exists(item.Path) || Directory.Exists(item.Path)))
                Process.Start("explorer.exe", $"/select,\"{item.Path}\"");
        });
    }

    public void Add(IEnumerable<string> paths)
    {
        foreach (var path in paths)
        {
            if (Items.Any(i => string.Equals(i.Path, path, StringComparison.OrdinalIgnoreCase))) continue;
            if (!File.Exists(path) && !Directory.Exists(path)) continue;
            Items.Add(new ShelfItem(path));
        }
    }

    /// <summary>Drops items whose files were moved or deleted since they were shelved.</summary>
    public void Prune()
    {
        foreach (var item in Items.Where(i => !File.Exists(i.Path) && !Directory.Exists(i.Path)).ToList())
            Items.Remove(item);
    }
}
