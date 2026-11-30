import Foundation
import SwiftUI
import Testing
@testable import NotchDeck

// MARK: Catalog vs shared/modules.json

@Suite("Module catalog")
struct ModuleCatalogTests {
    private struct SharedModule: Decodable {
        let id: String
        let placements: [String]
        let platforms: [String]
        let legacyEnabledKey: [String: String]
    }
    private struct SharedFile: Decodable { let modules: [SharedModule] }

    private func shared() throws -> [SharedModule] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("shared/modules.json")
        return try JSONDecoder().decode(SharedFile.self, from: Data(contentsOf: url)).modules
    }

    @Test func matchesSharedModulesJSON() throws {
        let mac = try shared().filter { $0.platforms.contains("macos") }
        #expect(ModuleCatalog.all.map(\.id.rawValue) == mac.map(\.id), "same IDs in the same order")
        for (module, entry) in zip(ModuleCatalog.all, mac) {
            #expect(module.placements.names == entry.placements, "placements of \(entry.id)")
            #expect(module.legacyEnabledKey == entry.legacyEnabledKey["macos"], "legacy key of \(entry.id)")
        }
    }

    @Test func idsAreUnique() {
        #expect(Set(ModuleCatalog.all.map(\.id)).count == ModuleCatalog.all.count)
    }

    @Test func everyV1SwitchIsMigrated() {
        let migrated = Set(SettingsMigration.renames.map(\.old))
        for module in ModuleCatalog.all {
            if let key = module.legacyEnabledKey { #expect(migrated.contains(key), "\(key)") }
        }
    }
}

// MARK: Host

/// A fake module that records what happened to it.
private final class FakeModule: NotchModule {
    let id: String
    let log: Log
    var priority: Int?

    init(_ id: String, log: Log, priority: Int?) {
        self.id = id
        self.log = log
        self.priority = priority
    }

    func start() { log.events.append("start \(id)") }
    func stop() { log.events.append("stop \(id)") }
    var liveActivity: LiveActivity? {
        priority.map { LiveActivity(id: ModuleID(id), priority: $0, sideWidth: 40,
                                    leading: AnyView(EmptyView()), trailing: AnyView(EmptyView())) }
    }
}

private final class Log {
    var events: [String] = []
    var made: [String: FakeModule] = [:]
}

@Suite("Module host")
struct ModuleHostTests {
    private let suite = "io.github.notchdeck.tests.\(UUID().uuidString)"
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }
    private let log = Log()

    private func register(_ id: String, _ placements: ModulePlacement, on: Bool = true,
                          priority: Int? = nil, available: Bool = true) -> ModuleRegistration {
        let descriptor = ModuleDescriptor(id: ModuleID(id), displayName: id, symbol: "square",
                                          placements: placements, permissions: [],
                                          defaultEnabled: on, legacyEnabledKey: nil)
        let log = log
        return ModuleRegistration(descriptor, isAvailable: { available }) { _ in
            log.events.append("make \(id)")
            let module = FakeModule(id, log: log, priority: priority)
            log.made[id] = module
            return module
        }
    }

    private func makeHost() -> ModuleHost {
        ModuleHost(registrations: [
            register("testTab", .tab),
            register("testCard", [.homeCard, .liveActivity], priority: 1),
            register("testActivity", [.tab, .liveActivity], on: false, priority: 5),
            register("testUnavailable", .tab, available: false),
        ], defaults: defaults)
    }

    @Test func startsEnabledAvailableModulesInOrder() {
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = makeHost()
        host.start()
        #expect(log.events == ["make testTab", "start testTab", "make testCard", "start testCard"])
        #expect(host.visibleTabs == [ModuleID("testTab")])
        #expect(host.homeCards == [ModuleID("testCard")])
        #expect(host.headerBadges.isEmpty)
    }

    @Test func enablingAndDisablingStartsStopsAndSaves() {
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = makeHost()
        host.start()
        host.setEnabled(ModuleID("testActivity"), true)
        host.setEnabled(ModuleID("testTab"), false)
        #expect(log.events.suffix(3) == ["make testActivity", "start testActivity", "stop testTab"])
        #expect(host.visibleTabs == [ModuleID("testActivity")])
        #expect(defaults.object(forKey: "modules.testActivity.enabled") as? Bool == true)
        #expect(defaults.object(forKey: "modules.testTab.enabled") as? Bool == false)
        let next = makeHost()  // next launch reads the saved switches
        #expect(next.isEnabled(ModuleID("testActivity")))
        #expect(!next.isEnabled(ModuleID("testTab")))
    }

    @Test func switchesBeforeStartOnlySave() {
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = makeHost()
        host.setEnabled(ModuleID("testActivity"), true)
        #expect(log.events.isEmpty)
        host.start()
        #expect(log.events.contains("start testActivity"))
    }

    @Test func highestPriorityLiveActivityWins() {
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = makeHost()
        host.start()
        #expect(host.currentActivity?.id == ModuleID("testCard"))
        host.setEnabled(ModuleID("testActivity"), true)
        #expect(host.currentActivity?.id == ModuleID("testActivity"))  // priority 5 > 1
        log.made["testCard"]?.priority = 5
        #expect(host.currentActivity?.id == ModuleID("testCard"))      // tie: earlier module wins
    }

    @Test func stopStopsEverythingInReverseOrder() {
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = makeHost()
        host.start()
        host.stop()
        #expect(log.events.suffix(2) == ["stop testCard", "stop testTab"])
        #expect(host.running.isEmpty)
        #expect(host.currentActivity == nil)
    }

    @Test func unavailableModuleIsNeverCreated() {
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = makeHost()
        host.start()
        host.setEnabled(ModuleID("testUnavailable"), true)
        #expect(!log.events.contains("make testUnavailable"))
        #expect(host.module(ModuleID("testUnavailable")) == nil)
    }

    @Test func previewModeCreatesButNeverStarts() {
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = makeHost()
        host.start(startModules: false)
        #expect(log.events == ["make testTab", "make testCard"])
        #expect(host.visibleTabs == [ModuleID("testTab")])
        host.stop()
        #expect(log.events == ["make testTab", "make testCard"])
    }
}

// MARK: Settings

@Suite("Settings from the module list")
struct WidgetSettingsTests {
    @Test func groupsTheCatalogLikeTheOldHandWrittenTab() {
        let groups = WidgetSettings.groups(for: ModuleCatalog.all)
        #expect(groups.map(\.title) == ["Home", "Tabs", "System"])
        #expect(groups[0].modules.map(\.id) == [.nowPlaying, .calendar])
        #expect(groups[1].modules.map(\.id) == [.shelf, .clipboard, .macros, .timer])
        #expect(groups[2].modules.map(\.id) == [.battery, .hud])
    }

    @Test func anyNewModuleGetsASwitch() {
        let extra = ModuleDescriptor(id: ModuleID("teleprompter"), displayName: "Teleprompter", symbol: "text.bubble",
                                     placements: [.tab, .liveActivity], permissions: [.microphone],
                                     defaultEnabled: false, legacyEnabledKey: nil)
        let groups = WidgetSettings.groups(for: ModuleCatalog.all + [extra])
        #expect(groups.flatMap(\.modules).map(\.id).contains(ModuleID("teleprompter")))
        #expect(groups.flatMap(\.modules).count == ModuleCatalog.all.count + 1)
    }
}
