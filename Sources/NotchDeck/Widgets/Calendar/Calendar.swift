import SwiftUI
import EventKit
import Observation

/// Upcoming events from the user's calendars (EventKit).
@Observable
final class CalendarModel {
    struct Item: Identifiable, Equatable {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let isAllDay: Bool
        let color: Color
    }

    @ObservationIgnored private let store = EKEventStore()
    private(set) var status: EKAuthorizationStatus = EKEventStore.authorizationStatus(for: .event)
    /// Settable so preview rendering can inject sample events.
    var items: [Item] = []

    @ObservationIgnored var forceAccessForPreview = false
    var hasAccess: Bool { forceAccessForPreview || status == .fullAccess }
    var canRequest: Bool { status == .notDetermined }

    init() {
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            self?.reload()
        }
    }

    func refreshAuthorization() {
        status = EKEventStore.authorizationStatus(for: .event)
        if hasAccess { reload() }
    }

    func requestAccess() {
        store.requestFullAccessToEvents { [weak self] _, error in
            if let error { NSLog("NotchDeck: calendar access error: \(error)") }
            DispatchQueue.main.async { self?.refreshAuthorization() }
        }
    }

    func reload() {
        guard hasAccess else { items = []; return }
        let cal = Calendar.current
        let now = Date()
        let start = cal.startOfDay(for: now)
        guard let end = cal.date(byAdding: .day, value: 2, to: start) else { return }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        items = store.events(matching: predicate)
            .filter { $0.endDate > now }
            .sorted { ($0.isAllDay ? 0 : 1, $0.startDate) < ($1.isAllDay ? 0 : 1, $1.startDate) }
            .prefix(8)
            .map { event in
                Item(id: event.calendarItemIdentifier + "\(event.startDate.timeIntervalSince1970)",
                     title: event.title?.isEmpty == false ? event.title! : "Untitled",
                     start: event.startDate,
                     end: event.endDate,
                     isAllDay: event.isAllDay,
                     color: Color(nsColor: event.calendar?.color ?? .systemBlue))
            }
    }

    /// All events in the interval, unsorted; empty without access. Used by workflows.
    func events(in interval: DateInterval) -> [EKEvent] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: nil))
    }

    func openCalendarApp() {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Calendar.app"),
                                           configuration: NSWorkspace.OpenConfiguration())
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }
}

struct CalendarWidget: View {
    let model: CalendarModel

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(Date.now, format: .dateTime.weekday(.wide)).cardTitle()
                    Text(Date.now, format: .dateTime.day().month(.abbreviated))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.red)
                    Spacer()
                    Button { model.openCalendarApp() } label: {
                        Image(systemName: "arrow.up.forward.app").font(.system(size: 11))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white.opacity(0.5))
                    .help("Open Calendar")
                }
                content
            }
        }
    }

    @ViewBuilder private var content: some View {
        if !model.hasAccess {
            VStack(alignment: .leading, spacing: 6) {
                Text("NotchDeck needs calendar access to show your events.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.6))
                Button(model.canRequest ? "Allow Access" : "Open Privacy Settings") {
                    model.canRequest ? model.requestAccess() : model.openPrivacySettings()
                }
                .controlSize(.small)
            }
        } else if model.items.isEmpty {
            VStack(spacing: 4) {
                Image(systemName: "calendar.badge.checkmark").font(.system(size: 20))
                Text("Nothing else today").font(.system(size: 11))
            }
            .foregroundStyle(.white.opacity(0.5))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(model.items) { item in
                        EventRow(item: item)
                    }
                }
            }
        }
    }
}

private struct EventRow: View {
    let item: CalendarModel.Item

    var body: some View {
        HStack(spacing: 7) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(item.color)
                .frame(width: 3, height: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Text(timeText)
                    .font(.system(size: 10))
                    .foregroundStyle(isNow ? item.color : .white.opacity(0.5))
            }
        }
    }

    private var isNow: Bool { !item.isAllDay && item.start <= .now && item.end > .now }

    private var timeText: String {
        let cal = Calendar.current
        let day = cal.isDateInToday(item.start) || item.start < .now ? "" : "Tomorrow · "
        if item.isAllDay { return day + "All day" }
        if isNow { return "Now · until " + item.end.formatted(date: .omitted, time: .shortened) }
        return day + item.start.formatted(date: .omitted, time: .shortened)
            + " – " + item.end.formatted(date: .omitted, time: .shortened)
    }
}
