import Foundation
import Observation
import ServiceManagement

/// User preferences, persisted in UserDefaults (settings schema v2, see `SettingsKeys`).
/// Settings saved by v0.3.0 and earlier are moved over once by `SettingsMigration`.
@Observable
final class AppSettings {
    static let shared = AppSettings(
        defaults: .standard,
        domain: Bundle.main.bundleIdentifier ?? "io.github.notchdeck.NotchDeck")

    enum ScreenChoice: String, CaseIterable, Identifiable {
        case builtIn, main
        var id: String { rawValue }
        var title: String { self == .builtIn ? "Built-in display (notch)" : "Main display" }
    }

    @ObservationIgnored private let defaults: UserDefaults

    /// Seconds (stored as milliseconds, like on Windows).
    var hoverDelay: Double { didSet { defaults.set(Self.ms(hoverDelay), forKey: SettingsKeys.openDelayMs) } }
    var collapseDelay: Double { didSet { defaults.set(Self.ms(collapseDelay), forKey: SettingsKeys.closeDelayMs) } }
    var screenChoice: ScreenChoice { didSet { defaults.set(screenChoice.rawValue, forKey: SettingsKeys.screen) } }

    // Module on/off switches (modules.<id>.enabled) belong to ModuleHost.

    var liveActivities: Bool { didSet { defaults.set(liveActivities, forKey: SettingsKeys.liveActivities) } }

    /// Starts and stops recording (same default as the Windows version: Ctrl+Alt = ⌃⌥).
    var macroRecordHotkey: String { didSet { defaults.set(macroRecordHotkey, forKey: SettingsKeys.macroRecordHotkey) } }
    /// Replays the last macro; pressing it during playback stops it.
    var macroPlayLastHotkey: String { didSet { defaults.set(macroPlayLastHotkey, forKey: SettingsKeys.macroPlayLastHotkey) } }
    var recordMouseMoves: Bool { didSet { defaults.set(recordMouseMoves, forKey: SettingsKeys.macroRecordMouseMoves) } }

    /// The Ollama model workflows use; empty = choose automatically.
    var workflowModel: String { didSet { defaults.set(workflowModel, forKey: SettingsKeys.workflowModel) } }
    var showsMacroList: Bool { didSet { defaults.set(showsMacroList, forKey: SettingsKeys.showsMacroList) } }

    /// Mirrors SMAppService state; refreshed after each change.
    private(set) var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("NotchDeck: launch at login change failed: \(error)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// `domain` is where `defaults` keeps the user's own values (see `SettingsMigration`).
    init(defaults: UserDefaults, domain: String) {
        self.defaults = defaults
        SettingsMigration.migrate(defaults, domain: domain)

        var registered: [String: Any] = [
            SettingsKeys.openDelayMs: 50,
            SettingsKeys.closeDelayMs: 300,
            SettingsKeys.screen: ScreenChoice.builtIn.rawValue,
            SettingsKeys.liveActivities: true,
            SettingsKeys.macroRecordHotkey: "Ctrl+Alt+R",
            SettingsKeys.macroPlayLastHotkey: "Ctrl+Alt+P",
            SettingsKeys.macroRecordMouseMoves: true,
        ]
        for module in ModuleCatalog.all {
            registered[SettingsKeys.moduleEnabled(module.id)] = module.defaultEnabled
        }
        defaults.register(defaults: registered)

        hoverDelay = Double(defaults.integer(forKey: SettingsKeys.openDelayMs)) / 1000
        collapseDelay = Double(defaults.integer(forKey: SettingsKeys.closeDelayMs)) / 1000
        screenChoice = ScreenChoice(rawValue: defaults.string(forKey: SettingsKeys.screen) ?? "") ?? .builtIn
        liveActivities = defaults.bool(forKey: SettingsKeys.liveActivities)
        macroRecordHotkey = defaults.string(forKey: SettingsKeys.macroRecordHotkey) ?? "Ctrl+Alt+R"
        macroPlayLastHotkey = defaults.string(forKey: SettingsKeys.macroPlayLastHotkey) ?? "Ctrl+Alt+P"
        recordMouseMoves = defaults.bool(forKey: SettingsKeys.macroRecordMouseMoves)
        workflowModel = defaults.string(forKey: SettingsKeys.workflowModel) ?? ""
        showsMacroList = defaults.bool(forKey: SettingsKeys.showsMacroList)
    }

    private static func ms(_ seconds: Double) -> Int { Int((seconds * 1000).rounded()) }
}
