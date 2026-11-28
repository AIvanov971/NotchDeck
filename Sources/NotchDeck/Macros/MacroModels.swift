import Foundation
import CoreGraphics
import Carbon.HIToolbox

// MARK: - Steps

/// Mouse buttons, spelled as in the Windows version's JSON.
enum PointerButton: String, Codable, CaseIterable {
    case left = "Left", right = "Right", middle = "Middle", x1 = "X1", x2 = "X2"

    init?(json: String) {
        guard let match = PointerButton.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(json) == .orderedSame })
        else { return nil }
        self = match
    }

    /// CGEvent button number (0 left, 1 right, 2 middle, 3/4 side buttons).
    var buttonNumber: Int64 {
        switch self {
        case .left: 0
        case .right: 1
        case .middle: 2
        case .x1: 3
        case .x2: 4
        }
    }

    init(buttonNumber: Int64) {
        switch buttonNumber {
        case 0: self = .left
        case 1: self = .right
        case 3: self = .x1
        case 4: self = .x2
        default: self = .middle
        }
    }
}

/// What a step does. Raw input (key, move, mouse, wheel) comes from the recorder;
/// the semantic steps (text, hotkey, launch, wait) are written by hand or, later, by AI.
enum StepAction: Equatable {
    /// `keyCode` is the macOS virtual key code; `vk` the Windows virtual key. Either may be
    /// missing in imported files, so playback maps one to the other when needed.
    case key(keyCode: Int?, vk: Int, scan: Int, extended: Bool, down: Bool)
    /// Global screen position. On macOS: points, origin at the top-left of the main display.
    case move(x: Int, y: Int)
    case mouse(button: PointerButton, down: Bool, x: Int, y: Int)
    /// 120 = one notch; positive is up/right.
    case wheel(delta: Int, horizontal: Bool, x: Int, y: Int)
    case text(String)
    case hotkey(String)
    case launch(target: String, arguments: String?)
    case wait
}

struct MacroStep: Identifiable, Equatable {
    var id = UUID()
    var delayMs: Int
    var action: StepAction

    init(delayMs: Int = 0, _ action: StepAction) {
        self.delayMs = delayMs
        self.action = action
    }

    var kind: String {
        switch action {
        case .key: "Key"
        case .move: "Move"
        case .mouse: "Mouse"
        case .wheel: "Wheel"
        case .text: "Type"
        case .hotkey: "Shortcut"
        case .launch: "Open"
        case .wait: "Wait"
        }
    }

    var isSemantic: Bool {
        switch action {
        case .text, .hotkey, .launch, .wait: true
        default: false
        }
    }

    var description: String {
        switch action {
        case let .key(keyCode, vk, _, _, down):
            let name = KeyCodes.info(keyCode: keyCode, vk: vk)?.name ?? "Key \(keyCode ?? vk)"
            return "\(name) \(down ? "down" : "up")"
        case let .move(x, y):
            return "to \(x), \(y)"
        case let .mouse(button, down, x, y):
            return "\(button.rawValue) \(down ? "down" : "up") at \(x), \(y)"
        case let .wheel(delta, horizontal, x, y):
            let dir = horizontal ? (delta > 0 ? "right" : "left") : (delta > 0 ? "up" : "down")
            let notches = Double(abs(delta)) / 120
            return "\(dir) \(notches.formatted(.number.precision(.fractionLength(0...1)))) notch(es) at \(x), \(y)"
        case let .text(text):
            return text.count > 60 ? "\"\(text.prefix(60))…\"" : "\"\(text)\""
        case let .hotkey(keys):
            return Hotkey.parse(keys)?.symbols ?? keys
        case let .launch(target, arguments):
            return (arguments?.isEmpty ?? true) ? target : "\(target) \(arguments!)"
        case .wait:
            return "\(delayMs) ms"
        }
    }
}

extension MacroStep: Codable {
    private enum CodingKeys: String, CodingKey {
        case type, delayMs, keyCode, vk, scan, extended, down, x, y, button, delta, horizontal, text, keys, target, arguments
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        delayMs = try c.decodeIfPresent(Int.self, forKey: .delayMs) ?? 0
        let type = try c.decode(String.self, forKey: .type)
        func int(_ key: CodingKeys) throws -> Int { try c.decodeIfPresent(Int.self, forKey: key) ?? 0 }
        func bool(_ key: CodingKeys, _ fallback: Bool = false) throws -> Bool {
            try c.decodeIfPresent(Bool.self, forKey: key) ?? fallback
        }

        switch type.lowercased() {
        case "key":
            action = .key(keyCode: try c.decodeIfPresent(Int.self, forKey: .keyCode),
                          vk: try int(.vk), scan: try int(.scan),
                          extended: try bool(.extended), down: try bool(.down, true))
        case "move":
            action = .move(x: try int(.x), y: try int(.y))
        case "mouse":
            let name = try c.decodeIfPresent(String.self, forKey: .button) ?? "Left"
            guard let button = PointerButton(json: name) else {
                throw DecodingError.dataCorruptedError(forKey: .button, in: c, debugDescription: "Unknown mouse button \"\(name)\"")
            }
            action = .mouse(button: button, down: try bool(.down, true), x: try int(.x), y: try int(.y))
        case "wheel":
            action = .wheel(delta: try int(.delta), horizontal: try bool(.horizontal), x: try int(.x), y: try int(.y))
        case "text":
            action = .text(try c.decodeIfPresent(String.self, forKey: .text) ?? "")
        case "hotkey":
            action = .hotkey(try c.decodeIfPresent(String.self, forKey: .keys) ?? "")
        case "launch":
            action = .launch(target: try c.decodeIfPresent(String.self, forKey: .target) ?? "",
                             arguments: try c.decodeIfPresent(String.self, forKey: .arguments))
        case "wait":
            action = .wait
        default:
            throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown step type \"\(type)\"")
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch action {
        case let .key(keyCode, vk, scan, extended, down):
            try c.encode("key", forKey: .type)
            try c.encode(delayMs, forKey: .delayMs)
            try c.encode(vk, forKey: .vk)
            try c.encode(scan, forKey: .scan)
            try c.encode(extended, forKey: .extended)
            try c.encode(down, forKey: .down)
            try c.encodeIfPresent(keyCode, forKey: .keyCode)
        case let .move(x, y):
            try c.encode("move", forKey: .type)
            try c.encode(delayMs, forKey: .delayMs)
            try c.encode(x, forKey: .x)
            try c.encode(y, forKey: .y)
        case let .mouse(button, down, x, y):
            try c.encode("mouse", forKey: .type)
            try c.encode(delayMs, forKey: .delayMs)
            try c.encode(button.rawValue, forKey: .button)
            try c.encode(down, forKey: .down)
            try c.encode(x, forKey: .x)
            try c.encode(y, forKey: .y)
        case let .wheel(delta, horizontal, x, y):
            try c.encode("wheel", forKey: .type)
            try c.encode(delayMs, forKey: .delayMs)
            try c.encode(delta, forKey: .delta)
            try c.encode(horizontal, forKey: .horizontal)
            try c.encode(x, forKey: .x)
            try c.encode(y, forKey: .y)
        case let .text(text):
            try c.encode("text", forKey: .type)
            try c.encode(delayMs, forKey: .delayMs)
            try c.encode(text, forKey: .text)
        case let .hotkey(keys):
            try c.encode("hotkey", forKey: .type)
            try c.encode(delayMs, forKey: .delayMs)
            try c.encode(keys, forKey: .keys)
        case let .launch(target, arguments):
            try c.encode("launch", forKey: .type)
            try c.encode(delayMs, forKey: .delayMs)
            try c.encode(target, forKey: .target)
            try c.encodeIfPresent(arguments, forKey: .arguments)
        case .wait:
            try c.encode("wait", forKey: .type)
            try c.encode(delayMs, forKey: .delayMs)
        }
    }
}

// MARK: - Macro

struct Macro: Identifiable, Equatable {
    var id = Macro.newID()
    var name = "New macro"
    /// Optional global shortcut that plays this macro, e.g. "Ctrl+Alt+1".
    var hotkey: String?
    var speed = 1.0
    var repeatCount = 1
    var loopUntilStopped = false
    var createdAt = Date()
    /// Which system recorded it ("macos" / absent for Windows). Coordinates differ between them.
    var platform: String? = "macos"
    var steps: [MacroStep] = []

    static func newID() -> String { UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased() }

    var duration: TimeInterval {
        steps.reduce(0.0) { $0 + Double(max(0, $1.delayMs)) } / 1000 / max(speed, 0.1)
    }

    var summary: String {
        let d = duration
        let time = d >= 60 ? "\(Int(d) / 60)m \(Int(d) % 60)s" : String(format: "%.1fs", d)
        return "\(steps.count) steps · \(time)"
    }
}

extension Macro: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, name, hotkey, speed, repeatCount, loopUntilStopped, createdAt, platform, steps
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? Macro.newID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Untitled macro"
        hotkey = try c.decodeIfPresent(String.self, forKey: .hotkey)
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1
        repeatCount = try c.decodeIfPresent(Int.self, forKey: .repeatCount) ?? 1
        loopUntilStopped = try c.decodeIfPresent(Bool.self, forKey: .loopUntilStopped) ?? false
        createdAt = MacroDates.parse(try c.decodeIfPresent(String.self, forKey: .createdAt)) ?? Date()
        platform = try c.decodeIfPresent(String.self, forKey: .platform)
        steps = try c.decodeIfPresent([MacroStep].self, forKey: .steps) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(hotkey, forKey: .hotkey)
        try c.encode(speed, forKey: .speed)
        try c.encode(repeatCount, forKey: .repeatCount)
        try c.encode(loopUntilStopped, forKey: .loopUntilStopped)
        try c.encode(MacroDates.format(createdAt), forKey: .createdAt)
        try c.encodeIfPresent(platform, forKey: .platform)
        try c.encode(steps, forKey: .steps)
    }
}

/// ISO 8601 dates. The Windows version writes .NET `DateTimeOffset` values with
/// seven fractional digits, which `ISO8601DateFormatter` cannot read, so those are trimmed.
enum MacroDates {
    static func format(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }

    static func parse(_ string: String?) -> Date? {
        guard var string else { return nil }
        if let dot = string.firstIndex(of: "."),
           let end = string[dot...].firstIndex(where: { $0 == "Z" || $0 == "+" || $0 == "-" }) {
            let digits = string[string.index(after: dot)..<end]
            string.replaceSubrange(dot..<end, with: "." + digits.prefix(3).padding(toLength: 3, withPad: "0", startingAt: 0))
        }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = f.date(from: string) { return date }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: string)
    }
}

// MARK: - Schema (import / export / validation)

enum MacroSchemaError: LocalizedError {
    case invalid(String)
    var errorDescription: String? {
        if case let .invalid(message) = self { return message }
        return nil
    }
}

enum MacroSchema {
    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        return e
    }

    static func toJSON(_ macro: Macro) throws -> Data { try encoder.encode(macro) }

    /// Parses one macro, or an array of macros, and validates them.
    /// Imported macros always get a fresh id and creation time.
    static func fromJSON(_ data: Data) throws -> [Macro] {
        let decoder = JSONDecoder()
        var macros: [Macro]
        do {
            if isArray(data) {
                macros = try decoder.decode([Macro].self, from: data)
            } else {
                macros = [try decoder.decode(Macro.self, from: data)]
            }
        } catch {
            throw MacroSchemaError.invalid("This isn't a NotchDeck macro: \(describe(error))")
        }
        return try macros.map { macro in
            var m = try validate(macro)
            m.id = Macro.newID()
            m.createdAt = Date()
            return m
        }
    }

    /// Clamps values and rejects steps that can't run.
    static func validate(_ macro: Macro) throws -> Macro {
        var m = macro
        if m.name.trimmingCharacters(in: .whitespaces).isEmpty { m.name = "Untitled macro" }
        m.speed = min(max(m.speed, 0.1), 10)
        m.repeatCount = min(max(m.repeatCount, 1), 10_000)
        for i in m.steps.indices {
            m.steps[i].delayMs = min(max(m.steps[i].delayMs, 0), 3_600_000)
            switch m.steps[i].action {
            case let .hotkey(keys) where Hotkey.parse(keys) == nil:
                throw MacroSchemaError.invalid("Step \(i + 1): \"\(keys)\" isn't a valid shortcut.")
            case let .launch(target, _) where target.trimmingCharacters(in: .whitespaces).isEmpty:
                throw MacroSchemaError.invalid("Step \(i + 1): an open step needs a target.")
            default:
                break
            }
        }
        if let hotkey = m.hotkey {
            m.hotkey = Hotkey.parse(hotkey)?.canonical
        }
        return m
    }

    private static func isArray(_ data: Data) -> Bool {
        data.first(where: { !($0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09) }) == UInt8(ascii: "[")
    }

    private static func describe(_ error: Error) -> String {
        switch error {
        case let DecodingError.dataCorrupted(ctx), let DecodingError.typeMismatch(_, ctx),
             let DecodingError.valueNotFound(_, ctx), let DecodingError.keyNotFound(_, ctx):
            return ctx.debugDescription
        default:
            return error.localizedDescription
        }
    }
}

// MARK: - Keys

struct KeyInfo {
    let name: String
    let keyCode: Int
    let vk: Int
    var aliases: [String] = []
}

/// macOS key codes ↔ Windows virtual keys, plus the names used in shortcuts.
/// Names follow the Windows version ("Delete" is forward delete, "Backspace" erases left).
enum KeyCodes {
    static let all: [KeyInfo] = {
        var keys: [KeyInfo] = []
        let letters: [(String, Int)] = [
            ("A", 0), ("B", 11), ("C", 8), ("D", 2), ("E", 14), ("F", 3), ("G", 5), ("H", 4), ("I", 34),
            ("J", 38), ("K", 40), ("L", 37), ("M", 46), ("N", 45), ("O", 31), ("P", 35), ("Q", 12), ("R", 15),
            ("S", 1), ("T", 17), ("U", 32), ("V", 9), ("W", 13), ("X", 7), ("Y", 16), ("Z", 6),
        ]
        for (name, code) in letters {
            keys.append(KeyInfo(name: name, keyCode: code, vk: Int(name.unicodeScalars.first!.value)))
        }
        let digits = [29, 18, 19, 20, 21, 23, 22, 26, 28, 25]
        for (n, code) in digits.enumerated() {
            keys.append(KeyInfo(name: "\(n)", keyCode: code, vk: 0x30 + n))
        }
        let functionKeys = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111]
        for (i, code) in functionKeys.enumerated() {
            keys.append(KeyInfo(name: "F\(i + 1)", keyCode: code, vk: 0x70 + i))
        }
        keys += [
            KeyInfo(name: "Return", keyCode: 36, vk: 0x0D, aliases: ["enter"]),
            KeyInfo(name: "Tab", keyCode: 48, vk: 0x09),
            KeyInfo(name: "Space", keyCode: 49, vk: 0x20),
            KeyInfo(name: "Backspace", keyCode: 51, vk: 0x08, aliases: ["back"]),
            KeyInfo(name: "Escape", keyCode: 53, vk: 0x1B, aliases: ["esc"]),
            KeyInfo(name: "Delete", keyCode: 117, vk: 0x2E, aliases: ["del", "forwarddelete"]),
            KeyInfo(name: "Insert", keyCode: 114, vk: 0x2D, aliases: ["ins", "help"]),
            KeyInfo(name: "Home", keyCode: 115, vk: 0x24),
            KeyInfo(name: "End", keyCode: 119, vk: 0x23),
            KeyInfo(name: "PageUp", keyCode: 116, vk: 0x21, aliases: ["pgup", "prior"]),
            KeyInfo(name: "PageDown", keyCode: 121, vk: 0x22, aliases: ["pgdn", "next"]),
            KeyInfo(name: "Left", keyCode: 123, vk: 0x25),
            KeyInfo(name: "Right", keyCode: 124, vk: 0x27),
            KeyInfo(name: "Down", keyCode: 125, vk: 0x28),
            KeyInfo(name: "Up", keyCode: 126, vk: 0x26),
            KeyInfo(name: "Minus", keyCode: 27, vk: 0xBD, aliases: ["-"]),
            KeyInfo(name: "Equals", keyCode: 24, vk: 0xBB, aliases: ["=", "plus"]),
            KeyInfo(name: "LeftBracket", keyCode: 33, vk: 0xDB, aliases: ["["]),
            KeyInfo(name: "RightBracket", keyCode: 30, vk: 0xDD, aliases: ["]"]),
            KeyInfo(name: "Backslash", keyCode: 42, vk: 0xDC, aliases: ["\\"]),
            KeyInfo(name: "Semicolon", keyCode: 41, vk: 0xBA, aliases: [";"]),
            KeyInfo(name: "Quote", keyCode: 39, vk: 0xDE, aliases: ["'"]),
            KeyInfo(name: "Comma", keyCode: 43, vk: 0xBC, aliases: [","]),
            KeyInfo(name: "Period", keyCode: 47, vk: 0xBE, aliases: ["."]),
            KeyInfo(name: "Slash", keyCode: 44, vk: 0xBF, aliases: ["/"]),
            KeyInfo(name: "Grave", keyCode: 50, vk: 0xC0, aliases: ["`", "backquote"]),
            // Modifiers (as raw keys in recordings).
            KeyInfo(name: "Shift", keyCode: 56, vk: 0xA0),
            KeyInfo(name: "RightShift", keyCode: 60, vk: 0xA1),
            KeyInfo(name: "Control", keyCode: 59, vk: 0xA2),
            KeyInfo(name: "RightControl", keyCode: 62, vk: 0xA3),
            KeyInfo(name: "Option", keyCode: 58, vk: 0xA4),
            KeyInfo(name: "RightOption", keyCode: 61, vk: 0xA5),
            KeyInfo(name: "Command", keyCode: 55, vk: 0x5B),
            KeyInfo(name: "RightCommand", keyCode: 54, vk: 0x5C),
            KeyInfo(name: "CapsLock", keyCode: 57, vk: 0x14),
        ]
        return keys
    }()

    private static let byName: [String: KeyInfo] = {
        var map: [String: KeyInfo] = [:]
        for key in all {
            map[key.name.lowercased()] = key
            for alias in key.aliases { map[alias] = key }
        }
        return map
    }()
    private static let byKeyCode = Dictionary(all.map { ($0.keyCode, $0) }, uniquingKeysWith: { a, _ in a })
    private static let byVK: [Int: KeyInfo] = {
        var map = Dictionary(all.map { ($0.vk, $0) }, uniquingKeysWith: { a, _ in a })
        // Windows' generic modifier keys.
        map[0x10] = map[0xA0]; map[0x11] = map[0xA2]; map[0x12] = map[0xA4]
        return map
    }()

    static func named(_ name: String) -> KeyInfo? { byName[name.lowercased()] }
    static func info(keyCode: Int) -> KeyInfo? { byKeyCode[keyCode] }
    static func info(vk: Int) -> KeyInfo? { byVK[vk] }

    /// Prefers the macOS key code; falls back to the Windows virtual key.
    static func info(keyCode: Int?, vk: Int) -> KeyInfo? {
        if let keyCode, let info = byKeyCode[keyCode] { return info }
        return byVK[vk]
    }

    /// The macOS key code to press for a step, if one can be worked out.
    static func macKeyCode(keyCode: Int?, vk: Int) -> Int? {
        if let keyCode { return keyCode }
        return byVK[vk]?.keyCode
    }

    static let modifierFlags: [Int: CGEventFlags] = [
        56: .maskShift, 60: .maskShift,
        59: .maskControl, 62: .maskControl,
        58: .maskAlternate, 61: .maskAlternate,
        55: .maskCommand, 54: .maskCommand,
        57: .maskAlphaShift,
    ]

    static func isModifier(_ keyCode: Int) -> Bool { modifierFlags[keyCode] != nil }
}

// MARK: - Hotkey

/// A shortcut such as "Ctrl+Alt+R" or "Cmd+Shift+S".
/// Accepts the Windows names too: Alt = Option, Win = Command.
struct Hotkey: Equatable {
    var control = false
    var option = false
    var shift = false
    var command = false
    var key: KeyInfo

    static func == (a: Hotkey, b: Hotkey) -> Bool {
        a.control == b.control && a.option == b.option && a.shift == b.shift && a.command == b.command
            && a.key.keyCode == b.key.keyCode
    }

    static func parse(_ text: String) -> Hotkey? {
        var control = false, option = false, shift = false, command = false
        var key: KeyInfo?
        let tokens = text.split(separator: "+", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return nil }
        for token in tokens {
            switch token.lowercased() {
            case "ctrl", "control", "⌃": control = true
            case "alt", "option", "opt", "⌥": option = true
            case "shift", "⇧": shift = true
            case "cmd", "command", "win", "windows", "meta", "super", "⌘": command = true
            default:
                guard key == nil, let info = KeyCodes.named(token), !KeyCodes.isModifier(info.keyCode) else { return nil }
                key = info
            }
        }
        guard let key else { return nil }
        return Hotkey(control: control, option: option, shift: shift, command: command, key: key)
    }

    var hasModifiers: Bool { control || option || shift || command }

    /// Stored form, e.g. "Ctrl+Alt+R".
    var canonical: String {
        var parts: [String] = []
        if control { parts.append("Ctrl") }
        if option { parts.append("Alt") }
        if shift { parts.append("Shift") }
        if command { parts.append("Cmd") }
        parts.append(key.name)
        return parts.joined(separator: "+")
    }

    /// Mac-style label, e.g. "⌃⌥R".
    var symbols: String {
        var s = ""
        if control { s += "⌃" }
        if option { s += "⌥" }
        if shift { s += "⇧" }
        if command { s += "⌘" }
        let names = ["Return": "↩", "Tab": "⇥", "Space": "Space", "Backspace": "⌫", "Escape": "⎋", "Delete": "⌦",
                     "Left": "←", "Right": "→", "Up": "↑", "Down": "↓", "PageUp": "⇞", "PageDown": "⇟"]
        return s + (names[key.name] ?? key.name)
    }

    var cgFlags: CGEventFlags {
        var f: CGEventFlags = []
        if control { f.insert(.maskControl) }
        if option { f.insert(.maskAlternate) }
        if shift { f.insert(.maskShift) }
        if command { f.insert(.maskCommand) }
        return f
    }

    var carbonModifiers: UInt32 {
        var m: UInt32 = 0
        if control { m |= UInt32(controlKey) }
        if option { m |= UInt32(optionKey) }
        if shift { m |= UInt32(shiftKey) }
        if command { m |= UInt32(cmdKey) }
        return m
    }

    /// Left-hand modifier key codes, in press order.
    var modifierKeyCodes: [Int] {
        var codes: [Int] = []
        if control { codes.append(59) }
        if option { codes.append(58) }
        if shift { codes.append(56) }
        if command { codes.append(55) }
        return codes
    }

    /// Key codes (left and right) of this shortcut's modifiers.
    var allModifierKeyCodes: Set<Int> {
        var codes = Set<Int>()
        if control { codes.formUnion([59, 62]) }
        if option { codes.formUnion([58, 61]) }
        if shift { codes.formUnion([56, 60]) }
        if command { codes.formUnion([55, 54]) }
        return codes
    }

    /// True when `flags` hold exactly this shortcut's modifiers.
    func matches(keyCode: Int, flags: CGEventFlags) -> Bool {
        let relevant: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]
        return keyCode == key.keyCode && flags.intersection(relevant) == cgFlags
    }
}
