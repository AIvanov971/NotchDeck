import Foundation
import Testing
@testable import NotchDeck

/// A throwaway UserDefaults suite; its name is also its persistent-domain name.
private struct TestDefaults {
    let name = "io.github.notchdeck.tests.\(UUID().uuidString)"
    let defaults: UserDefaults
    init() { defaults = UserDefaults(suiteName: name)! }
    func cleanUp() { defaults.removePersistentDomain(forName: name) }
    func settings() -> AppSettings { AppSettings(defaults: defaults, domain: name) }
    /// A module's switch as ModuleHost reads it (registered default: on).
    func enabled(_ id: ModuleID) -> Bool { defaults.bool(forKey: SettingsKeys.moduleEnabled(id)) }
}

@Suite("Settings v2 migration")
struct SettingsMigrationTests {
    @Test func freshInstallGetsDefaultsAndVersion2() {
        let t = TestDefaults(); defer { t.cleanUp() }
        let s = t.settings()
        #expect(t.defaults.integer(forKey: SettingsKeys.schemaVersion) == 2)
        #expect(t.enabled(.clipboard) && t.enabled(.timer) && t.enabled(.macros) && t.enabled(.hud))
        #expect(s.hoverDelay == 0.05)
        #expect(s.collapseDelay == 0.3)
        #expect(s.screenChoice == .builtIn)
        #expect(s.macroRecordHotkey == "Ctrl+Alt+R")
        // Nothing the user didn't choose is written as a v2 value.
        #expect(t.defaults.persistentDomain(forName: t.name)?.keys.sorted() == [SettingsKeys.schemaVersion])
    }

    @Test func movesEveryV1SettingToV2() {
        let t = TestDefaults(); defer { t.cleanUp() }
        let v1: [String: Any] = [
            "settings.widget.clipboard": false,
            "settings.widget.timer": false,
            "settings.widget.hud": false,
            "settings.widget.nowPlaying": true,
            "settings.hoverDelay": 0.2,
            "settings.collapseDelay": 1.25,
            "settings.screen": "main",
            "settings.liveActivities": false,
            "settings.macros.recordHotkey": "Ctrl+Alt+K",
            "settings.macros.playLastHotkey": "",
            "settings.macros.recordMouseMoves": false,
            "settings.updates.channel": "beta",
        ]
        for (key, value) in v1 { t.defaults.set(value, forKey: key) }

        let s = t.settings()
        #expect(!t.enabled(.clipboard))
        #expect(!t.enabled(.timer))
        #expect(!t.enabled(.hud))
        #expect(t.enabled(.nowPlaying) && t.enabled(.shelf) && t.enabled(.calendar))
        #expect(s.hoverDelay == 0.2)
        #expect(s.collapseDelay == 1.25)
        #expect(s.screenChoice == .main)
        #expect(!s.liveActivities)
        #expect(s.macroRecordHotkey == "Ctrl+Alt+K")
        #expect(s.macroPlayLastHotkey == "")
        #expect(!s.recordMouseMoves)

        #expect(t.defaults.object(forKey: "modules.clipboard.enabled") as? Bool == false)
        #expect(t.defaults.integer(forKey: SettingsKeys.openDelayMs) == 200)
        #expect(t.defaults.integer(forKey: SettingsKeys.closeDelayMs) == 1250)
        #expect(t.defaults.string(forKey: SettingsKeys.updatesChannel) == "beta")
    }

    @Test func keepsV1KeysForADowngrade() {
        let t = TestDefaults(); defer { t.cleanUp() }
        t.defaults.set(false, forKey: "settings.widget.shelf")
        t.defaults.set(0.4, forKey: "settings.hoverDelay")
        let s = t.settings()
        ModuleHost(registrations: [ModuleRegistration(ModuleCatalog.shelf) { _ in ShelfStub() }],
                   defaults: t.defaults).setEnabled(.shelf, true)
        s.hoverDelay = 0.1
        // v0.3.0 would still read the values from before the update.
        #expect(t.defaults.object(forKey: "settings.widget.shelf") as? Bool == false)
        #expect(t.defaults.double(forKey: "settings.hoverDelay") == 0.4)
        #expect(t.defaults.object(forKey: "modules.shelf.enabled") as? Bool == true)
        #expect(t.defaults.integer(forKey: SettingsKeys.openDelayMs) == 100)
    }

    @Test func runsOnlyOnce() {
        let t = TestDefaults(); defer { t.cleanUp() }
        t.defaults.set(false, forKey: "settings.widget.calendar")
        #expect(SettingsMigration.migrate(t.defaults, domain: t.name) == 1)
        t.defaults.set(true, forKey: "modules.calendar.enabled")     // changed in the new version
        t.defaults.set(false, forKey: "settings.widget.clipboard")   // e.g. after a downgrade
        #expect(SettingsMigration.migrate(t.defaults, domain: t.name) == 0)
        #expect(t.defaults.object(forKey: "modules.calendar.enabled") as? Bool == true)
        // Not stored (registered defaults are process-wide, so check the suite's own values).
        #expect(t.defaults.persistentDomain(forName: t.name)?["modules.clipboard.enabled"] == nil)
    }

    @Test func neverOverwritesAnExistingV2Value() {
        let t = TestDefaults(); defer { t.cleanUp() }
        t.defaults.set(false, forKey: "settings.widget.timer")
        t.defaults.set(true, forKey: "modules.timer.enabled")
        SettingsMigration.migrate(t.defaults, domain: t.name)
        #expect(t.defaults.object(forKey: "modules.timer.enabled") as? Bool == true)
    }

    @Test func skipsUnusableValues() {
        let t = TestDefaults(); defer { t.cleanUp() }
        t.defaults.set("fast", forKey: "settings.hoverDelay")
        t.defaults.set(-1.0, forKey: "settings.collapseDelay")
        let s = t.settings()
        #expect(t.defaults.object(forKey: SettingsKeys.openDelayMs) as? Int == 50)  // registered default
        #expect(s.hoverDelay == 0.05)
        #expect(s.collapseDelay == 0.3)
    }

    @Test func savesChangesUnderV2Keys() {
        let t = TestDefaults(); defer { t.cleanUp() }
        let s = t.settings()
        s.liveActivities = false
        s.collapseDelay = 0.75
        s.macroPlayLastHotkey = "Ctrl+Alt+L"
        let reloaded = t.settings()
        #expect(!reloaded.liveActivities)
        #expect(reloaded.collapseDelay == 0.75)
        #expect(reloaded.macroPlayLastHotkey == "Ctrl+Alt+L")
    }
}

/// A do-nothing module for tests that only need ModuleHost to save a switch.
private final class ShelfStub: NotchModule {}
