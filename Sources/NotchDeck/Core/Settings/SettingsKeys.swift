import Foundation

/// UserDefaults keys, settings schema v2. The logical names match the Windows app's
/// settings.json (`modules.<id>.enabled`, `island.*`, `updates.*`), so both platforms
/// describe the same settings the same way.
enum SettingsKeys {
    /// Integer; 2 since settings v2. Missing means v1 (v0.3.0 and earlier).
    static let schemaVersion = "schemaVersion"

    static func moduleEnabled(_ id: ModuleID) -> String { "modules.\(id.rawValue).enabled" }
    static func module(_ id: ModuleID, _ name: String) -> String { "modules.\(id.rawValue).\(name)" }

    // Island
    static let openDelayMs = "island.openDelayMs"
    static let closeDelayMs = "island.closeDelayMs"
    static let screen = "island.screen"
    static let liveActivities = "island.liveActivities"

    // Macros module
    static let macroRecordHotkey = module(.macros, "recordHotkey")
    static let macroPlayLastHotkey = module(.macros, "playLastHotkey")
    static let macroRecordMouseMoves = module(.macros, "recordMouseMoves")
    /// The Ollama model for workflows; empty = choose automatically.
    static let workflowModel = module(.macros, "aiModel")
    /// The tab shows the macro list instead of the workflows.
    static let showsMacroList = module(.macros, "showsMacroList")

    // Updates
    static let updatesChannel = "updates.channel"
    /// Testing only: another update feed (see docs/RELEASING.md).
    static let updatesFeedURL = "updates.feedURL"
}
