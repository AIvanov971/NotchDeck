using System;
using System.ComponentModel;
using NotchDeck.Core;
using NotchDeck.Interop;
using NotchDeck.Macros;

namespace NotchDeck.Widgets;

// The Windows widgets as modules (see ModuleCatalog). Each adapter starts and stops its
// model exactly as the island did before, and reports a live activity where it has one.
// The views are still the island's XAML pages, so the Create*View methods stay null.

/// <summary>Raises ActivityChanged when one of the model's properties changes.</summary>
public abstract class ActivityModule : INotchModule
{
    public event EventHandler? ActivityChanged;
    public abstract void Start();
    public abstract void Stop();
    public virtual LiveActivity? CurrentActivity => null;

    protected void Watch(INotifyPropertyChanged model, string property) =>
        model.PropertyChanged += (_, e) => { if (e.PropertyName == property) ActivityChanged?.Invoke(this, EventArgs.Empty); };
}

/// <summary>Home card; artwork + waveform beside the island while music plays.</summary>
public sealed class NowPlayingModule : ActivityModule
{
    /// <summary>Below the timer (the timer wins when both are active), as on macOS.</summary>
    public const int LivePriority = 10;
    private readonly NowPlayingModel _model;

    public NowPlayingModule(NowPlayingModel model)
    {
        _model = model;
        Watch(model, nameof(NowPlayingModel.IsPlaying));
    }

    public override void Start() => _model.Start();
    public override void Stop() => _model.Stop();
    public override LiveActivity? CurrentActivity =>
        _model.IsPlaying ? new LiveActivity(ModuleIds.NowPlaying, LivePriority, 50, null, null) : null;
}

/// <summary>Countdown beside the island while the timer runs.</summary>
public sealed class TimerModule : ActivityModule
{
    public const int LivePriority = 20;
    private readonly TimerModel _model;

    public TimerModule(TimerModel model)
    {
        _model = model;
        Watch(model, nameof(TimerModel.IsRunning));
    }

    public override void Start() { }
    public override void Stop() { }
    public override LiveActivity? CurrentActivity =>
        _model.IsRunning ? new LiveActivity(ModuleIds.Timer, LivePriority, 50, null, null) : null;
}

/// <summary>Home card; refreshes the iCal feeds while enabled.</summary>
public sealed class CalendarModule : INotchModule
{
    private readonly CalendarModel _model;
    public CalendarModule(CalendarModel model) => _model = model;
    public void Start() => _model.Start();
    public void Stop() => _model.Stop();
    public void RefreshIfStale() => _model.RefreshIfStale();
}

/// <summary>Clipboard tab; listens to the clipboard only while enabled.</summary>
public sealed class ClipboardModule : INotchModule
{
    private readonly ClipboardMonitor _model;
    private readonly MessageWindow _messages;

    public ClipboardModule(ClipboardMonitor model, MessageWindow messages)
    {
        _model = model;
        _messages = messages;
    }

    public void Start() => _model.Start(_messages);
    public void Stop() => _model.Stop();
}

/// <summary>Battery badge in the header; polls the battery while enabled.</summary>
public sealed class BatteryModule : INotchModule
{
    private readonly BatteryMonitor _model;
    public BatteryModule(BatteryMonitor model) => _model = model;
    public void Start() => _model.Start();
    public void Stop() => _model.Stop();
    public void Poll() => _model.Poll();
}

/// <summary>File shelf tab. Nothing runs in the background.</summary>
public sealed class ShelfModule : INotchModule
{
    public void Start() { }
    public void Stop() { }
}

/// <summary>
/// Macros tab. The macro service keeps running while the tab is off (its shortcuts are
/// set up at launch), exactly as before; recording and playback are shown by the island.
/// </summary>
public sealed class MacrosModule : INotchModule
{
    public MacrosModule(MacroService service) => Service = service;
    public MacroService Service { get; }
    public void Start() { }
    public void Stop() { }
}
