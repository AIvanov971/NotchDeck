using System;

namespace NotchDeck.Core;

/// <summary>
/// Content a module shows beside the island while it's closed. The host shows the one
/// with the highest priority. <paramref name="Leading"/>/<paramref name="Trailing"/> are
/// WPF elements in the app; they're plain objects here so this library has no WPF.
/// </summary>
public sealed record LiveActivity(string ModuleId, int Priority, double SideWidth, object? Leading, object? Trailing);

/// <summary>Settings that belong to one module, stored under <c>modules.&lt;id&gt;.&lt;name&gt;</c>.</summary>
public sealed class ModuleSettings
{
    private readonly SettingsStore _store;

    public ModuleSettings(string moduleId, SettingsStore store)
    {
        ModuleId = moduleId;
        _store = store;
    }

    public string ModuleId { get; }

    public string Key(string name) => SettingsKeys.Module(ModuleId, name);
    public T Get<T>(string name, T fallback) => _store.Get(Key(name), fallback);
    public void Set<T>(string name, T value) => _store.Set(Key(name), value);
}

/// <summary>Everything a module gets from the host when it's created.</summary>
public sealed record ModuleContext(ModuleSettings Settings, Action RequestExpand);

/// <summary>
/// A feature of the island (Now Playing, Shelf, Timer, …). The host creates it only
/// while it's enabled, calls <see cref="Start"/>/<see cref="Stop"/>, and asks it for views
/// by placement. The view methods return WPF elements in the app (null = none).
/// </summary>
public interface INotchModule
{
    void Start();
    void Stop();

    LiveActivity? CurrentActivity => null;
    /// <summary>Raise when <see cref="CurrentActivity"/> changes.</summary>
    event EventHandler? ActivityChanged { add { } remove { } }

    object? CreateTabView() => null;
    object? CreateHomeCard() => null;
    object? CreateHeaderBadge() => null;
    object? CreateSettingsView() => null;
}

/// <summary>How the host knows a module before creating it.</summary>
public sealed record ModuleRegistration(
    ModuleDescriptor Descriptor,
    Func<ModuleContext, INotchModule> Create,
    Func<bool>? IsAvailable = null);
