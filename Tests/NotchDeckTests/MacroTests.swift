import Foundation
import Testing
@testable import NotchDeck

/// A macro exactly as the Windows version writes it (System.Text.Json, camelCase, .NET dates).
private let windowsJSON = """
{
  "id": "0f8c2a7d4b6e4e1f9a3b5c7d9e1f2a3b",
  "name": "Daily standup note",
  "hotkey": "Ctrl+Alt+1",
  "speed": 1.5,
  "repeatCount": 2,
  "loopUntilStopped": false,
  "createdAt": "2026-11-28T10:42:32.1234567+02:00",
  "steps": [
    { "type": "launch", "delayMs": 0, "target": "notepad.exe", "arguments": null },
    { "type": "wait", "delayMs": 800 },
    { "type": "text", "delayMs": 0, "text": "Yesterday:\\n- \\nToday:\\n- \\n" },
    { "type": "hotkey", "delayMs": 200, "keys": "Ctrl+S" },
    { "type": "key", "delayMs": 50, "vk": 65, "scan": 30, "extended": false, "down": true },
    { "delayMs": 40, "type": "key", "vk": 65, "scan": 30, "extended": false, "down": false },
    { "type": "move", "delayMs": 16, "x": 640, "y": 320 },
    { "type": "mouse", "delayMs": 80, "button": "Left", "down": true, "x": 640, "y": 320 },
    { "type": "mouse", "delayMs": 60, "button": "left", "down": false, "x": 640, "y": 320 },
    { "type": "wheel", "delayMs": 30, "delta": -120, "horizontal": false, "x": 640, "y": 320 }
  ]
}
"""

@Suite("Macro JSON")
struct MacroJSONTests {
    @Test func importsWindowsMacro() throws {
        let macros = try MacroSchema.fromJSON(Data(windowsJSON.utf8))
        #expect(macros.count == 1)
        let m = try #require(macros.first)
        #expect(m.name == "Daily standup note")
        #expect(m.hotkey == "Ctrl+Alt+1")
        #expect(m.speed == 1.5)
        #expect(m.repeatCount == 2)
        #expect(m.platform == nil)
        #expect(m.steps.count == 10)
        #expect(m.id != "0f8c2a7d4b6e4e1f9a3b5c7d9e1f2a3b") // imports get a fresh id
        #expect(m.steps[0].action == .launch(target: "notepad.exe", arguments: nil))
        #expect(m.steps[1].action == .wait && m.steps[1].delayMs == 800)
        #expect(m.steps[2].action == .text("Yesterday:\n- \nToday:\n- \n"))
        #expect(m.steps[3].action == .hotkey("Ctrl+S"))
        #expect(m.steps[4].action == .key(keyCode: nil, vk: 65, scan: 30, extended: false, down: true))
        #expect(m.steps[8].action == .mouse(button: .left, down: false, x: 640, y: 320))
        #expect(m.steps[9].action == .wheel(delta: -120, horizontal: false, x: 640, y: 320))
    }

    @Test func roundTripsThroughJSON() throws {
        var m = Macro()
        m.name = "Round trip"
        m.hotkey = "Ctrl+Alt+9"
        m.steps = [
            MacroStep(delayMs: 5, .key(keyCode: 0, vk: 0x41, scan: 0, extended: false, down: true)),
            MacroStep(delayMs: 6, .mouse(button: .x2, down: true, x: 1, y: 2)),
            MacroStep(delayMs: 7, .launch(target: "https://example.com", arguments: "--x")),
            MacroStep(delayMs: 8, .text("héllo ✨")),
        ]
        let data = try MacroSchema.toJSON(m)
        let decoded = try JSONDecoder().decode(Macro.self, from: data)
        #expect(decoded.steps.map(\.action) == m.steps.map(\.action))
        #expect(decoded.steps.map(\.delayMs) == [5, 6, 7, 8])
        #expect(decoded.id == m.id)
        #expect(abs(decoded.createdAt.timeIntervalSince(m.createdAt)) < 0.01)

        // Windows reads these exact field names.
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["id", "name", "hotkey", "speed", "repeatCount", "loopUntilStopped", "createdAt", "steps"] {
            #expect(object[key] != nil, "missing \(key)")
        }
        let step = try #require((object["steps"] as? [[String: Any]])?.first)
        #expect(step["type"] as? String == "key")
        #expect(step["vk"] as? Int == 0x41)
        #expect(step["keyCode"] as? Int == 0)
    }

    @Test func importsAnArrayOfMacros() throws {
        let json = "[\(windowsJSON), \(windowsJSON)]"
        let macros = try MacroSchema.fromJSON(Data(json.utf8))
        #expect(macros.count == 2)
        #expect(macros[0].id != macros[1].id)
    }

    @Test func rejectsBadInput() {
        #expect(throws: MacroSchemaError.self) {
            try MacroSchema.fromJSON(Data(#"{"name":"x","steps":[{"type":"hotkey","keys":"Ctrl+Nope"}]}"#.utf8))
        }
        #expect(throws: MacroSchemaError.self) {
            try MacroSchema.fromJSON(Data(#"{"name":"x","steps":[{"type":"launch","target":"  "}]}"#.utf8))
        }
        #expect(throws: MacroSchemaError.self) {
            try MacroSchema.fromJSON(Data(#"{"name":"x","steps":[{"type":"teleport"}]}"#.utf8))
        }
        #expect(throws: MacroSchemaError.self) {
            try MacroSchema.fromJSON(Data("not json".utf8))
        }
    }

    @Test func clampsValues() throws {
        let json = #"{"name":" ","speed":99,"repeatCount":0,"hotkey":"Bogus","steps":[{"type":"wait","delayMs":-5},{"type":"wait","delayMs":99999999}]}"#
        let m = try #require(try MacroSchema.fromJSON(Data(json.utf8)).first)
        #expect(m.name == "Untitled macro")
        #expect(m.speed == 10)
        #expect(m.repeatCount == 1)
        #expect(m.hotkey == nil)
        #expect(m.steps.map(\.delayMs) == [0, 3_600_000])
    }

    @Test func parsesDotNetDates() throws {
        let date = try #require(MacroDates.parse("2026-11-28T10:42:32.1234567+02:00"))
        let expected = try #require(MacroDates.parse("2026-11-28T08:42:32.123Z"))
        #expect(abs(date.timeIntervalSince(expected)) < 0.001)
        #expect(MacroDates.parse("2026-11-28T08:42:32Z") != nil)
        #expect(MacroDates.parse("yesterday") == nil)
    }
}

@Suite("Shortcuts and keys")
struct HotkeyTests {
    @Test func parsesWindowsAndMacNames() throws {
        let win = try #require(Hotkey.parse("Ctrl+Alt+R"))
        #expect(win.control && win.option && !win.shift && !win.command)
        #expect(win.key.keyCode == 15)
        #expect(win.symbols == "⌃⌥R")
        #expect(win.canonical == "Ctrl+Alt+R")

        let mac = try #require(Hotkey.parse("cmd + shift + f5"))
        #expect(mac.command && mac.shift)
        #expect(mac.key.name == "F5")
        #expect(mac.canonical == "Shift+Cmd+F5")

        #expect(Hotkey.parse("Win+E")?.command == true)
        #expect(Hotkey.parse("Ctrl+Enter")?.key.keyCode == 36)
        #expect(Hotkey.parse("Ctrl+Delete")?.key.keyCode == 117) // forward delete, as on Windows
    }

    @Test func rejectsInvalidShortcuts() {
        #expect(Hotkey.parse("") == nil)
        #expect(Hotkey.parse("Ctrl+Alt") == nil)       // no key
        #expect(Hotkey.parse("Ctrl+A+B") == nil)       // two keys
        #expect(Hotkey.parse("Ctrl+Shift") == nil)
        #expect(Hotkey.parse("Hyper+A") == nil)
    }

    @Test func mapsWindowsVirtualKeysToMacKeyCodes() {
        #expect(KeyCodes.macKeyCode(keyCode: nil, vk: 0x41) == 0)   // A
        #expect(KeyCodes.macKeyCode(keyCode: nil, vk: 0x5A) == 6)   // Z
        #expect(KeyCodes.macKeyCode(keyCode: nil, vk: 0x30) == 29)  // 0
        #expect(KeyCodes.macKeyCode(keyCode: nil, vk: 0x0D) == 36)  // Return
        #expect(KeyCodes.macKeyCode(keyCode: nil, vk: 0x70) == 122) // F1
        #expect(KeyCodes.macKeyCode(keyCode: nil, vk: 0x11) == 59)  // generic Ctrl
        #expect(KeyCodes.macKeyCode(keyCode: nil, vk: 0x5B) == 55)  // Win → Command
        #expect(KeyCodes.macKeyCode(keyCode: 12, vk: 0x41) == 12)   // macOS code wins
        #expect(KeyCodes.macKeyCode(keyCode: nil, vk: 0xFF) == nil)
    }

    @Test func everyKeyHasUniqueCodes() {
        #expect(Set(KeyCodes.all.map(\.keyCode)).count == KeyCodes.all.count)
        #expect(Set(KeyCodes.all.map(\.vk)).count == KeyCodes.all.count)
    }
}

@Suite("Recorder clean-up")
struct RecorderCleanUpTests {
    private func key(_ code: Int, _ down: Bool, _ delay: Int = 10) -> MacroStep {
        MacroStep(delayMs: delay, .key(keyCode: code, vk: KeyCodes.info(keyCode: code)?.vk ?? 0, scan: 0, extended: false, down: down))
    }

    @Test func dropsTrailingMovesAndStopShortcutModifiers() {
        let stop = Hotkey.parse("Ctrl+Alt+R")
        let steps = [
            key(0, true), key(0, false),                                       // typed "a"
            MacroStep(delayMs: 10, .move(x: 1, y: 1)),
            key(59, true, 30), key(58, true, 20),                              // ⌃⌥ pressed to stop
            MacroStep(delayMs: 10, .move(x: 2, y: 2)),
        ]
        let cleaned = MacroRecorder.cleanUp(steps, downKeys: [59, 58], downButtons: [], stopHotkey: stop)
        #expect(cleaned.count == 3)
        #expect(cleaned.last?.action == .move(x: 1, y: 1))
    }

    @Test func releasesHeldKeysAndButtons() {
        let steps = [
            key(56, true),                                                     // Shift held
            MacroStep(delayMs: 10, .mouse(button: .left, down: true, x: 50, y: 60)),
        ]
        let cleaned = MacroRecorder.cleanUp(steps, downKeys: [56], downButtons: [.left], stopHotkey: Hotkey.parse("Ctrl+Alt+R"))
        #expect(cleaned.count == 4)
        #expect(cleaned[2].action == .key(keyCode: 56, vk: 0xA0, scan: 0, extended: false, down: false))
        #expect(cleaned[3].action == .mouse(button: .left, down: false, x: 50, y: 60))
    }

    @Test func keepsTimelineWhenRemovingStopModifiers() {
        let steps = [key(59, true, 100), key(0, true, 50), key(0, false, 25)]
        let cleaned = MacroRecorder.cleanUp(steps, downKeys: [59], downButtons: [], stopHotkey: Hotkey.parse("Ctrl+Alt+R"))
        // ⌃ was pressed before "a" and never released: it's dropped, and its 100 ms move to "a".
        #expect(cleaned.map(\.delayMs) == [150, 25])
    }
}

@Suite("Macro library")
struct MacroStoreTests {
    @Test func savesLoadsAndDeletes() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("notchdeck-tests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = MacroStore(directory: dir)
        var a = Macro(); a.name = "A"; a.createdAt = Date(timeIntervalSince1970: 100)
        var b = Macro(); b.name = "B"; b.createdAt = Date(timeIntervalSince1970: 200)
        b.steps = [MacroStep(delayMs: 1, .wait)]
        try store.save(b)
        try store.save(a)
        try Data("garbage".utf8).write(to: dir.appendingPathComponent("broken.json"))
        #expect(store.loadAll().map(\.name) == ["A", "B"]) // sorted by date, broken file skipped
        store.delete(id: a.id)
        #expect(store.loadAll().map(\.name) == ["B"])
    }

    @Test func launcherReportsUnknownTargets() {
        #expect(Launcher.open("   ", arguments: nil) != nil)
        #expect(Launcher.open("definitely-not-an-app-\(UUID().uuidString)", arguments: nil) != nil)
    }
}
