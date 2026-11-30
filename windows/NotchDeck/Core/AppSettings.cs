using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.CompilerServices;
using Microsoft.Win32;

namespace NotchDeck.Core;

/// <summary>
/// User preferences in %APPDATA%\NotchDeck\settings.json (settings schema v2, see
/// <see cref="SettingsKeys"/>), saved on every change. Settings written by v0.3.0 and
/// earlier are moved over once by <see cref="SettingsMigration"/>. The property names
/// are unchanged, so bindings and PropertyChanged listeners keep working.
/// </summary>
public sealed class AppSettings : ObservableObject
{
    public static string DataDirectory { get; } =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "NotchDeck");

    private static string FilePath => Path.Combine(DataDirectory, "settings.json");

    public static AppSettings Current { get; private set; } = new(SettingsStore.InMemory());

    /// <summary>Reads settings.json (migrating or setting aside an unreadable file).</summary>
    public static void Load() => Current = new AppSettings(SettingsStore.Load(FilePath, Log.Write));

    public AppSettings(SettingsStore store) => Store = store;

    /// <summary>The underlying file; ModuleHost uses the same one.</summary>
    public SettingsStore Store { get; }

    private T Get<T>(string key, T fallback) => Store.Get(key, fallback);

    private void Set<T>(string key, T value, T current, [CallerMemberName] string? name = null)
    {
        if (EqualityComparer<T>.Default.Equals(value, current)) return;
        Store.Set(key, value);
        OnPropertyChanged(name);
    }

    // Modules
    public bool ShowNowPlaying { get => Enabled(ModuleCatalog.NowPlaying); set => Set(SettingsKeys.ModuleEnabled(ModuleIds.NowPlaying), value, ShowNowPlaying); }
    public bool ShowCalendar { get => Enabled(ModuleCatalog.Calendar); set => Set(SettingsKeys.ModuleEnabled(ModuleIds.Calendar), value, ShowCalendar); }
    public bool ShowShelf { get => Enabled(ModuleCatalog.Shelf); set => Set(SettingsKeys.ModuleEnabled(ModuleIds.Shelf), value, ShowShelf); }
    public bool ShowClipboard { get => Enabled(ModuleCatalog.Clipboard); set => Set(SettingsKeys.ModuleEnabled(ModuleIds.Clipboard), value, ShowClipboard); }
    public bool ShowTimer { get => Enabled(ModuleCatalog.Timer); set => Set(SettingsKeys.ModuleEnabled(ModuleIds.Timer), value, ShowTimer); }
    public bool ShowMacros { get => Enabled(ModuleCatalog.Macros); set => Set(SettingsKeys.ModuleEnabled(ModuleIds.Macros), value, ShowMacros); }
    public bool ShowBattery { get => Enabled(ModuleCatalog.Battery); set => Set(SettingsKeys.ModuleEnabled(ModuleIds.Battery), value, ShowBattery); }

    private bool Enabled(ModuleDescriptor module) => Get(SettingsKeys.ModuleEnabled(module.Id), module.DefaultEnabled);

    public bool IsModuleEnabled(string id) =>
        ModuleCatalog.Find(id) is { } module && Enabled(module);

    /// <summary>
    /// Turns a module on or off from Settings. Raises the matching Show… property, so the
    /// island's bindings update and IslandViewModel tells ModuleHost to start/stop it.
    /// </summary>
    public void SetModuleEnabled(string id, bool on)
    {
        if (ModuleCatalog.Find(id) is null || IsModuleEnabled(id) == on) return;
        Store.Set(SettingsKeys.ModuleEnabled(id), on);
        if (ShowPropertyFor(id) is { } property) OnPropertyChanged(property);
    }

    private static string? ShowPropertyFor(string id) => id switch
    {
        ModuleIds.NowPlaying => nameof(ShowNowPlaying),
        ModuleIds.Calendar => nameof(ShowCalendar),
        ModuleIds.Shelf => nameof(ShowShelf),
        ModuleIds.Clipboard => nameof(ShowClipboard),
        ModuleIds.Timer => nameof(ShowTimer),
        ModuleIds.Macros => nameof(ShowMacros),
        ModuleIds.Battery => nameof(ShowBattery),
        _ => null,
    };

    // Island
    /// <summary>Show music / timer / recording indicators while the island is closed.</summary>
    public bool LiveActivities { get => Get(SettingsKeys.LiveActivities, true); set => Set(SettingsKeys.LiveActivities, value, LiveActivities); }

    public int OpenDelayMs
    {
        get => Math.Clamp(Get(SettingsKeys.OpenDelayMs, 150), 0, 2000);
        set => Set(SettingsKeys.OpenDelayMs, Math.Clamp(value, 0, 2000), OpenDelayMs);
    }

    public int CloseDelayMs
    {
        get => Math.Clamp(Get(SettingsKeys.CloseDelayMs, 400), 0, 5000);
        set => Set(SettingsKeys.CloseDelayMs, Math.Clamp(value, 0, 5000), CloseDelayMs);
    }

    public bool HideInFullscreen { get => Get(SettingsKeys.HideInFullscreen, true); set => Set(SettingsKeys.HideInFullscreen, value, HideInFullscreen); }

    // Calendar
    /// <summary>One iCal (.ics) URL per line, e.g. the "secret address" from Google or Outlook.</summary>
    public string CalendarFeeds { get => Get(SettingsKeys.CalendarFeeds, ""); set => Set(SettingsKeys.CalendarFeeds, value ?? "", CalendarFeeds); }

    // Macros
    public bool RecordMouseMoves { get => Get(SettingsKeys.MacroRecordMouseMoves, true); set => Set(SettingsKeys.MacroRecordMouseMoves, value, RecordMouseMoves); }
    public string RecordHotkey { get => Get(SettingsKeys.MacroRecordHotkey, "Ctrl+Alt+R"); set => Set(SettingsKeys.MacroRecordHotkey, value ?? "", RecordHotkey); }
    public string PlayLastHotkey { get => Get(SettingsKeys.MacroPlayLastHotkey, "Ctrl+Alt+P"); set => Set(SettingsKeys.MacroPlayLastHotkey, value ?? "", PlayLastHotkey); }

    // Updates (see UpdateService). Same names as the macOS updates.* keys.
    public const string StableChannel = "stable";
    public const string BetaChannel = "beta";

    public bool AutoCheckUpdates { get => Get(SettingsKeys.UpdatesAutoCheck, true); set => Set(SettingsKeys.UpdatesAutoCheck, value, AutoCheckUpdates); }

    public string UpdateChannel
    {
        get => Get(SettingsKeys.UpdatesChannel, StableChannel) == BetaChannel ? BetaChannel : StableChannel;
        set
        {
            Set(SettingsKeys.UpdatesChannel, value == BetaChannel ? BetaChannel : StableChannel, UpdateChannel);
            OnPropertyChanged(nameof(IncludeBetaUpdates));
        }
    }

    public bool IncludeBetaUpdates
    {
        get => UpdateChannel == BetaChannel;
        set => UpdateChannel = value ? BetaChannel : StableChannel;
    }

    // Launch at login lives in the registry, not in the JSON file.
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string RunValue = "NotchDeck";

    public bool LaunchAtLogin
    {
        get
        {
            using var key = Registry.CurrentUser.OpenSubKey(RunKey);
            return key?.GetValue(RunValue) is string;
        }
        set
        {
            try
            {
                using var key = Registry.CurrentUser.CreateSubKey(RunKey);
                if (value)
                {
                    var exe = LaunchExecutable();
                    if (exe is not null) key.SetValue(RunValue, $"\"{exe}\"");
                }
                else
                {
                    key.DeleteValue(RunValue, throwOnMissingValue: false);
                }
            }
            catch (Exception ex)
            {
                Log.Error(ex);
            }
            OnPropertyChanged();
        }
    }

    /// <summary>
    /// The exe to start at sign-in. An installed copy runs from
    /// %LocalAppData%\NotchDeck\current\NotchDeck.exe; Velopack keeps a launcher one
    /// folder up that always starts the newest version, so that's the one to register.
    /// </summary>
    private static string? LaunchExecutable()
    {
        var exe = Environment.ProcessPath ?? Process.GetCurrentProcess().MainModule?.FileName;
        if (exe is null) return null;
        var folder = Path.GetDirectoryName(exe);
        if (folder is not null && string.Equals(Path.GetFileName(folder), "current", StringComparison.OrdinalIgnoreCase))
        {
            var launcher = Path.Combine(Path.GetDirectoryName(folder) ?? folder, Path.GetFileName(exe));
            if (File.Exists(launcher)) return launcher;
        }
        return exe;
    }

    /// <summary>
    /// If launch at sign-in is on but points at another copy (e.g. the old portable exe
    /// before installing with Setup), points it at this one.
    /// </summary>
    public void RefreshLaunchAtLoginPath()
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(RunKey);
            if (key?.GetValue(RunValue) is not string registered) return;
            var exe = LaunchExecutable();
            if (exe is not null && !string.Equals(registered.Trim('"'), exe, StringComparison.OrdinalIgnoreCase))
                LaunchAtLogin = true;
        }
        catch (Exception ex)
        {
            Log.Error(ex);
        }
    }

    /// <summary>Called by the uninstaller.</summary>
    public static void RemoveLaunchAtLogin()
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(RunKey, writable: true);
            key?.DeleteValue(RunValue, throwOnMissingValue: false);
        }
        catch
        {
            // Uninstalling must not fail because of this.
        }
    }
}
