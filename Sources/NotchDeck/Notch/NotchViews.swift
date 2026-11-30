import SwiftUI
import UniformTypeIdentifiers

// MARK: - Shape

/// The island outline: concave "flare" at the top corners (so it melts into the
/// menu bar like the hardware notch) and rounded bottom corners.
/// The drawn body is inset by `topRadius` on each side.
struct NotchShape: Shape {
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topRadius, bottomRadius) }
        set { topRadius = newValue.first; bottomRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        let t = topRadius
        let b = max(0, min(bottomRadius, rect.height / 2, (rect.width - 2 * t) / 2))
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))
        p.addQuadCurve(to: CGPoint(x: rect.minX + t, y: rect.minY + t),
                       control: CGPoint(x: rect.minX + t, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX + t, y: rect.maxY - b))
        p.addQuadCurve(to: CGPoint(x: rect.minX + t + b, y: rect.maxY),
                       control: CGPoint(x: rect.minX + t, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - t - b, y: rect.maxY))
        p.addQuadCurve(to: CGPoint(x: rect.maxX - t, y: rect.maxY - b),
                       control: CGPoint(x: rect.maxX - t, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX - t, y: rect.minY + t))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY),
                       control: CGPoint(x: rect.maxX - t, y: rect.minY))
        p.closeSubpath()
        return p
    }
}

// MARK: - Root

struct NotchRootView: View {
    let vm: NotchViewModel

    var body: some View {
        let expanded = vm.isExpanded
        let size = expanded ? vm.expandedSize : vm.collapsedSize
        let topR: CGFloat = expanded ? 14 : 6
        let bottomR: CGFloat = expanded ? 26 : 10
        let shape = NotchShape(topRadius: topR, bottomRadius: bottomR)

        ZStack(alignment: .top) {
            Group {
                if expanded {
                    ExpandedView(vm: vm)
                        .transition(.asymmetric(
                            insertion: .opacity.animation(.easeOut(duration: 0.22).delay(0.08)),
                            removal: .opacity.animation(.easeIn(duration: 0.08))))
                } else {
                    CollapsedView(vm: vm)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, topR)
            .frame(width: size.width + topR * 2, height: size.height, alignment: .top)
            .background(shape.fill(Color.black))
            .clipShape(shape)
            .overlay {
                if vm.isDropTargeted {
                    shape.stroke(Color.accentColor.opacity(0.8), lineWidth: 2)
                }
            }
            .shadow(color: .black.opacity(expanded ? 0.45 : 0), radius: 14, y: 6)
            .onDrop(of: [UTType.fileURL], isTargeted: Binding(
                get: { vm.isDropTargeted },
                set: { vm.isDropTargeted = $0 })
            ) { providers in
                guard vm.isShelfEnabled else { return false }
                vm.tab = .module(.shelf)
                vm.shelf.add(providers: providers)
                return true
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.42, dampingFraction: 0.8), value: expanded)
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: vm.accessory)
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Collapsed

struct CollapsedView: View {
    let vm: NotchViewModel

    var body: some View {
        let side = vm.accessory.sideWidth
        HStack(spacing: 0) {
            leading
                .frame(width: side, height: vm.notchSize.height)
            Spacer(minLength: vm.notchSize.width)
            trailing
                .frame(width: side, height: vm.notchSize.height)
        }
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .foregroundStyle(.white)
        .frame(height: vm.notchSize.height)
    }

    @ViewBuilder private var leading: some View {
        switch vm.accessory {
        case .none:
            EmptyView()
        case .activity:
            vm.host.currentActivity?.leading
        case .charging:
            Image(systemName: "bolt.fill").foregroundStyle(.green)
        case .hud:
            Image(systemName: hudSymbol)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 20)
        case .recording:
            HStack(spacing: 4) {
                Circle().fill(Color.red).frame(width: 8, height: 8)
                Text("REC").foregroundStyle(.red)
            }
        case .macroPlaying:
            Image(systemName: "bolt.fill").foregroundStyle(.yellow)
        }
    }

    @ViewBuilder private var trailing: some View {
        switch vm.accessory {
        case .none:
            EmptyView()
        case .activity:
            vm.host.currentActivity?.trailing
        case .charging:
            if case .charging(let percent) = vm.transient {
                Text("\(percent)%").foregroundStyle(.green)
            }
        case .hud:
            LevelBar(level: hudLevel)
                .frame(width: 56, height: 5)
        case .recording:
            if case .recording(let started) = vm.macros.state {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let s = max(0, Int(context.date.timeIntervalSince(started)))
                    Text(String(format: "%d:%02d", s / 60, s % 60))
                        .monospacedDigit()
                        .foregroundStyle(.red)
                }
            }
        case .macroPlaying:
            if case let .playing(_, done, total, _) = vm.macros.state {
                Text("\(done)/\(total)")
                    .monospacedDigit()
                    .foregroundStyle(.yellow)
                    .minimumScaleFactor(0.6)
            }
        }
    }

    private var hudSymbol: String {
        switch vm.transient {
        case .volume(let level, let muted):
            if muted || level == 0 { return "speaker.slash.fill" }
            return level < 0.34 ? "speaker.wave.1.fill" : level < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
        case .brightness(let level):
            return level < 0.5 ? "sun.min.fill" : "sun.max.fill"
        default:
            return "circle"
        }
    }

    private var hudLevel: Double {
        switch vm.transient {
        case .volume(let level, let muted): muted ? 0 : Double(level)
        case .brightness(let level): Double(level)
        default: 0
        }
    }
}

// MARK: - Expanded

struct ExpandedView: View {
    let vm: NotchViewModel

    var body: some View {
        VStack(spacing: 0) {
            header
            content
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .foregroundStyle(.white)
    }

    private var header: some View {
        HStack(spacing: 0) {
            HStack(spacing: 2) {
                ForEach(vm.visibleTabs) { tab in
                    Button {
                        vm.tab = tab
                    } label: {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: 30, height: 22)
                            .background(vm.tab == tab ? Color.white.opacity(0.16) : .clear,
                                        in: RoundedRectangle(cornerRadius: 7))
                            .foregroundStyle(vm.tab == tab ? .white : .white.opacity(0.55))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(tab.title)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Color.clear.frame(width: vm.notchSize.width + 12)

            HStack(spacing: 10) {
                ForEach(vm.host.headerBadges, id: \.self) { id in
                    vm.host.module(id)?.makeHeaderBadge()
                }
                Button {
                    AppDelegate.shared?.showSettings()
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.6))
                }
                .buttonStyle(.plain)
                .help("Settings")
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .frame(height: vm.notchSize.height)
    }

    @ViewBuilder private var content: some View {
        switch vm.tab {
        case .home:
            HomeView(vm: vm)
        case .module(let id):
            vm.host.module(id)?.makeTabView()
        }
    }
}

struct HomeView: View {
    let vm: NotchViewModel

    var body: some View {
        let cards = vm.host.homeCards
        HStack(spacing: 12) {
            ForEach(cards, id: \.self) { id in
                vm.host.module(id)?.makeHomeCard()
                    .frame(maxWidth: .infinity)
            }
            if cards.isEmpty {
                Text("Turn on Calendar or Now Playing in Settings.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}
