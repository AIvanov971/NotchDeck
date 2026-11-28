using System;
using System.Windows.Threading;
using NotchDeck.Core;
using NotchDeck.Interop;

namespace NotchDeck.Widgets;

/// <summary>Battery level and charging state, polled every 20 seconds.</summary>
public sealed class BatteryMonitor : ObservableObject
{
    private readonly DispatcherTimer _timer;
    private bool _wasOnAc;
    private bool _primed;

    /// <summary>Raised when a charger is plugged in, with the current percentage.</summary>
    public event Action<int>? PowerConnected;

    public BatteryMonitor()
    {
        _timer = new DispatcherTimer(TimeSpan.FromSeconds(20), DispatcherPriority.Background, (_, _) => Poll(), Dispatcher.CurrentDispatcher);
        _timer.Stop();
    }

    private bool _hasBattery;
    public bool HasBattery { get => _hasBattery; private set => SetProperty(ref _hasBattery, value); }

    private int _percent;
    public int Percent
    {
        get => _percent;
        private set { if (SetProperty(ref _percent, value)) OnPropertyChanged(nameof(Fraction)); }
    }

    public double Fraction => Percent / 100.0;

    private bool _isCharging;
    public bool IsCharging { get => _isCharging; private set => SetProperty(ref _isCharging, value); }

    public void Start()
    {
        Poll();
        _timer.Start();
    }

    public void Stop() => _timer.Stop();

    /// <summary>Call on WM_POWERBROADCAST / resume for an immediate update.</summary>
    public void Poll()
    {
        if (!Native.GetSystemPowerStatus(out var s)) return;
        // 128 = no system battery, 255 = unknown.
        HasBattery = s.BatteryFlag != 128 && s.BatteryFlag != 255 && s.BatteryLifePercent <= 100;
        Percent = s.BatteryLifePercent <= 100 ? s.BatteryLifePercent : 0;
        bool onAc = s.ACLineStatus == 1;
        IsCharging = HasBattery && onAc && Percent < 100;

        if (_primed && onAc && !_wasOnAc && HasBattery) PowerConnected?.Invoke(Percent);
        _wasOnAc = onAc;
        _primed = true;
    }
}
