import SwiftUI
import AppKit
import Observation

/// Now Playing state for whatever app is playing media.
@Observable
final class NowPlayingModel {
    var info = NowPlayingInfo()
    private(set) var backendName = "Not started"

    @ObservationIgnored private var backend: NowPlayingBackend?

    func start() {
        guard backend == nil else { return }
        if let adapter = MediaRemoteAdapterBackend() {
            use(adapter)
        } else {
            NSLog("NotchDeck: mediaremote-adapter not bundled; using AppleScript backend")
            use(AppleScriptBackend())
        }
    }

    func stop() {
        backend?.stop()
        backend = nil
    }

    private func use(_ newBackend: NowPlayingBackend) {
        backend?.stop()
        backend = newBackend
        backendName = newBackend.name
        newBackend.start(onUpdate: { [weak self] info in
            self?.info = info
        }, onFailure: { [weak self] in
            guard let self, !(self.backend is AppleScriptBackend) else { return }
            self.use(AppleScriptBackend())
        })
    }

    func togglePlayPause() {
        backend?.send(.togglePlayPause)
        // Optimistic update so the button responds instantly.
        let elapsed = info.elapsed(at: Date())
        info.isPlaying.toggle()
        info.elapsed = elapsed
        info.timestamp = Date()
    }

    func next() { backend?.send(.nextTrack) }
    func previous() { backend?.send(.previousTrack) }

    func seek(to seconds: TimeInterval) {
        backend?.seek(to: seconds)
        info.elapsed = seconds
        info.timestamp = Date()
    }

    var appIcon: NSImage? {
        guard let id = info.bundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    func openPlayerApp() {
        guard let id = info.bundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }
}

struct NowPlayingWidget: View {
    let model: NowPlayingModel

    var body: some View {
        Card {
            if model.info.hasMedia {
                player
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "music.note")
                        .font(.system(size: 22))
                    Text("Nothing playing")
                        .font(.system(size: 12, weight: .medium))
                    Text("Play music in any app")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.45))
                }
                .foregroundStyle(.white.opacity(0.6))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var player: some View {
        HStack(alignment: .center, spacing: 12) {
            ArtworkView(image: model.info.artwork, size: 84, corner: 12)
                .overlay(alignment: .bottomTrailing) {
                    if let icon = model.appIcon {
                        Image(nsImage: icon)
                            .resizable()
                            .frame(width: 22, height: 22)
                            .offset(x: 6, y: 6)
                    }
                }
                .shadow(color: .black.opacity(0.4), radius: 6, y: 3)
                .onTapGesture { model.openPlayerApp() }
                .help("Open player")

            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.info.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(model.info.artist.isEmpty ? model.info.album : model.info.artist)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }

                ProgressScrubber(model: model)

                HStack(spacing: 18) {
                    Spacer(minLength: 0)
                    ControlButton(symbol: "backward.fill", size: 14) { model.previous() }
                    ControlButton(symbol: model.info.isPlaying ? "pause.fill" : "play.fill", size: 20) {
                        model.togglePlayPause()
                    }
                    ControlButton(symbol: "forward.fill", size: 14) { model.next() }
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }
}

private struct ControlButton: View {
    let symbol: String
    let size: CGFloat
    let action: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size + 14, height: size + 14)
                .background(Color.white.opacity(hovering ? 0.12 : 0), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct ProgressScrubber: View {
    let model: NowPlayingModel
    @ViewState private var dragValue: Double?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let duration = model.info.duration
            let elapsed = dragValue ?? model.info.elapsed(at: context.date)
            VStack(spacing: 2) {
                GeometryReader { geo in
                    let fraction = duration > 0 ? elapsed / duration : 0
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.18))
                        Capsule().fill(Color.white.opacity(0.85))
                            .frame(width: max(0, min(1, fraction)) * geo.size.width)
                    }
                    .frame(height: dragValue == nil ? 4 : 6)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard duration > 0 else { return }
                            dragValue = max(0, min(1, value.location.x / geo.size.width)) * duration
                        }
                        .onEnded { _ in
                            if let dragValue { model.seek(to: dragValue) }
                            dragValue = nil
                        })
                }
                .frame(height: 10)

                HStack {
                    Text(format(elapsed))
                    Spacer()
                    Text(duration > 0 ? "-" + format(max(0, duration - elapsed)) : "")
                }
                .font(.system(size: 9, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.45))
            }
        }
    }

    private func format(_ t: TimeInterval) -> String {
        let s = Int(t)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }
}
