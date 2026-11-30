namespace NotchDeck.Core;

/// <summary>
/// Paths into settings.json, settings schema v2. Dots are nesting levels
/// (<c>modules.shelf.enabled</c> → <c>{"modules":{"shelf":{"enabled":…}}}</c>).
/// The names match the macOS app's UserDefaults keys.
/// </summary>
public static class SettingsKeys
{
    /// <summary>2 since settings v2; missing means v1 (v0.3.0 and earlier).</summary>
    public const string SchemaVersion = "schemaVersion";

    public static string ModuleEnabled(string id) => $"modules.{id}.enabled";
    public static string Module(string id, string name) => $"modules.{id}.{name}";

    // Island
    public const string OpenDelayMs = "island.openDelayMs";
    public const string CloseDelayMs = "island.closeDelayMs";
    public const string LiveActivities = "island.liveActivities";
    public const string HideInFullscreen = "island.hideInFullscreen";

    // Modules
    public static readonly string CalendarFeeds = Module(ModuleIds.Calendar, "feeds");
    public static readonly string MacroRecordMouseMoves = Module(ModuleIds.Macros, "recordMouseMoves");
    public static readonly string MacroRecordHotkey = Module(ModuleIds.Macros, "recordHotkey");
    public static readonly string MacroPlayLastHotkey = Module(ModuleIds.Macros, "playLastHotkey");

    // Updates
    public const string UpdatesAutoCheck = "updates.autoCheck";
    public const string UpdatesChannel = "updates.channel";
}
