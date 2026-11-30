import SwiftUI

/// Macros: its own tab, plus global shortcuts and the recorder in the background.
/// Recording and playback are shown beside the notch by the island itself (always,
/// even with live activities off), so they're not this module's live activity.
final class MacrosModule: NotchModule {
    private let service: MacroService

    init(service: MacroService) { self.service = service }

    func start() { service.start() }
    func stop() { service.shutdown() }

    func makeTabView() -> AnyView? { AnyView(MacrosWidget(service: service)) }
}
