import SwiftUI

/// Now Playing: a Home card, and artwork + waveform beside the notch while music plays.
final class NowPlayingModule: NotchModule {
    /// Below the timer (the timer wins when both are active).
    static let livePriority = 10

    private let model: NowPlayingModel

    init(model: NowPlayingModel) { self.model = model }

    func start() { model.start() }
    func stop() { model.stop() }

    func makeHomeCard() -> AnyView? { AnyView(NowPlayingWidget(model: model)) }

    var liveActivity: LiveActivity? {
        guard model.info.isPlaying else { return nil }
        return LiveActivity(
            id: .nowPlaying, priority: Self.livePriority, sideWidth: 44,
            leading: AnyView(ArtworkView(image: model.info.artwork, size: 20, corner: 5)),
            trailing: AnyView(WaveformView(isAnimating: model.info.isPlaying).frame(width: 18, height: 14)))
    }
}
