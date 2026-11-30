import SwiftUI

/// Calendar: today's events as a Home card (EventKit).
final class CalendarModule: NotchModule {
    private let model: CalendarModel

    init(model: CalendarModel) { self.model = model }

    func start() { model.refreshAuthorization() }

    func makeHomeCard() -> AnyView? { AnyView(CalendarWidget(model: model)) }

    /// Called when the island opens, so the list is fresh.
    func reload() { model.reload() }
}
