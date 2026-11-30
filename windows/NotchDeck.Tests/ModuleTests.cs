using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using NotchDeck.Core;
using Xunit;

namespace NotchDeck.Tests;

public class ModuleCatalogTests
{
    private sealed record SharedModule(string Id, string[] Placements, string[] Platforms, Dictionary<string, string> LegacyEnabledKey);
    private sealed record SharedFile(SharedModule[] Modules);

    private static SharedModule[] Shared() =>
        JsonSerializer.Deserialize<SharedFile>(File.ReadAllText(Path.Combine(AppContext.BaseDirectory, "modules.json")),
            new JsonSerializerOptions { PropertyNameCaseInsensitive = true })!.Modules;

    [Fact]
    public void MatchesSharedModulesJson()
    {
        var windows = Shared().Where(m => m.Platforms.Contains("windows")).ToArray();
        Assert.Equal(windows.Select(m => m.Id), ModuleCatalog.All.Select(m => m.Id));
        foreach (var (module, entry) in ModuleCatalog.All.Zip(windows))
        {
            Assert.Equal(entry.Placements, module.PlacementNames);
            Assert.Equal(entry.LegacyEnabledKey.GetValueOrDefault("windows"), module.LegacyEnabledKey);
        }
    }

    [Fact]
    public void IdsAreUnique() =>
        Assert.Equal(ModuleCatalog.All.Count, ModuleCatalog.All.Select(m => m.Id).Distinct().Count());
}

public class ModuleHostTests
{
    /// <summary>A fake module that records what happened to it.</summary>
    private sealed class FakeModule : INotchModule
    {
        private readonly List<string> _log;
        private readonly string _id;
        private int? _priority;

        public FakeModule(string id, List<string> log, int? priority = null)
        {
            _id = id;
            _log = log;
            _priority = priority;
        }

        public void Start() => _log.Add("start " + _id);
        public void Stop() => _log.Add("stop " + _id);

        public LiveActivity? CurrentActivity => _priority is int p ? new LiveActivity(_id, p, 40, null, null) : null;
        public event EventHandler? ActivityChanged;

        public void SetPriority(int? priority)
        {
            _priority = priority;
            ActivityChanged?.Invoke(this, EventArgs.Empty);
        }
    }

    private readonly List<string> _log = new();
    private readonly Dictionary<string, FakeModule> _made = new();
    private readonly SettingsStore _store = SettingsStore.InMemory();

    private ModuleRegistration Register(string id, ModulePlacement placements, bool defaultOn = true, int? priority = null, bool available = true) =>
        new(new ModuleDescriptor(id, id, placements, defaultOn, null),
            _ => _made[id] = new FakeModule(id, _log, priority),
            () => available);

    private ModuleHost MakeHost() => new(new[]
    {
        Register("testTab", ModulePlacement.Tab),
        Register("testCard", ModulePlacement.HomeCard | ModulePlacement.LiveActivity, priority: 1),
        Register("testActivity", ModulePlacement.Tab | ModulePlacement.LiveActivity, defaultOn: false, priority: 5),
        Register("testUnavailable", ModulePlacement.Tab, available: false),
    }, _store);

    [Fact]
    public void StartsEnabledAvailableModulesInOrder()
    {
        var host = MakeHost();
        host.Start();
        Assert.Equal(new[] { "start testTab", "start testCard" }, _log);
        Assert.Equal(new[] { "testTab" }, host.VisibleTabs);
        Assert.Equal(new[] { "testCard" }, host.HomeCards);
        Assert.Empty(host.HeaderBadges);
    }

    [Fact]
    public void EnablingAndDisablingStartsStopsAndSaves()
    {
        var host = MakeHost();
        host.Start();
        host.SetEnabled("testActivity", true);
        host.SetEnabled("testTab", false);
        Assert.Equal(new[] { "start testActivity", "stop testTab" }, _log.TakeLast(2));
        Assert.Equal(new[] { "testActivity" }, host.VisibleTabs);
        Assert.True(_store.Get("modules.testActivity.enabled", false));
        Assert.False(_store.Get("modules.testTab.enabled", true));
        Assert.True(MakeHost().IsEnabled("testActivity"));   // next launch reads it back
    }

    [Fact]
    public void SwitchesBeforeStartOnlySave()
    {
        var host = MakeHost();
        host.SetEnabled("testActivity", true);
        Assert.Empty(_log);
        host.Start();
        Assert.Contains("start testActivity", _log);
    }

    [Fact]
    public void HighestPriorityLiveActivityWinsAndChangesAreAnnounced()
    {
        var host = MakeHost();
        var changes = new List<string?>();
        host.PropertyChanged += (_, e) => changes.Add(e.PropertyName);
        host.Start();
        Assert.Equal("testCard", host.CurrentActivity?.ModuleId);
        host.SetEnabled("testActivity", true);
        Assert.Equal("testActivity", host.CurrentActivity?.ModuleId);   // 5 > 1
        changes.Clear();
        _made["testCard"].SetPriority(5);
        Assert.Equal(new[] { nameof(ModuleHost.CurrentActivity) }, changes);
        Assert.Equal("testCard", host.CurrentActivity?.ModuleId);       // tie: earlier module wins
    }

    [Fact]
    public void StopStopsEverythingInReverseOrder()
    {
        var host = MakeHost();
        host.Start();
        host.Stop();
        Assert.Equal(new[] { "stop testCard", "stop testTab" }, _log.TakeLast(2));
        Assert.Empty(host.Running);
        Assert.Null(host.CurrentActivity);
    }

    [Fact]
    public void UnavailableModuleIsNeverCreated()
    {
        var host = MakeHost();
        host.Start();
        host.SetEnabled("testUnavailable", true);
        Assert.False(_made.ContainsKey("testUnavailable"));
        Assert.Null(host.Module("testUnavailable"));
    }
}
