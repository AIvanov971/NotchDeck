import SwiftUI
import IOKit.ps
import Observation

/// Battery level and charging state from IOKit power-source notifications.
@Observable
final class BatteryMonitor {
    private(set) var percent = 100
    private(set) var isCharging = false
    private(set) var isPluggedIn = false
    private(set) var hasBattery = false
    /// Minutes until empty (on battery) or full (charging); nil while macOS is still estimating.
    private(set) var minutesRemaining: Int?

    @ObservationIgnored var onPowerConnected: ((Int) -> Void)?
    @ObservationIgnored private var runLoopSource: CFRunLoopSource?
    @ObservationIgnored private var started = false

    func start() {
        guard !started else { return }
        started = true
        update(notify: false)
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let monitor = Unmanaged<BatteryMonitor>.fromOpaque(context).takeUnretainedValue()
            DispatchQueue.main.async { monitor.update(notify: true) }
        }, context)?.takeRetainedValue() else { return }
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
    }

    private func update(notify: Bool) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }

        for source in list {
            guard let desc = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }

            let current = desc[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = desc[kIOPSMaxCapacityKey] as? Int ?? 100
            let wasPlugged = isPluggedIn

            hasBattery = true
            percent = max > 0 ? Int((Double(current) / Double(max) * 100).rounded()) : current
            isCharging = desc[kIOPSIsChargingKey] as? Bool ?? false
            isPluggedIn = (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue

            let minutes = isCharging ? desc[kIOPSTimeToFullChargeKey] as? Int : desc[kIOPSTimeToEmptyKey] as? Int
            minutesRemaining = (minutes ?? -1) > 0 ? minutes : nil

            if notify && isPluggedIn && !wasPlugged {
                onPowerConnected?(percent)
            }
            return
        }
        hasBattery = false
    }

    var symbolName: String {
        if isCharging || isPluggedIn { return "battery.100percent.bolt" }
        switch percent {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    var color: Color {
        if isCharging || isPluggedIn { return .green }
        return percent <= 20 ? .red : .white
    }

    var remainingText: String? {
        guard let minutesRemaining else { return nil }
        let h = minutesRemaining / 60, m = minutesRemaining % 60
        let time = h > 0 ? "\(h)h \(m)m" : "\(m)m"
        return isCharging ? "\(time) to full" : "\(time) left"
    }
}

/// Compact battery indicator for the expanded header.
struct BatteryBadge: View {
    let battery: BatteryMonitor

    var body: some View {
        HStack(spacing: 4) {
            Text("\(battery.percent)%")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
            Image(systemName: battery.symbolName)
                .font(.system(size: 13))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(battery.color)
        }
        .foregroundStyle(.white.opacity(0.85))
        .help(battery.remainingText ?? (battery.isPluggedIn ? "On power adapter" : "On battery"))
    }
}
