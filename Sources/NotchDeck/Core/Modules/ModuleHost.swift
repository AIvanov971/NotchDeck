import Foundation
import Observation

/// Runs the island's modules: creates and starts the enabled ones, stops the ones
/// turned off, and answers "which tabs / cards / badges / live activity now?".
///
/// The on/off state lives in `modules.<id>.enabled`. Mirrors ModuleHost.cs on Windows.
@Observable
final class ModuleHost {
    /// In display order (the order of `ModuleCatalog.all`).
    @ObservationIgnored let registrations: [ModuleRegistration]
    @ObservationIgnored private let defaults: UserDefaults
    /// Set by the window owner before `start()`.
    @ObservationIgnored var actions = ModuleHostActions()

    private(set) var running: [ModuleID: any NotchModule] = [:]
    private var enabledIDs: Set<ModuleID>
    private var isStarted = false
    /// False while rendering previews: modules are created (for their views) but not started.
    @ObservationIgnored private var startsModules = true

    init(registrations: [ModuleRegistration], defaults: UserDefaults = .standard) {
        self.registrations = registrations
        self.defaults = defaults
        enabledIDs = Set(registrations.compactMap { registration in
            let id = registration.descriptor.id
            let stored = (defaults.object(forKey: SettingsKeys.moduleEnabled(id)) as? NSNumber)?.boolValue
            return stored ?? registration.descriptor.defaultEnabled ? id : nil
        })
    }

    func isEnabled(_ id: ModuleID) -> Bool { enabledIDs.contains(id) }
    func isRunning(_ id: ModuleID) -> Bool { running[id] != nil }

    /// Turns a module on or off, saves it, and starts or stops it if the host runs.
    func setEnabled(_ id: ModuleID, _ on: Bool) {
        guard let registration = registration(for: id) else { return }
        defaults.set(on, forKey: SettingsKeys.moduleEnabled(id))
        if on { enabledIDs.insert(id) } else { enabledIDs.remove(id) }
        guard isStarted else { return }
        if on { launch(registration) } else { shutDown(id) }
    }

    /// Creates and starts the enabled modules. With `startModules: false` (previews)
    /// the modules are created for their views but never started.
    func start(startModules: Bool = true) {
        guard !isStarted else { return }
        isStarted = true
        startsModules = startModules
        for registration in registrations where enabledIDs.contains(registration.descriptor.id) {
            launch(registration)
        }
    }

    func stop() {
        for registration in registrations.reversed() { shutDown(registration.descriptor.id) }
        isStarted = false
    }

    func module(_ id: ModuleID) -> (any NotchModule)? { running[id] }

    func descriptor(_ id: ModuleID) -> ModuleDescriptor? { registration(for: id)?.descriptor }

    var visibleTabs: [ModuleID] { runningIDs(with: .tab) }
    var homeCards: [ModuleID] { runningIDs(with: .homeCard) }
    var headerBadges: [ModuleID] { runningIDs(with: .headerBadge) }

    /// The running module's live activity with the highest priority; on a tie, the
    /// module that comes first in display order wins.
    var currentActivity: LiveActivity? {
        var best: LiveActivity?
        for registration in registrations {
            guard let activity = running[registration.descriptor.id]?.liveActivity else { continue }
            if best == nil || activity.priority > best!.priority { best = activity }
        }
        return best
    }

    // MARK: Private

    private func registration(for id: ModuleID) -> ModuleRegistration? {
        registrations.first { $0.descriptor.id == id }
    }

    private func runningIDs(with placement: ModulePlacement) -> [ModuleID] {
        registrations.compactMap { registration -> ModuleID? in
            let descriptor = registration.descriptor
            return descriptor.placements.contains(placement) && running[descriptor.id] != nil ? descriptor.id : nil
        }
    }

    private func launch(_ registration: ModuleRegistration) {
        let id = registration.descriptor.id
        guard running[id] == nil, registration.isAvailable() else { return }
        let module = registration.make(ModuleContext(
            settings: ModuleSettings(moduleID: id, defaults: defaults), actions: actions))
        running[id] = module
        if startsModules { module.start() }
    }

    private func shutDown(_ id: ModuleID) {
        guard let module = running.removeValue(forKey: id) else { return }
        if startsModules { module.stop() }
    }
}
