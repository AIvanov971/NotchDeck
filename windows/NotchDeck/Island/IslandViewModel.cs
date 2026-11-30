using System;
using System.ComponentModel;
using System.Windows;
using System.Windows.Input;
using System.Windows.Threading;
using NotchDeck.Core;
using NotchDeck.Interop;
using NotchDeck.Macros;
using NotchDeck.Widgets;

namespace NotchDeck.Island;

public enum IslandTab { Home, Shelf, Clipboard, Timer, Macros }

/// <summary>What the closed island shows beside its centre.</summary>
public enum IslandAccessory { None, Music, Timer, Recording, Playing, Charging }

/// <summary>Shared state for the island and every widget.</summary>
public sealed class IslandViewModel : ObservableObject
{
    private readonly MessageWindow _messages;
    private readonly DispatcherTimer _chargingTimer;
    private bool _showCharging;

    public AppSettings Settings => AppSettings.Current;
    public NowPlayingModel NowPlaying { get; } = new();
    public CalendarModel Calendar { get; } = new();
    public ClipboardMonitor Clipboard { get; } = new();
    public ShelfModel Shelf { get; } = new();
    public TimerModel Timer { get; } = new();
    public BatteryMonitor Battery { get; } = new();
    public MacroService Macros { get; }

    public ICommand OpenSettingsCommand { get; }
    public ICommand OpenStudioCommand { get; }

    /// <summary>Raised whenever the closed-island size may have changed.</summary>
    public event Action? AccessoryChanged;

    public IslandViewModel(MacroService macros, MessageWindow messages, Action openSettings, Action<Macro?> openStudio)
    {
        Macros = macros;
        _messages = messages;
        OpenSettingsCommand = new RelayCommand(openSettings);
        OpenStudioCommand = new RelayCommand(p => openStudio(p as Macro));

        _chargingTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(3) };
        _chargingTimer.Tick += (_, _) =>
        {
            _chargingTimer.Stop();
            _showCharging = false;
            RaiseAccessory();
        };
        Battery.PowerConnected += _ =>
        {
            _showCharging = true;
            _chargingTimer.Stop();
            _chargingTimer.Start();
            RaiseAccessory();
        };

        Host = new ModuleHost(new[]
        {
            new ModuleRegistration(ModuleCatalog.NowPlaying, _ => new NowPlayingModule(NowPlaying)),
            new ModuleRegistration(ModuleCatalog.Calendar, _ => new CalendarModule(Calendar)),
            new ModuleRegistration(ModuleCatalog.Shelf, _ => new ShelfModule()),
            new ModuleRegistration(ModuleCatalog.Clipboard, _ => new ClipboardModule(Clipboard, _messages)),
            new ModuleRegistration(ModuleCatalog.Macros, _ => new MacrosModule(Macros)),
            new ModuleRegistration(ModuleCatalog.Timer, _ => new TimerModule(Timer)),
            new ModuleRegistration(ModuleCatalog.Battery, _ => new BatteryModule(Battery)),
        }, Settings.Store);

        Host.PropertyChanged += (_, e) => { if (e.PropertyName == nameof(ModuleHost.CurrentActivity)) RaiseAccessory(); };
        Macros.PropertyChanged += (_, e) => { if (e.PropertyName == nameof(MacroService.State)) RaiseAccessory(); };
        Settings.PropertyChanged += OnSettingsChanged;
    }

    /// <summary>Runs the widgets as modules (modules.&lt;id&gt;.enabled, same as the Show… switches).</summary>
    public ModuleHost Host { get; }

    public void Start() => Host.Start();

    /// <summary>The Show… switches in Settings turn modules on and off; the host starts/stops them.</summary>
    private static readonly (string Property, string ModuleId)[] Switches =
    {
        (nameof(AppSettings.ShowNowPlaying), ModuleIds.NowPlaying),
        (nameof(AppSettings.ShowCalendar), ModuleIds.Calendar),
        (nameof(AppSettings.ShowShelf), ModuleIds.Shelf),
        (nameof(AppSettings.ShowClipboard), ModuleIds.Clipboard),
        (nameof(AppSettings.ShowMacros), ModuleIds.Macros),
        (nameof(AppSettings.ShowTimer), ModuleIds.Timer),
        (nameof(AppSettings.ShowBattery), ModuleIds.Battery),
    };

    private void OnSettingsChanged(object? sender, PropertyChangedEventArgs e)
    {
        foreach (var (property, id) in Switches)
        {
            if (e.PropertyName != property) continue;
            Host.SetEnabled(id, Settings.Store.Get(SettingsKeys.ModuleEnabled(id), true));
        }
        if (!IsTabVisible(CurrentTab)) CurrentTab = IslandTab.Home;
        RaiseAccessory();
    }

    private static string? ModuleOf(IslandTab tab) => tab switch
    {
        IslandTab.Shelf => ModuleIds.Shelf,
        IslandTab.Clipboard => ModuleIds.Clipboard,
        IslandTab.Timer => ModuleIds.Timer,
        IslandTab.Macros => ModuleIds.Macros,
        _ => null,
    };

    // MARK: Island state

    private bool _isExpanded;
    public bool IsExpanded { get => _isExpanded; set => SetProperty(ref _isExpanded, value); }

    private bool _isPaused;
    /// <summary>Paused from the tray: the island stays closed and ignores the pointer.</summary>
    public bool IsPaused { get => _isPaused; set => SetProperty(ref _isPaused, value); }

    private bool _isDropTargeted;
    public bool IsDropTargeted { get => _isDropTargeted; set => SetProperty(ref _isDropTargeted, value); }

    private IslandTab _currentTab = IslandTab.Home;
    public IslandTab CurrentTab { get => _currentTab; set => SetProperty(ref _currentTab, value); }

    /// <summary>Home always; a module's tab while the module runs.</summary>
    public bool IsTabVisible(IslandTab tab) =>
        tab == IslandTab.Home || (ModuleOf(tab) is { } id && Host.Module(id) is not null);

    public IslandAccessory Accessory
    {
        get
        {
            // Recording and playback always show: you need to know the keyboard is being watched.
            if (Macros.IsRecording) return IslandAccessory.Recording;
            if (Macros.IsPlaying) return IslandAccessory.Playing;
            if (_showCharging) return IslandAccessory.Charging;
            if (!Settings.LiveActivities) return IslandAccessory.None;
            // The running module with the highest-priority live activity (timer over music).
            return Host.CurrentActivity?.ModuleId switch
            {
                ModuleIds.Timer => IslandAccessory.Timer,
                ModuleIds.NowPlaying => IslandAccessory.Music,
                _ => IslandAccessory.None,
            };
        }
    }

    /// <summary>Size of the closed island in DIPs. With nothing to show it's a slim handle.</summary>
    public Size CollapsedSize => Accessory switch
    {
        IslandAccessory.None => new Size(150, 7),
        IslandAccessory.Recording or IslandAccessory.Playing => new Size(280, 30),
        _ => new Size(250, 30),
    };

    public Size ExpandedSize { get; } = new(720, 250);

    private void RaiseAccessory()
    {
        OnPropertyChanged(nameof(Accessory));
        OnPropertyChanged(nameof(CollapsedSize));
        AccessoryChanged?.Invoke();
    }

    public void OnExpanded()
    {
        if (!IsTabVisible(CurrentTab)) CurrentTab = IslandTab.Home;
        if (Macros.IsRecording || Macros.IsPlaying) CurrentTab = IslandTab.Macros;
        (Host.Module(ModuleIds.Calendar) as CalendarModule)?.RefreshIfStale();
        (Host.Module(ModuleIds.Battery) as BatteryModule)?.Poll();
        Shelf.Prune();
    }

    public void OnCollapsed() => IsDropTargeted = false;
}
