import SwiftUI
import Observation

/// Shared state for the notch island and every widget.
@Observable
final class NotchViewModel {
    /// A tab in the open island: Home (built in) or a module's tab.
    enum IslandTab: Hashable, Identifiable {
        case home
        case module(ModuleID)

        var id: String {
            switch self {
            case .home: "home"
            case .module(let id): id.rawValue
            }
        }
        var symbol: String {
            switch self {
            case .home: "house.fill"
            case .module(let id): ModuleCatalog.descriptor(for: id)?.symbol ?? "square"
            }
        }
        var title: String {
            switch self {
            case .home: "Home"
            case .module(let id): ModuleCatalog.descriptor(for: id)?.displayName ?? id.rawValue
            }
        }
    }

    /// Short-lived content shown in the collapsed island (HUDs, charging).
    enum Transient: Equatable {
        case volume(level: Float, muted: Bool)
        case brightness(level: Float)
        case charging(percent: Int)
    }

    /// What decorates the collapsed island beside the notch.
    /// Built-in accessories (HUD, charging, macro recording/playback) win over module
    /// live activities; `.activity` is the module activity chosen by the host.
    enum Accessory: Equatable {
        case none, charging, hud, recording, macroPlaying
        case activity(ModuleID, sideWidth: CGFloat)

        var sideWidth: CGFloat {
            switch self {
            case .none: 0
            case .charging: 60
            case .hud: 96
            case .recording: 70
            case .macroPlaying: 70
            case .activity(_, let width): width
            }
        }
    }

    // MARK: Window state
    var isExpanded = false
    var isPaused = false
    var tab: IslandTab = .home
    var notchSize = CGSize(width: 180, height: 32)
    var hasPhysicalNotch = true
    var isDropTargeted = false
    private(set) var transient: Transient?

    let expandedWidth: CGFloat = 640
    let contentHeight: CGFloat = 176
    var expandedSize: CGSize { CGSize(width: expandedWidth, height: notchSize.height + contentHeight) }

    // MARK: Widgets
    let settings = AppSettings.shared
    let battery = BatteryMonitor()
    let calendar = CalendarModel()
    let timer = TimerModel()
    let clipboard = ClipboardMonitor()
    let shelf = ShelfModel()
    let nowPlaying = NowPlayingModel()
    let macros = MacroService()
    let workflows: WorkflowService

    // MARK: Hooks set by the window controller
    @ObservationIgnored var onRequestExpand: (() -> Void)?
    @ObservationIgnored var onRequestCollapse: (() -> Void)?
    @ObservationIgnored var onScreenChoiceChanged: (() -> Void)?
    @ObservationIgnored private var transientWork: DispatchWorkItem?

    // MARK: Modules
    /// Owned by AppDelegate (set before `start()`); nil in previews.
    @ObservationIgnored weak var mediaKeys: MediaKeyController?
    /// True only while the user turns the HUD on in Settings, so it may ask for Accessibility.
    @ObservationIgnored var hudPromptsForPermission = false
    /// Runs the widgets as modules (see ModuleCatalog). Created in `init`.
    @ObservationIgnored private(set) var host: ModuleHost!

    init() {
        workflows = WorkflowService(timer: timer, macros: macros, calendar: calendar)
        battery.onPowerConnected = { [weak self] percent in
            self?.showTransient(.charging(percent: percent), for: 3)
        }
        host = ModuleHost(registrations: makeRegistrations())
    }

    /// The built-in modules, in island order. The models live as long as the island;
    /// a module only starts, stops and shows them.
    private func makeRegistrations() -> [ModuleRegistration] {
        [
            ModuleRegistration(ModuleCatalog.nowPlaying) { [unowned self] _ in NowPlayingModule(model: nowPlaying) },
            ModuleRegistration(ModuleCatalog.calendar) { [unowned self] _ in CalendarModule(model: calendar) },
            ModuleRegistration(ModuleCatalog.shelf) { [unowned self] _ in
                ShelfModule(model: shelf, isDropTargeted: { [unowned self] in isDropTargeted })
            },
            ModuleRegistration(ModuleCatalog.clipboard) { [unowned self] _ in ClipboardModule(model: clipboard) },
            ModuleRegistration(ModuleCatalog.macros) { [unowned self] _ in
                MacrosModule(service: macros, workflows: workflows)
            },
            ModuleRegistration(ModuleCatalog.timer) { [unowned self] _ in TimerModule(model: timer) },
            ModuleRegistration(ModuleCatalog.battery) { [unowned self] _ in BatteryModule(monitor: battery) },
            ModuleRegistration(ModuleCatalog.hud) { [unowned self] _ in
                HudModule(controller: { [weak self] in self?.mediaKeys },
                          promptForPermission: { [weak self] in self?.hudPromptsForPermission ?? false })
            },
        ]
    }

    func start() {
        host.start()
    }

    /// The user is typing in the island, so moving the pointer away doesn't close it.
    /// A click outside still does.
    var isHeldOpen: Bool { workflows.isTyping }

    var isShelfEnabled: Bool { host.isRunning(.shelf) }

    var accessory: Accessory {
        if let transient {
            if case .charging = transient { return .charging }
            return .hud
        }
        // A recording is always shown, so it is never forgotten in the background.
        if macros.isRecording { return .recording }
        if macros.isPlaying { return .macroPlaying }
        guard settings.liveActivities, let activity = host.currentActivity else { return .none }
        return .activity(activity.id, sideWidth: activity.sideWidth)
    }

    var collapsedSize: CGSize {
        CGSize(width: notchSize.width + accessory.sideWidth * 2, height: notchSize.height)
    }

    /// Home, then the tabs of the running modules.
    var visibleTabs: [IslandTab] {
        [.home] + host.visibleTabs.map { .module($0) }
    }

    func showTransient(_ value: Transient, for seconds: Double = 1.6) {
        transientWork?.cancel()
        transient = value
        let work = DispatchWorkItem { [weak self] in self?.transient = nil }
        transientWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func didExpand() {
        if !visibleTabs.contains(tab) { tab = .home }
        (host.module(.calendar) as? CalendarModule)?.reload()
    }

    func didCollapse() {
        isDropTargeted = false
    }
}
