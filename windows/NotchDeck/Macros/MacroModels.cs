using System;
using System.Collections.ObjectModel;
using System.Collections.Specialized;
using System.Linq;
using System.Text.Json.Serialization;
using NotchDeck.Core;
using NotchDeck.Interop;

namespace NotchDeck.Macros;

/// <summary>
/// One action in a macro. Every step waits <see cref="DelayMs"/> before it runs.
/// Raw input steps (key, move, mouse, wheel) come from the recorder; the semantic steps
/// (text, hotkey, launch, wait) are what people, and later AI, write by hand.
/// </summary>
[JsonPolymorphic(TypeDiscriminatorPropertyName = "type")]
[JsonDerivedType(typeof(KeyStep), "key")]
[JsonDerivedType(typeof(MouseMoveStep), "move")]
[JsonDerivedType(typeof(MouseButtonStep), "mouse")]
[JsonDerivedType(typeof(MouseWheelStep), "wheel")]
[JsonDerivedType(typeof(TextStep), "text")]
[JsonDerivedType(typeof(HotkeyStep), "hotkey")]
[JsonDerivedType(typeof(LaunchStep), "launch")]
[JsonDerivedType(typeof(WaitStep), "wait")]
public abstract class MacroStep
{
    public int DelayMs { get; set; }

    [JsonIgnore] public abstract string Kind { get; }
    [JsonIgnore] public abstract string Description { get; }
}

public sealed class KeyStep : MacroStep
{
    public ushort Vk { get; set; }
    public ushort Scan { get; set; }
    public bool Extended { get; set; }
    public bool Down { get; set; }

    public override string Kind => "Key";
    public override string Description => $"{Hotkey.KeyName(Vk)} {(Down ? "down" : "up")}";
}

public sealed class MouseMoveStep : MacroStep
{
    public int X { get; set; }
    public int Y { get; set; }

    public override string Kind => "Move";
    public override string Description => $"to {X}, {Y}";
}

public sealed class MouseButtonStep : MacroStep
{
    [JsonConverter(typeof(JsonStringEnumConverter<PointerButton>))]
    public PointerButton Button { get; set; }
    public bool Down { get; set; }
    public int X { get; set; }
    public int Y { get; set; }

    public override string Kind => "Mouse";
    public override string Description => $"{Button} {(Down ? "down" : "up")} at {X}, {Y}";
}

public sealed class MouseWheelStep : MacroStep
{
    public int Delta { get; set; }
    public bool Horizontal { get; set; }
    public int X { get; set; }
    public int Y { get; set; }

    public override string Kind => "Wheel";
    public override string Description
    {
        get
        {
            string dir = Horizontal ? (Delta > 0 ? "right" : "left") : (Delta > 0 ? "up" : "down");
            return $"{dir} {Math.Abs(Delta) / 120.0:0.#} notch(es) at {X}, {Y}";
        }
    }
}

/// <summary>Types text as Unicode characters, independent of keyboard layout.</summary>
public sealed class TextStep : MacroStep
{
    public string Text { get; set; } = "";

    public override string Kind => "Type";
    public override string Description => Text.Length > 60 ? $"\"{Text[..60]}…\"" : $"\"{Text}\"";
}

/// <summary>Presses a shortcut such as "Ctrl+Shift+T".</summary>
public sealed class HotkeyStep : MacroStep
{
    public string Keys { get; set; } = "";

    public override string Kind => "Shortcut";
    public override string Description => Keys;
}

/// <summary>Opens a program, file, folder or URL.</summary>
public sealed class LaunchStep : MacroStep
{
    public string Target { get; set; } = "";
    public string? Arguments { get; set; }

    public override string Kind => "Launch";
    public override string Description => string.IsNullOrEmpty(Arguments) ? Target : $"{Target} {Arguments}";
}

/// <summary>Does nothing; only its delay matters.</summary>
public sealed class WaitStep : MacroStep
{
    public override string Kind => "Wait";
    public override string Description => $"{DelayMs} ms";
}

public sealed class Macro : ObservableObject
{
    public string Id { get; set; } = Guid.NewGuid().ToString("N");

    private string _name = "New macro";
    public string Name { get => _name; set => SetProperty(ref _name, string.IsNullOrWhiteSpace(value) ? "Untitled macro" : value); }

    private string? _hotkey;
    /// <summary>Optional global shortcut that plays this macro, e.g. "Ctrl+Alt+1".</summary>
    public string? Hotkey { get => _hotkey; set => SetProperty(ref _hotkey, string.IsNullOrWhiteSpace(value) ? null : value.Trim()); }

    private double _speed = 1.0;
    public double Speed
    {
        get => _speed;
        set { if (SetProperty(ref _speed, Math.Clamp(value, 0.1, 10))) NotifyStepsChanged(); }
    }

    private int _repeatCount = 1;
    public int RepeatCount { get => _repeatCount; set => SetProperty(ref _repeatCount, Math.Clamp(value, 1, 10_000)); }

    private bool _loopUntilStopped;
    public bool LoopUntilStopped { get => _loopUntilStopped; set => SetProperty(ref _loopUntilStopped, value); }

    public DateTimeOffset CreatedAt { get; set; } = DateTimeOffset.Now;

    private ObservableCollection<MacroStep> _steps = new();
    public ObservableCollection<MacroStep> Steps
    {
        get => _steps;
        set
        {
            _steps.CollectionChanged -= OnStepsChanged;
            _steps = value ?? new ObservableCollection<MacroStep>();
            _steps.CollectionChanged += OnStepsChanged;
            OnPropertyChanged();
            NotifyStepsChanged();
        }
    }

    public Macro()
    {
        _steps.CollectionChanged += OnStepsChanged;
    }

    private void OnStepsChanged(object? sender, NotifyCollectionChangedEventArgs e) => NotifyStepsChanged();

    /// <summary>Call after editing a step's delay so the summary refreshes.</summary>
    public void NotifyStepsChanged()
    {
        OnPropertyChanged(nameof(Duration));
        OnPropertyChanged(nameof(Summary));
    }

    [JsonIgnore]
    public TimeSpan Duration => TimeSpan.FromMilliseconds(Steps.Sum(s => (double)Math.Max(0, s.DelayMs)) / Speed);

    [JsonIgnore]
    public string Summary
    {
        get
        {
            var d = Duration;
            string time = d.TotalMinutes >= 1 ? $"{(int)d.TotalMinutes}m {d.Seconds}s" : $"{d.TotalSeconds:0.0}s";
            return $"{Steps.Count} steps · {time}";
        }
    }
}
