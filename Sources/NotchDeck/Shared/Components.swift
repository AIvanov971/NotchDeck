import SwiftUI

/// SwiftUI's `State` used as a plain property wrapper.
/// On the macOS 27 SDK, `@State` resolves to a macro whose compiler plugin ships
/// only with Xcode, so the package would not build with the Command Line Tools.
/// Referring to the type through an alias picks the property wrapper instead.
/// Use `@ViewState` wherever you would write `@State`.
typealias ViewState<Value> = SwiftUI.State<Value>

/// Rounded translucent tile used by every widget.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct ArtworkView: View {
    let image: NSImage?
    var size: CGFloat
    var corner: CGFloat

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    LinearGradient(colors: [.purple.opacity(0.7), .blue.opacity(0.6)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: "music.note")
                        .font(.system(size: size * 0.42, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

/// Small animated bars shown next to the notch while audio plays.
struct WaveformView: View {
    var isAnimating: Bool
    private let bars = 4

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 12, paused: !isAnimating)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<bars, id: \.self) { i in
                    let phase = sin(t * (5 + Double(i) * 1.7) + Double(i))
                    Capsule()
                        .fill(Color.white.opacity(0.9))
                        .frame(width: 2.5)
                        .frame(maxHeight: .infinity)
                        .scaleEffect(y: isAnimating ? 0.35 + 0.65 * abs(phase) : 0.3, anchor: .center)
                }
            }
        }
    }
}

struct LevelBar: View {
    var level: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.2))
                Capsule().fill(Color.white)
                    .frame(width: max(0, min(1, level)) * geo.size.width)
            }
        }
        .animation(.easeOut(duration: 0.12), value: level)
    }
}

extension View {
    /// Section title used inside cards.
    func cardTitle() -> some View {
        self.font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white.opacity(0.55))
            .textCase(.uppercase)
    }
}
