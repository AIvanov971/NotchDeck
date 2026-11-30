using System;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Nodes;
using NotchDeck.Core;
using Xunit;

namespace NotchDeck.Tests;

/// <summary>A temp folder with a settings.json; deleted afterwards.</summary>
internal sealed class TempSettings : IDisposable
{
    public string Folder { get; } = Path.Combine(Path.GetTempPath(), "notchdeck-tests-" + Guid.NewGuid().ToString("N"));
    public string File => Path.Combine(Folder, "settings.json");

    public TempSettings(string? contents = null)
    {
        Directory.CreateDirectory(Folder);
        if (contents is not null) System.IO.File.WriteAllText(File, contents);
    }

    public JsonObject ReadJson() => (JsonObject)JsonNode.Parse(System.IO.File.ReadAllText(File))!;
    public void Dispose() => Directory.Delete(Folder, recursive: true);
}

public class SettingsMigrationTests
{
    /// <summary>What v0.3.0 writes (every property, camelCase), with some changes from the defaults.</summary>
    private const string V030File = """
    {
      "showNowPlaying": true,
      "showCalendar": false,
      "showShelf": true,
      "showClipboard": false,
      "showTimer": true,
      "showMacros": true,
      "showBattery": false,
      "liveActivities": false,
      "openDelayMs": 250,
      "closeDelayMs": 900,
      "hideInFullscreen": false,
      "calendarFeeds": "https://example.com/a.ics\nhttps://example.com/b.ics",
      "recordMouseMoves": false,
      "recordHotkey": "Ctrl+Alt+K",
      "playLastHotkey": "",
      "autoCheckUpdates": false,
      "updateChannel": "beta"
    }
    """;

    /// <summary>v0.1.0 had no update settings.</summary>
    private const string V010File = """
    { "showShelf": false, "openDelayMs": 150, "closeDelayMs": 400, "recordHotkey": "Ctrl+Alt+R" }
    """;

    [Fact]
    public void MovesEveryV030SettingToV2()
    {
        using var t = new TempSettings(V030File);
        var store = SettingsStore.Load(t.File);

        Assert.False(store.Get("modules.calendar.enabled", true));
        Assert.False(store.Get("modules.clipboard.enabled", true));
        Assert.False(store.Get("modules.battery.enabled", true));
        Assert.True(store.Get("modules.shelf.enabled", false));
        Assert.False(store.Get(SettingsKeys.LiveActivities, true));
        Assert.Equal(250, store.Get(SettingsKeys.OpenDelayMs, 0));
        Assert.Equal(900, store.Get(SettingsKeys.CloseDelayMs, 0));
        Assert.False(store.Get(SettingsKeys.HideInFullscreen, true));
        Assert.Equal("https://example.com/a.ics\nhttps://example.com/b.ics", store.Get(SettingsKeys.CalendarFeeds, ""));
        Assert.False(store.Get(SettingsKeys.MacroRecordMouseMoves, true));
        Assert.Equal("Ctrl+Alt+K", store.Get(SettingsKeys.MacroRecordHotkey, ""));
        Assert.Equal("", store.Get(SettingsKeys.MacroPlayLastHotkey, "x"));
        Assert.False(store.Get(SettingsKeys.UpdatesAutoCheck, true));
        Assert.Equal("beta", store.Get(SettingsKeys.UpdatesChannel, ""));

        var saved = t.ReadJson();
        Assert.Equal(2, (int)saved["schemaVersion"]!);
        Assert.False((bool)saved["modules"]!["calendar"]!["enabled"]!);
    }

    [Fact]
    public void KeepsAV1BackupAndTheV1Properties()
    {
        using var t = new TempSettings(V030File);
        SettingsStore.Load(t.File);
        Assert.Equal(V030File, File.ReadAllText(Path.Combine(t.Folder, "settings.v1.json")));
        // The flat v1 properties are still in settings.json…
        var saved = t.ReadJson();
        Assert.False((bool)saved["showCalendar"]!);
        Assert.Equal(250, (int)saved["openDelayMs"]!);
    }

    /// <summary>The v0.3.0 settings class, to check it can still read a migrated file.</summary>
    private sealed class V030Settings
    {
        public bool ShowCalendar { get; set; } = true;
        public int OpenDelayMs { get; set; } = 150;
        public string UpdateChannel { get; set; } = "stable";
    }

    [Fact]
    public void V030CanStillReadTheMigratedFile()
    {
        using var t = new TempSettings(V030File);
        var store = SettingsStore.Load(t.File);
        store.Set(SettingsKeys.OpenDelayMs, 100); // changed in the new version

        var old = JsonSerializer.Deserialize<V030Settings>(File.ReadAllText(t.File),
            new JsonSerializerOptions { PropertyNamingPolicy = JsonNamingPolicy.CamelCase })!;
        Assert.False(old.ShowCalendar);
        Assert.Equal(250, old.OpenDelayMs);   // what v0.3.0 last saved
        Assert.Equal("beta", old.UpdateChannel);
    }

    [Fact]
    public void V010FileWithoutUpdateSettings()
    {
        using var t = new TempSettings(V010File);
        var store = SettingsStore.Load(t.File);
        Assert.False(store.Get("modules.shelf.enabled", true));
        Assert.False(store.Has(SettingsKeys.UpdatesChannel));
        Assert.True(store.Get(SettingsKeys.UpdatesAutoCheck, true)); // default
    }

    [Fact]
    public void RunsOnlyOnceAndNeverOverwritesV2()
    {
        var root = (JsonObject)JsonNode.Parse("""{ "showTimer": false, "modules": { "shelf": { "enabled": true } }, "showShelf": false }""")!;
        Assert.Equal(1, SettingsMigration.Migrate(root));
        Assert.True((bool)root["modules"]!["shelf"]!["enabled"]!);   // existing v2 value wins
        Assert.False((bool)root["modules"]!["timer"]!["enabled"]!);
        root["showClipboard"] = false;                               // e.g. after a downgrade
        Assert.Equal(0, SettingsMigration.Migrate(root));
        Assert.Null(SettingsStoreProbe.Find(root, "modules.clipboard.enabled"));
    }

    [Fact]
    public void EveryV1SwitchIsMigrated()
    {
        var migrated = SettingsMigration.Renames.Select(r => r.Old).ToHashSet();
        foreach (var m in ModuleCatalog.All)
            Assert.Contains(m.LegacyEnabledKey!, migrated);
    }
}

public class SettingsStoreTests
{
    [Fact]
    public void MissingFileGivesDefaultsAndWritesNothing()
    {
        using var t = new TempSettings();
        var store = SettingsStore.Load(t.File);
        Assert.True(store.Get("modules.shelf.enabled", true));
        Assert.False(File.Exists(t.File));
    }

    [Fact]
    public void UnreadableFileIsKeptAsideNotLost()
    {
        using var t = new TempSettings("{ this is not json");
        string? logged = null;
        var store = SettingsStore.Load(t.File, msg => logged = msg, new DateTime(2026, 11, 30, 21, 5, 9));
        var backup = Path.Combine(t.Folder, "settings.corrupt-20261130-210509.json");
        Assert.True(File.Exists(backup));
        Assert.Equal("{ this is not json", File.ReadAllText(backup));
        Assert.Contains("settings.corrupt-20261130-210509.json", logged);
        Assert.Equal(150, store.Get(SettingsKeys.OpenDelayMs, 150));    // defaults
        store.Set(SettingsKeys.OpenDelayMs, 300);                       // first change writes a good file
        Assert.Equal(300, (int)t.ReadJson()["island"]!["openDelayMs"]!);
    }

    [Theory]
    [InlineData("null")]
    [InlineData("[1, 2]")]
    [InlineData("")]
    public void NonObjectFileCountsAsUnreadable(string contents)
    {
        using var t = new TempSettings(contents);
        SettingsStore.Load(t.File);
        Assert.Single(Directory.GetFiles(t.Folder, "settings.corrupt-*.json"));
    }

    [Fact]
    public void RoundTripsNestedValuesAndKeepsUnknownOnes()
    {
        using var t = new TempSettings("""{ "schemaVersion": 2, "fromTheFuture": { "x": 1 } }""");
        var store = SettingsStore.Load(t.File);
        store.Set("modules.macros.recordHotkey", "Ctrl+Shift+M");
        store.Set("island.openDelayMs", 75);
        var reloaded = SettingsStore.Load(t.File);
        Assert.Equal("Ctrl+Shift+M", reloaded.Get("modules.macros.recordHotkey", ""));
        Assert.Equal(75, reloaded.Get("island.openDelayMs", 0));
        Assert.Equal(1, (int)t.ReadJson()["fromTheFuture"]!["x"]!);
        Assert.False(File.Exists(t.File + ".tmp"));
        Assert.False(File.Exists(Path.Combine(t.Folder, "settings.v1.json"))); // already v2: no backup
    }

    [Fact]
    public void WrongTypeFallsBack()
    {
        var store = SettingsStore.InMemory((JsonObject)JsonNode.Parse("""{ "island": { "openDelayMs": "fast", "liveActivities": 3 } }""")!);
        Assert.Equal(150, store.Get(SettingsKeys.OpenDelayMs, 150));
        Assert.True(store.Get(SettingsKeys.LiveActivities, true));
    }
}

/// <summary>Reads a path the same way the store does, for assertions.</summary>
internal static class SettingsStoreProbe
{
    public static JsonNode? Find(JsonObject root, string path)
    {
        JsonNode? node = root;
        foreach (var part in path.Split('.'))
            if (node is not JsonObject obj || !obj.TryGetPropertyValue(part, out node)) return null;
        return node;
    }
}
