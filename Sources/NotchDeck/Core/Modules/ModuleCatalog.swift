import Foundation

/// A module's permanent identifier. The same IDs are used by the Windows app and are
/// part of settings keys (`modules.<id>.enabled`), so an ID is never renamed.
/// The canonical list is `shared/modules.json`; tests check this file against it.
struct ModuleID: RawRepresentable, Hashable, Codable, Sendable, CustomStringConvertible {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    init(_ rawValue: String) { self.rawValue = rawValue }
    var description: String { rawValue }

    static let nowPlaying = ModuleID("nowPlaying")
    static let calendar = ModuleID("calendar")
    static let shelf = ModuleID("shelf")
    static let clipboard = ModuleID("clipboard")
    static let macros = ModuleID("macros")
    static let timer = ModuleID("timer")
    static let battery = ModuleID("battery")
    static let hud = ModuleID("hud")
}

/// Where a module shows up.
struct ModulePlacement: OptionSet, Hashable, Sendable {
    let rawValue: Int
    /// A card on the Home tab (Now Playing, Calendar).
    static let homeCard = ModulePlacement(rawValue: 1 << 0)
    /// Its own tab in the open island.
    static let tab = ModulePlacement(rawValue: 1 << 1)
    /// A small badge in the open island's header (Battery).
    static let headerBadge = ModulePlacement(rawValue: 1 << 2)
    /// Content beside the notch while the island is closed.
    static let liveActivity = ModulePlacement(rawValue: 1 << 3)
    /// Works without any view (the HUD, global shortcuts).
    static let background = ModulePlacement(rawValue: 1 << 4)

    /// The names used in `shared/modules.json`.
    static let names: [(name: String, placement: ModulePlacement)] = [
        ("homeCard", .homeCard), ("tab", .tab), ("headerBadge", .headerBadge),
        ("liveActivity", .liveActivity), ("background", .background),
    ]

    var names: [String] { Self.names.filter { contains($0.placement) }.map(\.name) }
}

/// A macOS permission a module asks for (shown in Settings → Permissions).
enum ModulePermission: String, CaseIterable, Sendable {
    case accessibility, calendar, notifications, appleEvents
    case microphone, speechRecognition, systemAudioCapture, screenRecording
}

/// Everything known about a module without running it.
struct ModuleDescriptor: Identifiable, Sendable {
    let id: ModuleID
    let displayName: String
    /// SF Symbol name.
    let symbol: String
    let placements: ModulePlacement
    let permissions: [ModulePermission]
    let defaultEnabled: Bool
    /// The on/off key from before settings v2; `SettingsMigration` copies it once.
    let legacyEnabledKey: String?
}

/// The built-in modules, in the order they appear in the island and in Settings.
enum ModuleCatalog {
    static let nowPlaying = ModuleDescriptor(
        id: .nowPlaying, displayName: "Now Playing", symbol: "music.note",
        placements: [.homeCard, .liveActivity], permissions: [.appleEvents],
        defaultEnabled: true, legacyEnabledKey: "settings.widget.nowPlaying")
    static let calendar = ModuleDescriptor(
        id: .calendar, displayName: "Calendar", symbol: "calendar",
        placements: [.homeCard], permissions: [.calendar],
        defaultEnabled: true, legacyEnabledKey: "settings.widget.calendar")
    static let shelf = ModuleDescriptor(
        id: .shelf, displayName: "File shelf", symbol: "tray.full.fill",
        placements: [.tab], permissions: [],
        defaultEnabled: true, legacyEnabledKey: "settings.widget.shelf")
    static let clipboard = ModuleDescriptor(
        id: .clipboard, displayName: "Clipboard history", symbol: "doc.on.clipboard.fill",
        placements: [.tab], permissions: [],
        defaultEnabled: true, legacyEnabledKey: "settings.widget.clipboard")
    static let macros = ModuleDescriptor(
        id: .macros, displayName: "Workflows and macros", symbol: "wand.and.stars",
        placements: [.tab, .liveActivity, .background], permissions: [.accessibility],
        defaultEnabled: true, legacyEnabledKey: "settings.widget.macros")
    static let timer = ModuleDescriptor(
        id: .timer, displayName: "Timer", symbol: "timer",
        placements: [.tab, .liveActivity], permissions: [.notifications],
        defaultEnabled: true, legacyEnabledKey: "settings.widget.timer")
    static let battery = ModuleDescriptor(
        id: .battery, displayName: "Battery", symbol: "battery.75percent",
        placements: [.headerBadge], permissions: [],
        defaultEnabled: true, legacyEnabledKey: "settings.widget.battery")
    static let hud = ModuleDescriptor(
        id: .hud, displayName: "Volume and brightness HUD", symbol: "speaker.wave.2.fill",
        placements: [.background], permissions: [.accessibility],
        defaultEnabled: true, legacyEnabledKey: "settings.widget.hud")

    static let all: [ModuleDescriptor] = [nowPlaying, calendar, shelf, clipboard, macros, timer, battery, hud]

    static func descriptor(for id: ModuleID) -> ModuleDescriptor? {
        all.first { $0.id == id }
    }
}
