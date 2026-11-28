using System;
using System.Collections.Generic;
using System.Windows.Input;

namespace NotchDeck.Interop;

/// <summary>A keyboard shortcut such as "Ctrl+Alt+R".</summary>
public readonly record struct Hotkey(uint Modifiers, uint Vk)
{
    public bool HasCtrl => (Modifiers & Native.MOD_CONTROL) != 0;
    public bool HasAlt => (Modifiers & Native.MOD_ALT) != 0;
    public bool HasShift => (Modifiers & Native.MOD_SHIFT) != 0;
    public bool HasWin => (Modifiers & Native.MOD_WIN) != 0;

    public static bool TryParse(string? text, out Hotkey hotkey)
    {
        hotkey = default;
        if (string.IsNullOrWhiteSpace(text)) return false;

        uint mods = 0;
        uint? vk = null;
        foreach (var raw in text.Split('+', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
        {
            switch (raw.ToLowerInvariant())
            {
                case "ctrl": case "control": mods |= Native.MOD_CONTROL; continue;
                case "alt": mods |= Native.MOD_ALT; continue;
                case "shift": mods |= Native.MOD_SHIFT; continue;
                case "win": case "windows": case "meta": mods |= Native.MOD_WIN; continue;
            }
            if (vk is not null) return false; // two non-modifier keys
            vk = ParseKey(raw);
            if (vk is null) return false;
        }
        if (vk is null) return false;
        hotkey = new Hotkey(mods, vk.Value);
        return true;
    }

    private static uint? ParseKey(string token)
    {
        if (token.Length == 1)
        {
            char c = char.ToUpperInvariant(token[0]);
            if (c is >= 'A' and <= 'Z' or >= '0' and <= '9') return c;
        }
        var lower = token.ToLowerInvariant();
        if (lower is "esc") lower = "escape";
        if (lower is "del") lower = "delete";
        if (lower is "enter") lower = "return";
        if (Enum.TryParse<Key>(lower, ignoreCase: true, out var key) && key != Key.None)
        {
            int v = KeyInterop.VirtualKeyFromKey(key);
            return v == 0 ? null : (uint)v;
        }
        return null;
    }

    public override string ToString()
    {
        var parts = new List<string>();
        if (HasCtrl) parts.Add("Ctrl");
        if (HasAlt) parts.Add("Alt");
        if (HasShift) parts.Add("Shift");
        if (HasWin) parts.Add("Win");
        parts.Add(KeyName(Vk));
        return string.Join("+", parts);
    }

    public static string KeyName(uint vk)
    {
        if (vk is >= 'A' and <= 'Z' or >= '0' and <= '9') return ((char)vk).ToString();
        var key = KeyInterop.KeyFromVirtualKey((int)vk);
        return key == Key.None ? $"0x{vk:X2}" : key.ToString();
    }

    /// <summary>Virtual keys of the modifiers this hotkey uses (generic VK codes).</summary>
    public IEnumerable<ushort> ModifierVks()
    {
        if (HasCtrl) yield return Native.VK_CONTROL;
        if (HasAlt) yield return Native.VK_MENU;
        if (HasShift) yield return Native.VK_SHIFT;
        if (HasWin) yield return Native.VK_LWIN;
    }

    /// <summary>True if every modifier of this hotkey is physically held right now.</summary>
    public bool ModifiersHeld()
    {
        if (HasCtrl && !Native.IsKeyDown(Native.VK_CONTROL)) return false;
        if (HasAlt && !Native.IsKeyDown(Native.VK_MENU)) return false;
        if (HasShift && !Native.IsKeyDown(Native.VK_SHIFT)) return false;
        if (HasWin && !Native.IsKeyDown(Native.VK_LWIN) && !Native.IsKeyDown(Native.VK_RWIN)) return false;
        return true;
    }
}

/// <summary>System-wide hotkeys via RegisterHotKey.</summary>
public sealed class GlobalHotkeys : IDisposable
{
    private readonly MessageWindow _window;
    private readonly Dictionary<int, Action> _handlers = new();
    private int _nextId = 1;

    public GlobalHotkeys(MessageWindow window)
    {
        _window = window;
        _window.Message += OnMessage;
    }

    /// <summary>Registers a hotkey. Returns its id, or null if another app already owns it.</summary>
    public int? Register(Hotkey hotkey, Action action)
    {
        int id = _nextId++;
        if (!Native.RegisterHotKey(_window.Handle, id, hotkey.Modifiers | Native.MOD_NOREPEAT, hotkey.Vk))
            return null;
        _handlers[id] = action;
        return id;
    }

    public void Unregister(int id)
    {
        if (_handlers.Remove(id)) Native.UnregisterHotKey(_window.Handle, id);
    }

    private void OnMessage(int msg, IntPtr wParam, IntPtr lParam)
    {
        if (msg == Native.WM_HOTKEY && _handlers.TryGetValue(wParam.ToInt32(), out var action))
            action();
    }

    public void Dispose()
    {
        foreach (var id in new List<int>(_handlers.Keys)) Unregister(id);
        _window.Message -= OnMessage;
    }
}
