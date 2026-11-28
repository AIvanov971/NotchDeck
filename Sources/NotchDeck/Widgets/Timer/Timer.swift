import SwiftUI
import UserNotifications
import Observation

/// A single countdown timer with a notification when it ends.
@Observable
final class TimerModel {
    private(set) var endDate: Date?
    private(set) var pausedRemaining: TimeInterval?
    private(set) var total: TimeInterval = 0
    private(set) var now = Date()
    var customMinutes = 15

    @ObservationIgnored private var ticker: Timer?

    var isRunning: Bool { endDate != nil }
    var isPaused: Bool { pausedRemaining != nil }
    var isActive: Bool { isRunning || isPaused }

    var remaining: TimeInterval {
        if let pausedRemaining { return pausedRemaining }
        guard let endDate else { return 0 }
        return max(0, endDate.timeIntervalSince(now))
    }

    var progress: Double { total > 0 ? remaining / total : 0 }

    var remainingText: String {
        let secs = Int(remaining.rounded(.up))
        let h = secs / 3600, m = (secs % 3600) / 60, s = secs % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    func start(seconds: TimeInterval) {
        Notifier.shared.requestAuthorization()
        total = seconds
        now = Date()
        endDate = now.addingTimeInterval(seconds)
        pausedRemaining = nil
        startTicker()
    }

    func pause() {
        guard isRunning else { return }
        pausedRemaining = remaining
        endDate = nil
        stopTicker()
    }

    func resume() {
        guard let pausedRemaining else { return }
        now = Date()
        endDate = now.addingTimeInterval(pausedRemaining)
        self.pausedRemaining = nil
        startTicker()
    }

    func cancel() {
        endDate = nil
        pausedRemaining = nil
        total = 0
        stopTicker()
    }

    private func startTicker() {
        stopTicker()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    private func tick() {
        now = Date()
        if let endDate, now >= endDate { finish() }
    }

    private func finish() {
        let minutes = Int((total / 60).rounded())
        cancel()
        NSSound(named: "Glass")?.play()
        Notifier.shared.post(title: "Timer finished",
                             body: minutes > 0 ? "Your \(minutes)-minute timer is done." : "Your timer is done.")
    }
}

/// Posts local notifications and shows them even though NotchDeck is "frontmost".
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    private var requested = false
    /// Off while rendering previews, so no permission prompt appears.
    var isEnabled = true

    func requestAuthorization() {
        guard isEnabled, !requested else { return }
        requested = true
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, error in
            if let error { NSLog("NotchDeck: notification permission error: \(error)") }
        }
    }

    func post(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

struct TimerWidget: View {
    let timer: TimerModel
    private let presets: [Int] = [1, 5, 10, 25, 45, 60]

    var body: some View {
        HStack(spacing: 12) {
            Card { ring }
                .frame(width: 170)
            Card { picker }
        }
    }

    private var ring: some View {
        VStack(spacing: 8) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.12), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: timer.isActive ? timer.progress : 0)
                    .stroke(Color.orange, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.25), value: timer.progress)
                Text(timer.isActive ? timer.remainingText : "0:00")
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(timer.isActive ? .orange : .white.opacity(0.4))
            }
            .frame(width: 92, height: 92)

            HStack(spacing: 10) {
                if timer.isRunning {
                    RoundButton(symbol: "pause.fill") { timer.pause() }
                } else if timer.isPaused {
                    RoundButton(symbol: "play.fill") { timer.resume() }
                }
                if timer.isActive {
                    RoundButton(symbol: "xmark") { timer.cancel() }
                }
            }
            .frame(height: 26)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var picker: some View {
        @Bindable var timer = timer
        return VStack(alignment: .leading, spacing: 8) {
            Text("Quick start").cardTitle()
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(presets, id: \.self) { minutes in
                    Button {
                        timer.start(seconds: TimeInterval(minutes * 60))
                    } label: {
                        Text(minutes == 60 ? "1 h" : "\(minutes) min")
                            .font(.system(size: 12, weight: .medium))
                            .frame(maxWidth: .infinity, minHeight: 24)
                            .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 8) {
                Text("Custom").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                Stepper(value: $timer.customMinutes, in: 1...600) {
                    Text("\(timer.customMinutes) min").font(.system(size: 12, weight: .medium)).monospacedDigit()
                }
                .controlSize(.small)
                Spacer()
                Button("Start") { timer.start(seconds: TimeInterval(timer.customMinutes * 60)) }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .tint(.orange)
            }
        }
    }
}

struct RoundButton: View {
    let symbol: String
    var size: CGFloat = 26
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.42, weight: .bold))
                .frame(width: size, height: size)
                .background(Color.white.opacity(0.14), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}
