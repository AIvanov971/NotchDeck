import Foundation
import Observation

/// Runs the island's modules: creates and starts the enabled ones, stops the ones
/// turned off, and answers "which tabs / cards / badges / live activity now?".
///
/// The on/off state lives in `modules.<id>.enabled`, the same keys `AppSettings`
/// uses for its `show…` switches, so both always agree on what's stored.
@MainActor
@Observable
final class ModuleHost {
    /// Module types in display order (the order of `ModuleCatalog.all`).
    @ObservationIgnored let types: [any NotchModule.Type]
    @ObservationIgnored private let defaults: UserDefaults
    /// Set by the window owner before `start()`.
    @ObservationIgnored var actions = ModuleHostActions()

    private(set) var running: [ModuleID: any NotchModule] = [:]
    private var enabledIDs: Set<ModuleID>
    private var isStarted = false

    init(types: [any NotchModule.Type], defaults: UserDefaults = .standard) {
        self.types = types
        self.defaults = defaults
        enabledIDs = Set(types.compactMap { type in
            let key = SettingsKeys.moduleEnabled(type.descriptor.id)
            let on = (defaults.object(forKey: key) as? NSNumber)?.boolValue ?? type.descriptor.defaultEnabled
            return on ? type.descriptor.id : nil
        })
    }

    func isEnabled(_ id: ModuleID) -> Bool { enabledIDs.contains(id) }

    /// Turns a module on or off, saves it, and starts or stops it if the host runs.
    func setEnabled(_ id: ModuleID, _ on: Bool) {
        guard let type = type(for: id) else { return }
        defaults.set(on, forKey: SettingsKeys.moduleEnabled(id))
        if on { enabledIDs.insert(id) } else { enabledIDs.remove(id) }
        guard isStarted else { return }
        if on { launch(type) } else { shutDown(id) }
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        for type in types where enabledIDs.contains(type.descriptor.id) { launch(type) }
    }

    func stop() {
        for type in types.reversed() { shutDown(type.descriptor.id) }
        isStarted = false
    }

    func module(_ id: ModuleID) -> (any NotchModule)? { running[id] }

    var visibleTabs: [ModuleID] { runningIDs(with: .tab) }
    var homeCards: [ModuleID] { runningIDs(with: .homeCard) }
    var headerBadges: [ModuleID] { runningIDs(with: .headerBadge) }

    /// The running module's live activity with the highest priority; on a tie, the
    /// module that comes first in display order wins.
    var currentActivity: LiveActivity? {
        var best: LiveActivity?
        for type in types {
            guard let activity = running[type.descriptor.id]?.liveActivity else { continue }
            if best == nil || activity.priority > best!.priority { best = activity }
        }
        return best
    }

    // MARK: Private

    private func type(for id: ModuleID) -> (any NotchModule.Type)? {
        types.first { $0.descriptor.id == id }
    }

    private func runningIDs(with placement: ModulePlacement) -> [ModuleID] {
        // A plain closure on purpose: `types.map(\.descriptor)` (a key path on an
        // existential metatype) crashes the Swift 6.4 compiler in SILGen.
        types.compactMap { type -> ModuleID? in
            let descriptor = type.descriptor
            return descriptor.placements.contains(placement) && running[descriptor.id] != nil ? descriptor.id : nil
        }
    }

    private func launch(_ type: any NotchModule.Type) {
        let id = type.descriptor.id
        guard running[id] == nil, type.isAvailable else { return }
        let module = type.init(context: ModuleContext(
            settings: ModuleSettings(moduleID: id, defaults: defaults), actions: actions))
        running[id] = module
        module.start()
    }

    private func shutDown(_ id: ModuleID) {
        guard let module = running.removeValue(forKey: id) else { return }
        module.stop()
    }
}
