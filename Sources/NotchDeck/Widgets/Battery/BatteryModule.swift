import SwiftUI

/// Battery: a badge in the open island's header, and the charging animation
/// (a core transient the monitor triggers when power is connected).
final class BatteryModule: NotchModule {
    private let monitor: BatteryMonitor

    init(monitor: BatteryMonitor) { self.monitor = monitor }

    // The monitor has no stop: turning the module off hides the badge, as before.
    func start() { monitor.start() }

    func makeHeaderBadge() -> AnyView? {
        monitor.hasBattery ? AnyView(BatteryBadge(battery: monitor)) : nil
    }
}
