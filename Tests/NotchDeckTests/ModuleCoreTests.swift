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

/// Fake modules for the host tests. Each records what happened to it.
@MainActor
private enum Log {
    static var events: [String] = []
}

@MainActor
private final class TabModule: NotchModule {
    static let descriptor = ModuleDescriptor(
        id: ModuleID("testTab"), displayName: "Tab", symbol: "square", placements: [.tab],
        permissions: [], defaultEnabled: true, legacyEnabledKey: nil)
    init(context: ModuleContext) {}
    func start() { Log.events.append("start testTab") }
    func stop() { Log.events.append("stop testTab") }
}

@MainActor
private final class CardModule: NotchModule {
    static let descriptor = ModuleDescriptor(
        id: ModuleID("testCard"), displayName: "Card", symbol: "square", placements: [.homeCard, .liveActivity],
        permissions: [], defaultEnabled: true, legacyEnabledKey: nil)
    static var priority = 1
    init(context: ModuleContext) {}
    func start() { Log.events.append("start testCard") }
    func stop() { Log.events.append("stop testCard") }
    var liveActivity: LiveActivity? {
        LiveActivity(id: Self.descriptor.id, priority: Self.priority, sideWidth: 40,
                     leading: AnyView(EmptyView()), trailing: AnyView(EmptyView()))
    }
}

@MainActor
private final class ActivityModule: NotchModule {
    static let descriptor = ModuleDescriptor(
        id: ModuleID("testActivity"), displayName: "Activity", symbol: "square", placements: [.tab, .liveActivity],
        permissions: [], defaultEnabled: false, legacyEnabledKey: nil)
    init(context: ModuleContext) {}
    func start() { Log.events.append("start testActivity") }
    func stop() { Log.events.append("stop testActivity") }
    var liveActivity: LiveActivity? {
        LiveActivity(id: Self.descriptor.id, priority: 5, sideWidth: 60,
                     leading: AnyView(EmptyView()), trailing: AnyView(EmptyView()))
    }
}

@MainActor
private final class UnavailableModule: NotchModule {
    static let descriptor = ModuleDescriptor(
        id: ModuleID("testUnavailable"), displayName: "Unavailable", symbol: "square", placements: [.tab],
        permissions: [], defaultEnabled: true, legacyEnabledKey: nil)
    static var isAvailable: Bool { false }
    init(context: ModuleContext) { Log.events.append("init testUnavailable") }
    func start() {}
    func stop() {}
}

@MainActor
@Suite("Module host", .serialized)
struct ModuleHostTests {
    private let suite = "io.github.notchdeck.tests.\(UUID().uuidString)"
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

    private func makeHost() -> ModuleHost {
        Log.events = []
        CardModule.priority = 1
        return ModuleHost(types: [TabModule.self, CardModule.self, ActivityModule.self, UnavailableModule.self],
                          defaults: defaults)
    }

    @Test func startsEnabledAvailableModulesInOrder() {
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = makeHost()
        host.start()
        #expect(Log.events == ["start testTab", "start testCard"])  // testActivity off by default; unavailable skipped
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
        #expect(Log.events.suffix(2) == ["start testActivity", "stop testTab"])
        #expect(host.visibleTabs == [ModuleID("testActivity")])
        #expect(defaults.object(forKey: "modules.testActivity.enabled") as? Bool == true)
        #expect(defaults.object(forKey: "modules.testTab.enabled") as? Bool == false)

        // A new host (next launch) reads the saved switches.
        let next = ModuleHost(types: [TabModule.self, ActivityModule.self], defaults: defaults)
        #expect(next.isEnabled(ModuleID("testActivity")))
        #expect(!next.isEnabled(ModuleID("testTab")))
    }

    @Test func switchesBeforeStartOnlySave() {
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = makeHost()
        host.setEnabled(ModuleID("testActivity"), true)
        #expect(Log.events.isEmpty)
        host.start()
        #expect(Log.events.contains("start testActivity"))
    }

    @Test func highestPriorityLiveActivityWins() {
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = makeHost()
        host.start()
        #expect(host.currentActivity?.id == ModuleID("testCard"))
        host.setEnabled(ModuleID("testActivity"), true)
        #expect(host.currentActivity?.id == ModuleID("testActivity"))  // priority 5 > 1
        CardModule.priority = 5
        #expect(host.currentActivity?.id == ModuleID("testCard"))      // tie: earlier module wins
    }

    @Test func stopStopsEverythingInReverseOrder() {
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = makeHost()
        host.start()
        host.stop()
        #expect(Log.events.suffix(2) == ["stop testCard", "stop testTab"])
        #expect(host.running.isEmpty)
        #expect(host.currentActivity == nil)
    }

    @Test func unavailableModuleIsNeverCreated() {
        defer { defaults.removePersistentDomain(forName: suite) }
        let host = makeHost()
        host.start()
        host.setEnabled(ModuleID("testUnavailable"), true)
        #expect(!Log.events.contains("init testUnavailable"))
        #expect(host.module(ModuleID("testUnavailable")) == nil)
    }
}
