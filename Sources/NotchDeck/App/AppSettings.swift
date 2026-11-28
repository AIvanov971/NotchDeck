import Foundation
import Observation
import ServiceManagement

/// User preferences, persisted in UserDefaults.
@Observable
final class AppSettings {
    static let shared = AppSettings()

    enum ScreenChoice: String, CaseIterable, Identifiable {
        case builtIn, main
        var id: String { rawValue }
        var title: String { self == .builtIn ? "Built-in display (notch)" : "Main display" }
    }

    @ObservationIgnored private let defaults = UserDefaults.standard

    var hoverDelay: Double { didSet { defaults.set(hoverDelay, forKey: "settings.hoverDelay") } }
    var collapseDelay: Double { didSet { defaults.set(collapseDelay, forKey: "settings.collapseDelay") } }
    var screenChoice: ScreenChoice { didSet { defaults.set(screenChoice.rawValue, forKey: "settings.screen") } }

    var showCalendar: Bool { didSet { defaults.set(showCalendar, forKey: "settings.widget.calendar") } }
    var showNowPlaying: Bool { didSet { defaults.set(showNowPlaying, forKey: "settings.widget.nowPlaying") } }
    var showShelf: Bool { didSet { defaults.set(showShelf, forKey: "settings.widget.shelf") } }
    var showClipboard: Bool { didSet { defaults.set(showClipboard, forKey: "settings.widget.clipboard") } }
    var showTimer: Bool { didSet { defaults.set(showTimer, forKey: "settings.widget.timer") } }
    var showBattery: Bool { didSet { defaults.set(showBattery, forKey: "settings.widget.battery") } }
    var replaceSystemHUD: Bool { didSet { defaults.set(replaceSystemHUD, forKey: "settings.widget.hud") } }
    var liveActivities: Bool { didSet { defaults.set(liveActivities, forKey: "settings.liveActivities") } }

    var showMacros: Bool { didSet { defaults.set(showMacros, forKey: "settings.widget.macros") } }
    /// Starts and stops recording (same default as the Windows version: Ctrl+Alt = ⌃⌥).
    var macroRecordHotkey: String { didSet { defaults.set(macroRecordHotkey, forKey: "settings.macros.recordHotkey") } }
    /// Replays the last macro; pressing it during playback stops it.
    var macroPlayLastHotkey: String { didSet { defaults.set(macroPlayLastHotkey, forKey: "settings.macros.playLastHotkey") } }
    var recordMouseMoves: Bool { didSet { defaults.set(recordMouseMoves, forKey: "settings.macros.recordMouseMoves") } }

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

    private init() {
        defaults.register(defaults: [
            "settings.hoverDelay": 0.05,
            "settings.collapseDelay": 0.3,
            "settings.screen": ScreenChoice.builtIn.rawValue,
            "settings.widget.calendar": true,
            "settings.widget.nowPlaying": true,
            "settings.widget.shelf": true,
            "settings.widget.clipboard": true,
            "settings.widget.timer": true,
            "settings.widget.battery": true,
            "settings.widget.hud": true,
            "settings.liveActivities": true,
            "settings.widget.macros": true,
            "settings.macros.recordHotkey": "Ctrl+Alt+R",
            "settings.macros.playLastHotkey": "Ctrl+Alt+P",
            "settings.macros.recordMouseMoves": true,
        ])
        hoverDelay = defaults.double(forKey: "settings.hoverDelay")
        collapseDelay = defaults.double(forKey: "settings.collapseDelay")
        screenChoice = ScreenChoice(rawValue: defaults.string(forKey: "settings.screen") ?? "") ?? .builtIn
        showCalendar = defaults.bool(forKey: "settings.widget.calendar")
        showNowPlaying = defaults.bool(forKey: "settings.widget.nowPlaying")
        showShelf = defaults.bool(forKey: "settings.widget.shelf")
        showClipboard = defaults.bool(forKey: "settings.widget.clipboard")
        showTimer = defaults.bool(forKey: "settings.widget.timer")
        showBattery = defaults.bool(forKey: "settings.widget.battery")
        replaceSystemHUD = defaults.bool(forKey: "settings.widget.hud")
        liveActivities = defaults.bool(forKey: "settings.liveActivities")
        showMacros = defaults.bool(forKey: "settings.widget.macros")
        macroRecordHotkey = defaults.string(forKey: "settings.macros.recordHotkey") ?? "Ctrl+Alt+R"
        macroPlayLastHotkey = defaults.string(forKey: "settings.macros.playLastHotkey") ?? "Ctrl+Alt+P"
        recordMouseMoves = defaults.bool(forKey: "settings.macros.recordMouseMoves")
    }
}
