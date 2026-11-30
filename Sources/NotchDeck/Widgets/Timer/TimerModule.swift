import SwiftUI

/// Timer: its own tab, and the countdown beside the notch while it runs.
final class TimerModule: NotchModule {
    /// Above Now Playing: a running countdown matters more than the music.
    static let livePriority = 20

    private let model: TimerModel

    init(model: TimerModel) { self.model = model }

    func makeTabView() -> AnyView? { AnyView(TimerWidget(timer: model)) }

    var liveActivity: LiveActivity? {
        guard model.isRunning else { return nil }
        return LiveActivity(
            id: .timer, priority: Self.livePriority, sideWidth: 64,
            leading: AnyView(Image(systemName: "timer").foregroundStyle(.orange)),
            trailing: AnyView(Text(model.remainingText).monospacedDigit().foregroundStyle(.orange)))
    }
}
