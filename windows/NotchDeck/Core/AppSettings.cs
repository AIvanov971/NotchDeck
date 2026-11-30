using System;
using System.Diagnostics;
using System.IO;
using System.Runtime.CompilerServices;
using System.Text.Json;
using System.Text.Json.Serialization;
using Microsoft.Win32;

namespace NotchDeck.Core;

/// <summary>User preferences, saved to %APPDATA%\NotchDeck\settings.json on every change.</summary>
public sealed class AppSettings : ObservableObject
{
    public static string DataDirectory { get; } =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "NotchDeck");

    private static string FilePath => Path.Combine(DataDirectory, "settings.json");

    private static readonly JsonSerializerOptions Json = new()
    {
        WriteIndented = true,
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
    };

    private static bool s_loading;

    public static AppSettings Current { get; private set; } = new();

    public static void Load()
    {
        s_loading = true;
        try
        {
            if (File.Exists(FilePath))
                Current = JsonSerializer.Deserialize<AppSettings>(File.ReadAllText(FilePath), Json) ?? new AppSettings();
        }
        catch (Exception ex)
        {
            Log.Write("Couldn't read settings, using defaults: " + ex.Message);
            Current = new AppSettings();
        }
        finally
        {
            s_loading = false;
        }
    }

    public void Save()
    {
        if (s_loading) return;
        try
        {
            Directory.CreateDirectory(DataDirectory);
            File.WriteAllText(FilePath, JsonSerializer.Serialize(this, Json));
        }
        catch (Exception ex)
        {
            Log.Error(ex);
        }
    }

    private void Set<T>(ref T field, T value, [CallerMemberName] string? name = null)
    {
        if (SetProperty(ref field, value, name)) Save();
    }

    // Widgets
    private bool _showNowPlaying = true;
    public bool ShowNowPlaying { get => _showNowPlaying; set => Set(ref _showNowPlaying, value); }

    private bool _showCalendar = true;
    public bool ShowCalendar { get => _showCalendar; set => Set(ref _showCalendar, value); }

    private bool _showShelf = true;
    public bool ShowShelf { get => _showShelf; set => Set(ref _showShelf, value); }

    private bool _showClipboard = true;
    public bool ShowClipboard { get => _showClipboard; set => Set(ref _showClipboard, value); }

    private bool _showTimer = true;
    public bool ShowTimer { get => _showTimer; set => Set(ref _showTimer, value); }

    private bool _showMacros = true;
    public bool ShowMacros { get => _showMacros; set => Set(ref _showMacros, value); }

    private bool _showBattery = true;
    public bool ShowBattery { get => _showBattery; set => Set(ref _showBattery, value); }

    // Behaviour
    private bool _liveActivities = true;
    /// <summary>Show music / timer / recording indicators while the island is closed.</summary>
    public bool LiveActivities { get => _liveActivities; set => Set(ref _liveActivities, value); }

    private int _openDelayMs = 150;
    public int OpenDelayMs { get => _openDelayMs; set => Set(ref _openDelayMs, Math.Clamp(value, 0, 2000)); }

    private int _closeDelayMs = 400;
    public int CloseDelayMs { get => _closeDelayMs; set => Set(ref _closeDelayMs, Math.Clamp(value, 0, 5000)); }

    private bool _hideInFullscreen = true;
    public bool HideInFullscreen { get => _hideInFullscreen; set => Set(ref _hideInFullscreen, value); }

    // Calendar
    private string _calendarFeeds = "";
    /// <summary>One iCal (.ics) URL per line, e.g. the "secret address" from Google or Outlook.</summary>
    public string CalendarFeeds { get => _calendarFeeds; set => Set(ref _calendarFeeds, value ?? ""); }

    // Macros
    private bool _recordMouseMoves = true;
    public bool RecordMouseMoves { get => _recordMouseMoves; set => Set(ref _recordMouseMoves, value); }

    private string _recordHotkey = "Ctrl+Alt+R";
    public string RecordHotkey { get => _recordHotkey; set => Set(ref _recordHotkey, value ?? ""); }

    private string _playLastHotkey = "Ctrl+Alt+P";
    public string PlayLastHotkey { get => _playLastHotkey; set => Set(ref _playLastHotkey, value ?? ""); }

    // Updates (see UpdateService). Same names as the macOS settings.updates.* keys.
    public const string StableChannel = "stable";
    public const string BetaChannel = "beta";

    private bool _autoCheckUpdates = true;
    public bool AutoCheckUpdates { get => _autoCheckUpdates; set => Set(ref _autoCheckUpdates, value); }

    private string _updateChannel = StableChannel;
    public string UpdateChannel
    {
        get => _updateChannel;
        set
        {
            if (value != BetaChannel) value = StableChannel;
            Set(ref _updateChannel, value);
            OnPropertyChanged(nameof(IncludeBetaUpdates));
        }
    }

    [JsonIgnore]
    public bool IncludeBetaUpdates
    {
        get => UpdateChannel == BetaChannel;
        set => UpdateChannel = value ? BetaChannel : StableChannel;
    }

    // Launch at login lives in the registry, not in the JSON file.
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string RunValue = "NotchDeck";

    [JsonIgnore]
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
