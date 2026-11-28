import SwiftUI
import Observation

/// Shared state for the notch island and every widget.
@Observable
final class NotchViewModel {
    enum Tab: String, CaseIterable, Identifiable {
        case home, shelf, clipboard, macros, timer
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .home: "house.fill"
            case .shelf: "tray.full.fill"
            case .clipboard: "doc.on.clipboard.fill"
            case .macros: "bolt.fill"
            case .timer: "timer"
            }
        }
        var title: String { rawValue.capitalized }
    }

    /// Short-lived content shown in the collapsed island (HUDs, charging).
    enum Transient: Equatable {
        case volume(level: Float, muted: Bool)
        case brightness(level: Float)
        case charging(percent: Int)
    }

    /// What decorates the collapsed island beside the notch.
    enum Accessory: Equatable {
        case none, music, timer, charging, hud, recording, macroPlaying

        var sideWidth: CGFloat {
            switch self {
            case .none: 0
            case .music: 44
            case .timer: 64
            case .charging: 60
            case .hud: 96
            case .recording: 70
            case .macroPlaying: 70
            }
        }
    }

    // MARK: Window state
    var isExpanded = false
    var isPaused = false
    var tab: Tab = .home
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

    // MARK: Hooks set by the window controller
    @ObservationIgnored var onRequestExpand: (() -> Void)?
    @ObservationIgnored var onRequestCollapse: (() -> Void)?
    @ObservationIgnored var onScreenChoiceChanged: (() -> Void)?
    @ObservationIgnored private var transientWork: DispatchWorkItem?

    init() {
        battery.onPowerConnected = { [weak self] percent in
            self?.showTransient(.charging(percent: percent), for: 3)
        }
    }

    func start() {
        if settings.showBattery { battery.start() }
        if settings.showClipboard { clipboard.start() }
        if settings.showNowPlaying { nowPlaying.start() }
        if settings.showMacros { macros.start() }
        calendar.refreshAuthorization()
    }

    var accessory: Accessory {
        if let transient {
            if case .charging = transient { return .charging }
            return .hud
        }
        // A recording is always shown, so it is never forgotten in the background.
        if macros.isRecording { return .recording }
        if macros.isPlaying { return .macroPlaying }
        guard settings.liveActivities else { return .none }
        if settings.showTimer && timer.isRunning { return .timer }
        if settings.showNowPlaying && nowPlaying.info.isPlaying { return .music }
        return .none
    }

    var collapsedSize: CGSize {
        CGSize(width: notchSize.width + accessory.sideWidth * 2, height: notchSize.height)
    }

    /// Tabs whose widgets are enabled.
    var visibleTabs: [Tab] {
        Tab.allCases.filter { tab in
            switch tab {
            case .home: true
            case .shelf: settings.showShelf
            case .clipboard: settings.showClipboard
            case .macros: settings.showMacros
            case .timer: settings.showTimer
            }
        }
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
        if settings.showCalendar { calendar.reload() }
    }

    func didCollapse() {
        isDropTargeted = false
    }
}
