using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Linq;

namespace NotchDeck.Core;

/// <summary>
/// Runs the island's modules: creates and starts the enabled ones, stops the ones
/// turned off, and answers "which tabs / cards / badges / live activity now?".
/// The on/off state lives in <c>modules.&lt;id&gt;.enabled</c>, the same paths
/// AppSettings uses for its Show… switches. Mirrors ModuleHost.swift.
/// </summary>
public sealed class ModuleHost : INotifyPropertyChanged
{
    private readonly IReadOnlyList<ModuleRegistration> _registrations;
    private readonly SettingsStore _store;
    private readonly Dictionary<string, INotchModule> _running = new();
    private bool _started;

    public ModuleHost(IReadOnlyList<ModuleRegistration> registrations, SettingsStore store)
    {
        _registrations = registrations;
        _store = store;
    }

    public event PropertyChangedEventHandler? PropertyChanged;

    /// <summary>Set by the window owner before <see cref="Start"/>.</summary>
    public Action RequestExpand { get; set; } = () => { };

    public bool IsEnabled(string id) =>
        Registration(id) is { } r && _store.Get(SettingsKeys.ModuleEnabled(id), r.Descriptor.DefaultEnabled);

    /// <summary>Turns a module on or off, saves it, and starts or stops it if the host runs.</summary>
    public void SetEnabled(string id, bool on)
    {
        if (Registration(id) is not { } registration) return;
        _store.Set(SettingsKeys.ModuleEnabled(id), on);
        if (!_started) return;
        if (on) Launch(registration); else ShutDown(id);
        Changed();
    }

    public void Start()
    {
        if (_started) return;
        _started = true;
        foreach (var r in _registrations)
            if (IsEnabled(r.Descriptor.Id)) Launch(r);
        Changed();
    }

    public void Stop()
    {
        foreach (var r in _registrations.Reverse()) ShutDown(r.Descriptor.Id);
        _started = false;
        Changed();
    }

    public INotchModule? Module(string id) => _running.GetValueOrDefault(id);

    public IReadOnlyCollection<string> Running => _running.Keys;

    public IReadOnlyList<string> VisibleTabs => RunningWith(ModulePlacement.Tab);
    public IReadOnlyList<string> HomeCards => RunningWith(ModulePlacement.HomeCard);
    public IReadOnlyList<string> HeaderBadges => RunningWith(ModulePlacement.HeaderBadge);

    /// <summary>
    /// The running modules' live activity with the highest priority; on a tie, the
    /// module that comes first in display order wins.
    /// </summary>
    public LiveActivity? CurrentActivity
    {
        get
        {
            LiveActivity? best = null;
            foreach (var r in _registrations)
            {
                if (!_running.TryGetValue(r.Descriptor.Id, out var module) || module.CurrentActivity is not { } a) continue;
                if (best is null || a.Priority > best.Priority) best = a;
            }
            return best;
        }
    }

    private ModuleRegistration? Registration(string id) =>
        _registrations.FirstOrDefault(r => r.Descriptor.Id == id);

    private IReadOnlyList<string> RunningWith(ModulePlacement placement) =>
        _registrations
            .Where(r => r.Descriptor.Placements.HasFlag(placement) && _running.ContainsKey(r.Descriptor.Id))
            .Select(r => r.Descriptor.Id)
            .ToList();

    private void Launch(ModuleRegistration r)
    {
        var id = r.Descriptor.Id;
        if (_running.ContainsKey(id) || r.IsAvailable?.Invoke() == false) return;
        var module = r.Create(new ModuleContext(new ModuleSettings(id, _store), () => RequestExpand()));
        _running[id] = module;
        module.ActivityChanged += OnActivityChanged;
        module.Start();
    }

    private void ShutDown(string id)
    {
        if (!_running.Remove(id, out var module)) return;
        module.ActivityChanged -= OnActivityChanged;
        module.Stop();
    }

    private void OnActivityChanged(object? sender, EventArgs e) =>
        PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(nameof(CurrentActivity)));

    private void Changed()
    {
        foreach (var name in new[] { nameof(Running), nameof(VisibleTabs), nameof(HomeCards), nameof(HeaderBadges), nameof(CurrentActivity) })
            PropertyChanged?.Invoke(this, new PropertyChangedEventArgs(name));
    }
}
