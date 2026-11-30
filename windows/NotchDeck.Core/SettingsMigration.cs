using System.Collections.Generic;
using System.Linq;
using System.Text.Json.Nodes;

namespace NotchDeck.Core;

/// <summary>
/// Moves settings.json from schema v1 (v0.3.0 and earlier: flat <c>showShelf</c>,
/// <c>openDelayMs</c>, …) to schema v2 (<c>modules.shelf.enabled</c>, <c>island.openDelayMs</c>, …).
/// The v1 properties stay in the file, so v0.3.0 still reads it after a downgrade
/// (it ignores the v2 properties it doesn't know).
/// </summary>
public static class SettingsMigration
{
    public const int CurrentVersion = 2;

    /// <summary>v1 property → v2 path.</summary>
    public static IReadOnlyList<(string Old, string New)> Renames { get; } =
        ModuleCatalog.All
            .Where(m => m.LegacyEnabledKey is not null)
            .Select(m => (m.LegacyEnabledKey!, SettingsKeys.ModuleEnabled(m.Id)))
            .Concat(new[]
            {
                ("liveActivities", SettingsKeys.LiveActivities),
                ("openDelayMs", SettingsKeys.OpenDelayMs),
                ("closeDelayMs", SettingsKeys.CloseDelayMs),
                ("hideInFullscreen", SettingsKeys.HideInFullscreen),
                ("calendarFeeds", SettingsKeys.CalendarFeeds),
                ("recordMouseMoves", SettingsKeys.MacroRecordMouseMoves),
                ("recordHotkey", SettingsKeys.MacroRecordHotkey),
                ("playLastHotkey", SettingsKeys.MacroPlayLastHotkey),
                ("autoCheckUpdates", SettingsKeys.UpdatesAutoCheck),
                ("updateChannel", SettingsKeys.UpdatesChannel),
            })
            .ToList();

    public static int VersionOf(JsonObject root) =>
        root[SettingsKeys.SchemaVersion] is JsonValue v && v.TryGetValue(out int version) ? version : 1;

    /// <summary>
    /// Migrates <paramref name="root"/> in place if it's older than v2. Never overwrites a
    /// v2 value that's already there. Returns how many values were copied.
    /// </summary>
    public static int Migrate(JsonObject root)
    {
        if (VersionOf(root) >= CurrentVersion) return 0;
        int copied = 0;
        foreach (var (old, @new) in Renames)
        {
            if (root[old] is not JsonValue value || SettingsStore.Find(root, @new) is not null) continue;
            SettingsStore.Put(root, @new, value.DeepClone());
            copied++;
        }
        root[SettingsKeys.SchemaVersion] = CurrentVersion;
        return copied;
    }
}
