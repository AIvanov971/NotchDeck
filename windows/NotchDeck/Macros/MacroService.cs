using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Linq;
using System.Text.Json;
using System.Threading;
using System.Windows.Input;
using System.Windows.Threading;
using NotchDeck.Core;
using NotchDeck.Interop;

namespace NotchDeck.Macros;

public enum MacroState { Idle, Recording, Playing }

/// <summary>
/// Owns the macro library and coordinates recording, playback and global shortcuts.
/// Everything public is used from the UI thread.
/// </summary>
public sealed class MacroService : ObservableObject, IDisposable
{
    private static readonly Hotkey DefaultRecordHotkey = new(Native.MOD_CONTROL | Native.MOD_ALT, 'R');

    private readonly MacroStore _store = new();
    private readonly MacroRecorder _recorder = new();
    private readonly MacroPlayer _player = new();
    private readonly GlobalHotkeys _hotkeys;
    private readonly Dispatcher _ui;
    private readonly DispatcherTimer _tick;
    private readonly List<int> _hotkeyIds = new();
    private CancellationTokenSource? _playCts;
    private LowLevelInputHook? _abortHook;

    public ObservableCollection<Macro> Macros { get; } = new();

    /// <summary>Raised just before recording starts (the island closes itself).</summary>
    public event Action? RecordingStarting;

    /// <summary>Raised for things worth a tray notification: (title, message).</summary>
    public event Action<string, string>? Notify;

    public MacroService(GlobalHotkeys hotkeys, Dispatcher ui)
    {
        _hotkeys = hotkeys;
        _ui = ui;
        _tick = new DispatcherTimer(TimeSpan.FromMilliseconds(200), DispatcherPriority.Background, (_, _) => OnTick(), ui);
        _tick.Stop();

        foreach (var m in _store.LoadAll()) Macros.Add(m);
        LastMacro = Macros.FirstOrDefault();

        _recorder.StopRequested += () => _ui.BeginInvoke(() => StopRecording());

        ToggleRecordCommand = new RelayCommand(ToggleRecording);
        PlayCommand = new RelayCommand(p => { if (p is Macro m) Play(m); });
        StopPlaybackCommand = new RelayCommand(StopPlayback);
        DeleteCommand = new RelayCommand(p => { if (p is Macro m) Delete(m); });

        AppSettings.Current.PropertyChanged += OnSettingsChanged;
        RegisterHotkeys();
    }

    // MARK: State for the UI

    private MacroState _state;
    public MacroState State
    {
        get => _state;
        private set
        {
            if (!SetProperty(ref _state, value)) return;
            OnPropertyChanged(nameof(IsIdle));
            OnPropertyChanged(nameof(IsRecording));
            OnPropertyChanged(nameof(IsPlaying));
            CommandManager.InvalidateRequerySuggested();
        }
    }

    public bool IsIdle => State == MacroState.Idle;
    public bool IsRecording => State == MacroState.Recording;
    public bool IsPlaying => State == MacroState.Playing;

    private string _statusText = "";
    public string StatusText { get => _statusText; private set => SetProperty(ref _statusText, value); }

    private string _elapsedText = "0:00";
    public string ElapsedText { get => _elapsedText; private set => SetProperty(ref _elapsedText, value); }

    private int _recordedEvents;
    public int RecordedEvents { get => _recordedEvents; private set => SetProperty(ref _recordedEvents, value); }

    private double _playbackProgress;
    public double PlaybackProgress { get => _playbackProgress; private set => SetProperty(ref _playbackProgress, value); }

    private string _playbackText = "";
    public string PlaybackText { get => _playbackText; private set => SetProperty(ref _playbackText, value); }

    private Macro? _playingMacro;
    public Macro? PlayingMacro { get => _playingMacro; private set => SetProperty(ref _playingMacro, value); }

    private Macro? _lastMacro;
    public Macro? LastMacro { get => _lastMacro; private set => SetProperty(ref _lastMacro, value); }

    private string _hotkeyProblems = "";
    /// <summary>Shortcuts that couldn't be registered, one per line (empty if all is well).</summary>
    public string HotkeyProblems { get => _hotkeyProblems; private set => SetProperty(ref _hotkeyProblems, value); }

    public string RecordHotkeyText => ParsedRecordHotkey().ToString();

    public ICommand ToggleRecordCommand { get; }
    public ICommand PlayCommand { get; }
    public ICommand StopPlaybackCommand { get; }
    public ICommand DeleteCommand { get; }

    /// <summary>Screen area (physical pixels) whose clicks must not be recorded. Set by the island.</summary>
    public Func<int, int, bool>? IgnorePoint
    {
        get => _recorder.IgnorePoint;
        set => _recorder.IgnorePoint = value;
    }

    // MARK: Recording

    public void ToggleRecording()
    {
        if (IsRecording) StopRecording();
        else if (IsIdle) StartRecording();
    }

    public void StartRecording()
    {
        if (!IsIdle) return;
        RecordingStarting?.Invoke();
        _recorder.RecordMouseMoves = AppSettings.Current.RecordMouseMoves;
        _recorder.StopHotkey = ParsedRecordHotkey();
        _recorder.Start();
        State = MacroState.Recording;
        StatusText = $"Recording… press {RecordHotkeyText} to stop";
        ElapsedText = "0:00";
        RecordedEvents = 0;
        _tick.Start();
    }

    public Macro? StopRecording()
    {
        if (!IsRecording) return null;
        var steps = _recorder.Stop();
        _tick.Stop();
        State = MacroState.Idle;

        if (steps.Count == 0)
        {
            StatusText = "Nothing was recorded.";
            return null;
        }

        var macro = new Macro
        {
            Name = $"Recording {DateTime.Now:MMM d, HH:mm}",
            Steps = new ObservableCollection<MacroStep>(steps),
        };
        Add(macro);
        StatusText = $"Saved “{macro.Name}” ({macro.Summary}).";
        return macro;
    }

    // MARK: Playback

    public async void Play(Macro macro)
    {
        if (!IsIdle) return;
        State = MacroState.Playing;
        PlayingMacro = macro;
        LastMacro = macro;
        PlaybackProgress = 0;
        PlaybackText = "Starting…";
        StatusText = $"Playing “{macro.Name}”. Press Esc to stop.";

        var cts = new CancellationTokenSource();
        _playCts = cts;

        // Physical Esc aborts playback. Injected keys from the player are ignored.
        _abortHook = new LowLevelInputHook(keyboard: true, mouse: false)
        {
            KeyboardHandler = e =>
            {
                if (e.Injected || !e.Down || e.Vk != Native.VK_ESCAPE) return false;
                cts.Cancel();
                return true;
            },
        };
        _abortHook.Start();

        _player.Progress = (done, total, loop) => _ui.BeginInvoke(() =>
        {
            PlaybackProgress = total == 0 ? 1 : (double)done / total;
            PlaybackText = macro.LoopUntilStopped || macro.RepeatCount > 1
                ? $"Step {done} of {total} · run {loop}"
                : $"Step {done} of {total}";
        });

        try
        {
            await _player.PlayAsync(macro, cts.Token);
            StatusText = $"Finished “{macro.Name}”.";
        }
        catch (OperationCanceledException)
        {
            StatusText = $"Stopped “{macro.Name}”.";
        }
        catch (Exception ex)
        {
            Log.Error(ex);
            StatusText = $"“{macro.Name}” failed: {ex.Message}";
            Notify?.Invoke("Macro failed", ex.Message);
        }
        finally
        {
            _abortHook?.Dispose();
            _abortHook = null;
            _playCts = null;
            cts.Dispose();
            PlayingMacro = null;
            State = MacroState.Idle;
        }
    }

    public void StopPlayback()
    {
        try { _playCts?.Cancel(); }
        catch (ObjectDisposedException) { }
    }

    private void PlayLastOrStop()
    {
        if (IsPlaying) { StopPlayback(); return; }
        var macro = LastMacro ?? Macros.FirstOrDefault();
        if (macro is not null) Play(macro);
    }

    // MARK: Library

    public void Add(Macro macro)
    {
        Macros.Insert(0, macro);
        LastMacro = macro;
        _store.Save(macro);
        if (macro.Hotkey is not null) RegisterHotkeys();
    }

    public void Save(Macro macro)
    {
        _store.Save(macro);
        RegisterHotkeys();
    }

    public void Delete(Macro macro)
    {
        if (PlayingMacro == macro) StopPlayback();
        Macros.Remove(macro);
        _store.Delete(macro);
        if (LastMacro == macro) LastMacro = Macros.FirstOrDefault();
        RegisterHotkeys();
    }

    public Macro Duplicate(Macro macro)
    {
        var copy = JsonSerializer.Deserialize<Macro>(JsonSerializer.Serialize(macro, MacroStore.Json), MacroStore.Json)!;
        copy.Id = Guid.NewGuid().ToString("N");
        copy.Name = macro.Name + " copy";
        copy.Hotkey = null;
        copy.CreatedAt = DateTimeOffset.Now;
        Add(copy);
        return copy;
    }

    // MARK: Hotkeys

    private Hotkey ParsedRecordHotkey() =>
        Hotkey.TryParse(AppSettings.Current.RecordHotkey, out var hk) ? hk : DefaultRecordHotkey;

    private void OnSettingsChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName is nameof(AppSettings.RecordHotkey) or nameof(AppSettings.PlayLastHotkey))
        {
            RegisterHotkeys();
            OnPropertyChanged(nameof(RecordHotkeyText));
        }
    }

    /// <summary>(Re)registers the record, play-last and per-macro shortcuts.</summary>
    public void RegisterHotkeys()
    {
        foreach (var id in _hotkeyIds) _hotkeys.Unregister(id);
        _hotkeyIds.Clear();
        var problems = new List<string>();

        void Register(string? text, Action action, string label)
        {
            if (string.IsNullOrWhiteSpace(text)) return;
            if (!Hotkey.TryParse(text, out var hk))
            {
                problems.Add($"“{text}” ({label}) isn't a valid shortcut.");
                return;
            }
            var id = _hotkeys.Register(hk, action);
            if (id is null) problems.Add($"{hk} ({label}) is already used by another app.");
            else _hotkeyIds.Add(id.Value);
        }

        Register(AppSettings.Current.RecordHotkey, ToggleRecording, "record");
        Register(AppSettings.Current.PlayLastHotkey, PlayLastOrStop, "play last");
        foreach (var macro in Macros)
        {
            var m = macro;
            Register(m.Hotkey, () => Play(m), m.Name);
        }

        HotkeyProblems = string.Join(Environment.NewLine, problems);
    }

    private void OnTick()
    {
        var t = _recorder.Elapsed;
        ElapsedText = $"{(int)t.TotalMinutes}:{t.Seconds:00}";
        RecordedEvents = _recorder.EventCount;
    }

    public void Dispose()
    {
        if (IsRecording) _recorder.Stop();
        StopPlayback();
        _abortHook?.Dispose();
        AppSettings.Current.PropertyChanged -= OnSettingsChanged;
    }
}
