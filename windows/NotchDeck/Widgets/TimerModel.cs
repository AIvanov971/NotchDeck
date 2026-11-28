using System;
using System.Globalization;
using System.Windows.Input;
using System.Windows.Threading;
using NotchDeck.Core;

namespace NotchDeck.Widgets;

/// <summary>One-click countdowns. The remaining time shows beside the closed island.</summary>
public sealed class TimerModel : ObservableObject
{
    private readonly DispatcherTimer _tick;
    private DateTime _end;
    private TimeSpan _total;

    public event Action? Finished;

    public TimerModel()
    {
        _tick = new DispatcherTimer(TimeSpan.FromMilliseconds(250), DispatcherPriority.Normal, (_, _) => Update(), Dispatcher.CurrentDispatcher);
        _tick.Stop();
        StartCommand = new RelayCommand(p =>
        {
            if (p is string s && double.TryParse(s, NumberStyles.Float, CultureInfo.InvariantCulture, out var minutes))
                Start(TimeSpan.FromMinutes(minutes));
        });
        CancelCommand = new RelayCommand(Cancel);
        AddMinuteCommand = new RelayCommand(() =>
        {
            if (!IsRunning) return;
            _end = _end.AddMinutes(1);
            _total += TimeSpan.FromMinutes(1);
            Update();
        });
    }

    private bool _isRunning;
    public bool IsRunning { get => _isRunning; private set => SetProperty(ref _isRunning, value); }

    private string _remainingText = "0:00";
    public string RemainingText { get => _remainingText; private set => SetProperty(ref _remainingText, value); }

    private double _progress;
    /// <summary>Fraction of the countdown that has elapsed, 0–1.</summary>
    public double Progress { get => _progress; private set => SetProperty(ref _progress, value); }

    public ICommand StartCommand { get; }
    public ICommand CancelCommand { get; }
    public ICommand AddMinuteCommand { get; }

    public void Start(TimeSpan duration)
    {
        if (duration <= TimeSpan.Zero) return;
        _total = duration;
        _end = DateTime.Now + duration;
        IsRunning = true;
        _tick.Start();
        Update();
    }

    public void Cancel()
    {
        _tick.Stop();
        IsRunning = false;
        Progress = 0;
        RemainingText = "0:00";
    }

    private void Update()
    {
        var remaining = _end - DateTime.Now;
        if (remaining <= TimeSpan.Zero)
        {
            Cancel();
            Finished?.Invoke();
            return;
        }
        // Round up so "0:00" only shows at the very end.
        var shown = TimeSpan.FromSeconds(Math.Ceiling(remaining.TotalSeconds));
        RemainingText = shown.TotalHours >= 1 ? shown.ToString(@"h\:mm\:ss") : shown.ToString(@"m\:ss");
        Progress = 1 - remaining.TotalSeconds / _total.TotalSeconds;
    }
}
