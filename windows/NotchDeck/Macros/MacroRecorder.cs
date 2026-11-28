using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using NotchDeck.Interop;

namespace NotchDeck.Macros;

/// <summary>
/// Records global keyboard and mouse input into macro steps.
/// Ignores injected input (so playback is never re-recorded), clicks on the island
/// itself, and the stop shortcut.
/// </summary>
public sealed class MacroRecorder
{
    private readonly object _lock = new();
    private readonly List<MacroStep> _steps = new();
    private readonly HashSet<uint> _downKeys = new();
    private readonly HashSet<PointerButton> _downButtons = new();
    private readonly Stopwatch _clock = new();
    private LowLevelInputHook? _hook;
    private long _lastEventMs;
    private long _lastMoveMs;
    private int _lastMoveX = int.MinValue, _lastMoveY = int.MinValue;

    /// <summary>Mouse-move samples closer together than this are dropped.</summary>
    private const int MoveIntervalMs = 15;
    /// <summary>The wait before the first recorded step is capped to this.</summary>
    private const int MaxLeadInMs = 500;

    public bool RecordMouseMoves { get; set; } = true;

    /// <summary>Pressing this while recording stops it; the keys are not recorded.</summary>
    public Hotkey StopHotkey { get; set; }

    /// <summary>Points (physical pixels) to ignore, e.g. the island. Called on the hook thread.</summary>
    public Func<int, int, bool>? IgnorePoint { get; set; }

    /// <summary>Raised on the hook thread when the stop shortcut is pressed.</summary>
    public event Action? StopRequested;

    public bool IsRecording => _hook is not null;
    public TimeSpan Elapsed => _clock.Elapsed;

    public int EventCount
    {
        get { lock (_lock) return _steps.Count; }
    }

    public void Start()
    {
        if (_hook is not null) return;
        lock (_lock)
        {
            _steps.Clear();
            _downKeys.Clear();
            _downButtons.Clear();
            _lastEventMs = 0;
            _lastMoveMs = 0;
            _lastMoveX = _lastMoveY = int.MinValue;
        }
        _clock.Restart();
        _hook = new LowLevelInputHook { KeyboardHandler = OnKey, MouseHandler = OnMouse };
        _hook.Start();
    }

    /// <summary>Stops recording and returns the cleaned-up steps.</summary>
    public List<MacroStep> Stop()
    {
        _hook?.Dispose();
        _hook = null;
        _clock.Stop();
        lock (_lock)
        {
            CleanUp();
            return new List<MacroStep>(_steps);
        }
    }

    private bool OnKey(KeyHookEvent e)
    {
        if (e.Injected) return false;

        if (e.Down && StopHotkey.Vk != 0 && e.Vk == StopHotkey.Vk && StopHotkey.ModifiersHeld())
        {
            StopRequested?.Invoke();
            return true; // swallow it so the focused app doesn't see the shortcut
        }

        lock (_lock)
        {
            if (e.Down)
            {
                _downKeys.Add(e.Vk);
            }
            else if (!_downKeys.Remove(e.Vk))
            {
                // A key-up without a recorded key-down, e.g. releasing the start shortcut.
                return false;
            }
            Add(new KeyStep { Vk = (ushort)e.Vk, Scan = (ushort)e.Scan, Extended = e.Extended, Down = e.Down });
        }
        return false;
    }

    private void OnMouse(MouseHookEvent e)
    {
        if (e.Injected) return;
        if (IgnorePoint?.Invoke(e.X, e.Y) == true) return;

        lock (_lock)
        {
            switch (e.Kind)
            {
                case MouseHookKind.Move:
                    if (!RecordMouseMoves) return;
                    long now = _clock.ElapsedMilliseconds;
                    if (now - _lastMoveMs < MoveIntervalMs) return;
                    if (Math.Abs(e.X - _lastMoveX) < 2 && Math.Abs(e.Y - _lastMoveY) < 2) return;
                    _lastMoveMs = now;
                    _lastMoveX = e.X;
                    _lastMoveY = e.Y;
                    Add(new MouseMoveStep { X = e.X, Y = e.Y });
                    break;

                case MouseHookKind.ButtonDown:
                    _downButtons.Add(e.Button);
                    Add(new MouseButtonStep { Button = e.Button, Down = true, X = e.X, Y = e.Y });
                    break;

                case MouseHookKind.ButtonUp:
                    if (!_downButtons.Remove(e.Button)) return;
                    Add(new MouseButtonStep { Button = e.Button, Down = false, X = e.X, Y = e.Y });
                    break;

                case MouseHookKind.Wheel:
                case MouseHookKind.HorizontalWheel:
                    Add(new MouseWheelStep
                    {
                        Delta = e.WheelDelta,
                        Horizontal = e.Kind == MouseHookKind.HorizontalWheel,
                        X = e.X,
                        Y = e.Y,
                    });
                    break;
            }
        }
    }

    private void Add(MacroStep step)
    {
        long now = _clock.ElapsedMilliseconds;
        int delay = (int)(now - _lastEventMs);
        step.DelayMs = _steps.Count == 0 ? Math.Min(delay, MaxLeadInMs) : delay;
        _lastEventMs = now;
        _steps.Add(step);
    }

    /// <summary>Removes the pointer's trip to the stop button and balances every press with a release.</summary>
    private void CleanUp()
    {
        // 1. Moves after the last real action are just the trip to the island or the shortcut.
        while (_steps.Count > 0 && _steps[^1] is MouseMoveStep)
            _steps.RemoveAt(_steps.Count - 1);

        // 2. Modifiers of the stop shortcut that are still held were pressed to stop, not as part of the macro.
        var stopModifiers = new HashSet<uint>();
        if (StopHotkey.HasCtrl) stopModifiers.UnionWith(new uint[] { Native.VK_CONTROL, Native.VK_LCONTROL, Native.VK_RCONTROL });
        if (StopHotkey.HasAlt) stopModifiers.UnionWith(new uint[] { Native.VK_MENU, Native.VK_LMENU, Native.VK_RMENU });
        if (StopHotkey.HasShift) stopModifiers.UnionWith(new uint[] { Native.VK_SHIFT, Native.VK_LSHIFT, Native.VK_RSHIFT });
        if (StopHotkey.HasWin) stopModifiers.UnionWith(new uint[] { Native.VK_LWIN, Native.VK_RWIN });

        foreach (var vk in _downKeys.ToList())
        {
            if (stopModifiers.Contains(vk))
            {
                int lastUp = _steps.FindLastIndex(s => s is KeyStep k && k.Vk == vk && !k.Down);
                for (int i = _steps.Count - 1; i > lastUp; i--)
                {
                    if (_steps[i] is KeyStep k && k.Vk == vk && k.Down)
                    {
                        // Keep the timeline intact: hand the removed delay to the next step.
                        if (i + 1 < _steps.Count) _steps[i + 1].DelayMs += _steps[i].DelayMs;
                        _steps.RemoveAt(i);
                    }
                }
            }
            else
            {
                _steps.Add(new KeyStep { Vk = (ushort)vk, Down = false });
            }
        }
        _downKeys.Clear();

        // 3. Never leave a mouse button held after playback.
        foreach (var button in _downButtons)
        {
            var last = _steps.OfType<MouseButtonStep>().LastOrDefault();
            _steps.Add(new MouseButtonStep { Button = button, Down = false, X = last?.X ?? 0, Y = last?.Y ?? 0 });
        }
        _downButtons.Clear();
    }
}
