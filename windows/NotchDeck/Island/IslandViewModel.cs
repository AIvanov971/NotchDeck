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

        NowPlaying.PropertyChanged += (_, e) => { if (e.PropertyName == nameof(NowPlayingModel.IsPlaying)) RaiseAccessory(); };
        Timer.PropertyChanged += (_, e) => { if (e.PropertyName == nameof(TimerModel.IsRunning)) RaiseAccessory(); };
        Macros.PropertyChanged += (_, e) => { if (e.PropertyName == nameof(MacroService.State)) RaiseAccessory(); };
        Settings.PropertyChanged += OnSettingsChanged;
    }

    public void Start()
    {
        if (Settings.ShowNowPlaying) NowPlaying.Start();
        if (Settings.ShowCalendar) Calendar.Start();
        if (Settings.ShowClipboard) Clipboard.Start(_messages);
        if (Settings.ShowBattery) Battery.Start();
    }

    private void OnSettingsChanged(object? sender, PropertyChangedEventArgs e)
    {
        switch (e.PropertyName)
        {
            case nameof(AppSettings.ShowNowPlaying):
                if (Settings.ShowNowPlaying) NowPlaying.Start(); else NowPlaying.Stop();
                break;
            case nameof(AppSettings.ShowCalendar):
                if (Settings.ShowCalendar) Calendar.Start(); else Calendar.Stop();
                break;
            case nameof(AppSettings.ShowClipboard):
                if (Settings.ShowClipboard) Clipboard.Start(_messages); else Clipboard.Stop();
                break;
            case nameof(AppSettings.ShowBattery):
                if (Settings.ShowBattery) Battery.Start(); else Battery.Stop();
                break;
        }
        if (!IsTabVisible(CurrentTab)) CurrentTab = IslandTab.Home;
        RaiseAccessory();
    }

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

    public bool IsTabVisible(IslandTab tab) => tab switch
    {
        IslandTab.Home => true,
        IslandTab.Shelf => Settings.ShowShelf,
        IslandTab.Clipboard => Settings.ShowClipboard,
        IslandTab.Timer => Settings.ShowTimer,
        IslandTab.Macros => Settings.ShowMacros,
        _ => false,
    };

    public IslandAccessory Accessory
    {
        get
        {
            // Recording and playback always show: you need to know the keyboard is being watched.
            if (Macros.IsRecording) return IslandAccessory.Recording;
            if (Macros.IsPlaying) return IslandAccessory.Playing;
            if (_showCharging) return IslandAccessory.Charging;
            if (!Settings.LiveActivities) return IslandAccessory.None;
            if (Settings.ShowTimer && Timer.IsRunning) return IslandAccessory.Timer;
            if (Settings.ShowNowPlaying && NowPlaying.IsPlaying) return IslandAccessory.Music;
            return IslandAccessory.None;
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
        if (Settings.ShowCalendar) Calendar.RefreshIfStale();
        if (Settings.ShowBattery) Battery.Poll();
        Shelf.Prune();
    }

    public void OnCollapsed() => IsDropTargeted = false;
}
