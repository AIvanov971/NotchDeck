import Foundation

/// Moves settings from schema v1 (v0.3.0 and earlier: `settings.widget.*`, delays in
/// seconds, …) to schema v2 (`modules.<id>.enabled`, `island.*Ms`, …).
///
/// Only values the user actually set are copied; registered defaults aren't, so a
/// later change to a default still reaches people who never touched that setting.
/// The v1 keys are left in place, so going back to v0.3.0 still finds them.
enum SettingsMigration {
    static let currentVersion = 2

    struct Rename {
        let old: String
        let new: String
        /// Converts the stored value; nil means "skip, the old value is unusable".
        let convert: (Any) -> Any?
    }

    static let renames: [Rename] = {
        var list: [Rename] = ModuleCatalog.all.compactMap { module in
            module.legacyEnabledKey.map { Rename(old: $0, new: SettingsKeys.moduleEnabled(module.id), convert: bool) }
        }
        list += [
            Rename(old: "settings.hoverDelay", new: SettingsKeys.openDelayMs, convert: secondsToMs),
            Rename(old: "settings.collapseDelay", new: SettingsKeys.closeDelayMs, convert: secondsToMs),
            Rename(old: "settings.screen", new: SettingsKeys.screen, convert: string),
            Rename(old: "settings.liveActivities", new: SettingsKeys.liveActivities, convert: bool),
            Rename(old: "settings.macros.recordHotkey", new: SettingsKeys.macroRecordHotkey, convert: string),
            Rename(old: "settings.macros.playLastHotkey", new: SettingsKeys.macroPlayLastHotkey, convert: string),
            Rename(old: "settings.macros.recordMouseMoves", new: SettingsKeys.macroRecordMouseMoves, convert: bool),
            Rename(old: "settings.updates.channel", new: SettingsKeys.updatesChannel, convert: string),
            Rename(old: "settings.updates.feedURL", new: SettingsKeys.updatesFeedURL, convert: string),
        ]
        return list
    }()

    /// Migrates `defaults` if needed. `domain` is the defaults domain that holds the
    /// user's own values (the bundle ID for `.standard`, the suite name for a suite).
    /// Returns how many values were copied.
    @discardableResult
    static func migrate(_ defaults: UserDefaults, domain: String) -> Int {
        guard defaults.integer(forKey: SettingsKeys.schemaVersion) < currentVersion else { return 0 }
        let stored = defaults.persistentDomain(forName: domain) ?? [:]
        var copied = 0
        for rename in renames {
            guard let value = stored[rename.old], stored[rename.new] == nil,
                  let converted = rename.convert(value) else { continue }
            defaults.set(converted, forKey: rename.new)
            copied += 1
        }
        defaults.set(currentVersion, forKey: SettingsKeys.schemaVersion)
        return copied
    }

    private static func bool(_ value: Any) -> Any? { (value as? NSNumber)?.boolValue }
    private static func string(_ value: Any) -> Any? { value as? String }
    private static func secondsToMs(_ value: Any) -> Any? {
        guard let seconds = (value as? NSNumber)?.doubleValue, seconds.isFinite, seconds >= 0 else { return nil }
        return Int((seconds * 1000).rounded())
    }
}
