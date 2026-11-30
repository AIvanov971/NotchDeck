import SwiftUI

/// Content a module shows beside the notch while the island is closed.
/// The host shows the one with the highest priority.
struct LiveActivity: Identifiable {
    let id: ModuleID
    let priority: Int
    /// Width of each side next to the notch.
    let sideWidth: CGFloat
    let leading: AnyView
    let trailing: AnyView
}

/// What a module may ask of the island. Filled in by whoever owns the window.
struct ModuleHostActions {
    var requestExpand: () -> Void = {}
    var openTab: (ModuleID) -> Void = { _ in }
}

/// Settings that belong to one module, stored as `modules.<id>.<name>`.
struct ModuleSettings {
    let moduleID: ModuleID
    let defaults: UserDefaults

    func key(_ name: String) -> String { SettingsKeys.module(moduleID, name) }

    func bool(_ name: String, default value: Bool) -> Bool {
        (defaults.object(forKey: key(name)) as? NSNumber)?.boolValue ?? value
    }
    func int(_ name: String, default value: Int) -> Int {
        (defaults.object(forKey: key(name)) as? NSNumber)?.intValue ?? value
    }
    func double(_ name: String, default value: Double) -> Double {
        (defaults.object(forKey: key(name)) as? NSNumber)?.doubleValue ?? value
    }
    func string(_ name: String, default value: String) -> String {
        defaults.string(forKey: key(name)) ?? value
    }
    func data(_ name: String) -> Data? { defaults.data(forKey: key(name)) }

    func set(_ value: Any?, for name: String) { defaults.set(value, forKey: key(name)) }
}

/// Everything a module gets from the host when it's created.
struct ModuleContext {
    let settings: ModuleSettings
    let actions: ModuleHostActions
}

/// A feature of the island (Now Playing, Shelf, Timer, …). The host creates a module
/// only while it's enabled, calls `start()`/`stop()`, and asks it for views by placement.
/// Make conforming classes `@Observable` so changes to `liveActivity` reach the island.
@MainActor
protocol NotchModule: AnyObject {
    static var descriptor: ModuleDescriptor { get }
    /// False when the module can't run on this Mac (e.g. it needs a newer macOS).
    static var isAvailable: Bool { get }

    init(context: ModuleContext)
    func start()
    func stop()

    var liveActivity: LiveActivity? { get }
    func makeTabView() -> AnyView?
    func makeHomeCard() -> AnyView?
    func makeHeaderBadge() -> AnyView?
    func makeSettingsView() -> AnyView?
}

extension NotchModule {
    static var isAvailable: Bool { true }
    var liveActivity: LiveActivity? { nil }
    func makeTabView() -> AnyView? { nil }
    func makeHomeCard() -> AnyView? { nil }
    func makeHeaderBadge() -> AnyView? { nil }
    func makeSettingsView() -> AnyView? { nil }
}
