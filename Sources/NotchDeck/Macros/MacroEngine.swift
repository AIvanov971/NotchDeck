import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics

// MARK: - Event tap

/// A Quartz event tap on the main run loop. The handler returns true to swallow an event.
/// Needs Accessibility permission.
final class EventTap {
    typealias Handler = (CGEventType, CGEvent) -> Bool

    private let mask: CGEventMask
    private let handler: Handler
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?

    init(mask: CGEventMask, handler: @escaping Handler) {
        self.mask = mask
        self.handler = handler
    }

    deinit { stop() }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap,
                                          place: .headInsertEventTap,
                                          options: .defaultTap,
                                          eventsOfInterest: mask,
                                          callback: eventTapCallback,
                                          userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }

    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        return handler(type, event) ? nil : Unmanaged.passUnretained(event)
    }

    static func mask(_ types: [CGEventType]) -> CGEventMask {
        types.reduce(0) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }
    }
}

private func eventTapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                              refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    return Unmanaged<EventTap>.fromOpaque(refcon).takeUnretainedValue().handle(type, event)
}

// MARK: - Synthetic input

/// Posts keyboard and mouse events. Every event is tagged so the recorder never re-records playback.
enum InputSynth {
    static let marker: Int64 = 0x4E44_4B21 // "NDK!"
    static let modifierMask: CGEventFlags = [.maskControl, .maskAlternate, .maskShift, .maskCommand]

    private static let source = CGEventSource(stateID: .hidSystemState)

    static func isSynthetic(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == marker
    }

    static func post(_ event: CGEvent?) {
        guard let event else { return }
        event.setIntegerValueField(.eventSourceUserData, value: marker)
        event.post(tap: .cghidEventTap)
    }

    static func key(_ keyCode: Int, down: Bool, flags: CGEventFlags) {
        let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(keyCode), keyDown: down)
        event?.flags = flags
        post(event)
    }

    /// Types one character (any Unicode) regardless of keyboard layout.
    static func character(_ character: Character) {
        let utf16 = Array(String(character).utf16)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
            event?.flags = []
            utf16.withUnsafeBufferPointer { buffer in
                event?.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
            }
            post(event)
        }
    }

    static func mouse(_ type: CGEventType, at point: CGPoint, button: PointerButton,
                      clickState: Int64 = 1, flags: CGEventFlags = []) {
        let cgButton = CGMouseButton(rawValue: UInt32(button.buttonNumber)) ?? .center
        let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: cgButton)
        event?.setIntegerValueField(.mouseEventButtonNumber, value: button.buttonNumber)
        event?.setIntegerValueField(.mouseEventClickState, value: clickState)
        event?.flags = flags
        post(event)
    }

    /// `delta` uses Windows units: 120 = one notch, positive = up/right.
    static func scroll(delta: Int, horizontal: Bool) {
        var lines = Int32(delta / 120)
        if lines == 0 { lines = delta > 0 ? 1 : (delta < 0 ? -1 : 0) }
        guard lines != 0 else { return }
        let event = horizontal
            ? CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 2, wheel1: 0, wheel2: -lines, wheel3: 0)
            : CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0)
        post(event)
    }

    static var heldModifiers: CGEventFlags {
        CGEventSource.flagsState(.hidSystemState).intersection(modifierMask)
    }
}

// MARK: - Recorder

/// Records global keyboard and mouse input into macro steps.
/// Ignores NotchDeck's own playback, clicks on the island, and the stop shortcut.
final class MacroRecorder {
    /// Mouse-move samples closer together than this are dropped.
    static let moveIntervalMs = 15
    /// The wait before the first recorded step is capped to this.
    static let maxLeadInMs = 500

    var recordMouseMoves = true
    /// Pressing this while recording stops it; the keys are not recorded.
    var stopHotkey: Hotkey?
    /// Points (CGEvent coordinates) to ignore, e.g. the open island.
    var ignorePoint: ((CGPoint) -> Bool)?
    var onStopRequested: (() -> Void)?

    private(set) var isRecording = false
    private(set) var startedAt = Date()
    private var steps: [MacroStep] = []
    private var downKeys = Set<Int>()
    private var downButtons = Set<PointerButton>()
    private var lastEvent: TimeInterval = 0
    private var lastMove: TimeInterval = 0
    private var lastMovePoint = CGPoint(x: -10_000, y: -10_000)
    private var swallowKeyUp: Int?
    private var tap: EventTap?

    var stepCount: Int { steps.count }

    /// Returns false when the event tap can't be created (no Accessibility permission).
    func start() -> Bool {
        guard !isRecording else { return true }
        steps = []
        downKeys = []
        downButtons = []
        swallowKeyUp = nil
        lastMovePoint = CGPoint(x: -10_000, y: -10_000)
        lastEvent = ProcessInfo.processInfo.systemUptime
        lastMove = 0
        startedAt = Date()

        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged,
                                    .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp,
                                    .otherMouseDown, .otherMouseUp, .mouseMoved,
                                    .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel]
        let tap = EventTap(mask: EventTap.mask(types)) { [weak self] type, event in
            self?.handle(type, event) ?? false
        }
        guard tap.start() else { return false }
        self.tap = tap
        isRecording = true
        return true
    }

    /// Stops recording and returns the cleaned-up steps.
    func stop() -> [MacroStep] {
        tap?.stop()
        tap = nil
        isRecording = false
        let result = MacroRecorder.cleanUp(steps, downKeys: downKeys, downButtons: downButtons, stopHotkey: stopHotkey)
        steps = []
        return result
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if InputSynth.isSynthetic(event) { return false }
        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))

        switch type {
        case .keyDown:
            if let stopHotkey, stopHotkey.matches(keyCode: keyCode, flags: event.flags) {
                swallowKeyUp = keyCode
                let callback = onStopRequested
                DispatchQueue.main.async { callback?() }
                return true // the focused app doesn't see the shortcut
            }
            downKeys.insert(keyCode)
            addKey(keyCode, down: true)

        case .keyUp:
            if swallowKeyUp == keyCode {
                swallowKeyUp = nil
                return true
            }
            // A key-up without a recorded key-down, e.g. releasing the start shortcut.
            guard downKeys.remove(keyCode) != nil else { return false }
            addKey(keyCode, down: false)

        case .flagsChanged:
            guard let flag = KeyCodes.modifierFlags[keyCode] else { return false }
            if keyCode == 57 { // Caps Lock toggles: record a full press.
                addKey(keyCode, down: true)
                addKey(keyCode, down: false, delay: 0)
            } else if downKeys.contains(keyCode) {
                downKeys.remove(keyCode)
                addKey(keyCode, down: false)
            } else if event.flags.contains(flag) {
                downKeys.insert(keyCode)
                addKey(keyCode, down: true)
            }

        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            guard recordMouseMoves else { return false }
            let p = event.location
            if ignorePoint?(p) == true { return false }
            let now = ProcessInfo.processInfo.systemUptime
            guard (now - lastMove) * 1000 >= Double(MacroRecorder.moveIntervalMs),
                  abs(p.x - lastMovePoint.x) >= 2 || abs(p.y - lastMovePoint.y) >= 2 else { return false }
            lastMove = now
            lastMovePoint = p
            add(.move(x: Int(p.x.rounded()), y: Int(p.y.rounded())))

        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            let p = event.location
            if ignorePoint?(p) == true { return false }
            let button = PointerButton(buttonNumber: event.getIntegerValueField(.mouseEventButtonNumber))
            downButtons.insert(button)
            add(.mouse(button: button, down: true, x: Int(p.x.rounded()), y: Int(p.y.rounded())))

        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            let p = event.location
            let button = PointerButton(buttonNumber: event.getIntegerValueField(.mouseEventButtonNumber))
            guard downButtons.remove(button) != nil else { return false }
            add(.mouse(button: button, down: false, x: Int(p.x.rounded()), y: Int(p.y.rounded())))

        case .scrollWheel:
            let p = event.location
            if ignorePoint?(p) == true { return false }
            let vertical = Int((event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1) * 120).rounded())
            let horizontal = Int((-event.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2) * 120).rounded())
            if vertical != 0 {
                add(.wheel(delta: vertical, horizontal: false, x: Int(p.x.rounded()), y: Int(p.y.rounded())))
            }
            if horizontal != 0 {
                add(.wheel(delta: horizontal, horizontal: true, x: Int(p.x.rounded()), y: Int(p.y.rounded())))
            }

        default:
            break
        }
        return false
    }

    private func addKey(_ keyCode: Int, down: Bool, delay: Int? = nil) {
        let vk = KeyCodes.info(keyCode: keyCode)?.vk ?? 0
        add(.key(keyCode: keyCode, vk: vk, scan: 0, extended: false, down: down), delay: delay)
    }

    private func add(_ action: StepAction, delay fixedDelay: Int? = nil) {
        let now = ProcessInfo.processInfo.systemUptime
        var delay = fixedDelay ?? Int(((now - lastEvent) * 1000).rounded())
        if steps.isEmpty { delay = min(delay, MacroRecorder.maxLeadInMs) }
        lastEvent = now
        steps.append(MacroStep(delayMs: max(0, delay), action))
    }

    /// Removes the pointer's trip to the stop button and balances every press with a release.
    static func cleanUp(_ input: [MacroStep], downKeys: Set<Int>, downButtons: Set<PointerButton>,
                        stopHotkey: Hotkey?) -> [MacroStep] {
        var steps = input

        // 1. Moves after the last real action are just the trip to the island or the shortcut.
        while let last = steps.last, case .move = last.action { steps.removeLast() }

        // 2. Modifiers of the stop shortcut that are still held were pressed to stop,
        //    not as part of the macro. Other held keys get a matching release.
        let stopModifiers = stopHotkey?.allModifierKeyCodes ?? []
        for keyCode in downKeys.sorted() {
            if stopModifiers.contains(keyCode) {
                let lastUp = steps.lastIndex { step in
                    if case let .key(code, _, _, _, down) = step.action { return code == keyCode && !down }
                    return false
                } ?? -1
                var i = steps.count - 1
                while i > lastUp {
                    if case let .key(code, _, _, _, down) = steps[i].action, code == keyCode, down {
                        // Keep the timeline intact: hand the removed delay to the next step.
                        if i + 1 < steps.count { steps[i + 1].delayMs += steps[i].delayMs }
                        steps.remove(at: i)
                    }
                    i -= 1
                }
            } else {
                let vk = KeyCodes.info(keyCode: keyCode)?.vk ?? 0
                steps.append(MacroStep(delayMs: 0, .key(keyCode: keyCode, vk: vk, scan: 0, extended: false, down: false)))
            }
        }

        // 3. Never leave a mouse button held after playback.
        let lastPoint: (Int, Int) = steps.reversed().lazy.compactMap { step -> (Int, Int)? in
            switch step.action {
            case let .mouse(_, _, x, y), let .move(x, y), let .wheel(_, _, x, y): return (x, y)
            default: return nil
            }
        }.first ?? (0, 0)
        for button in downButtons.sorted(by: { $0.buttonNumber < $1.buttonNumber }) {
            steps.append(MacroStep(delayMs: 0, .mouse(button: button, down: false, x: lastPoint.0, y: lastPoint.1)))
        }
        return steps
    }
}

// MARK: - Player

enum MacroPlaybackError: LocalizedError {
    case cancelled
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .cancelled: "Stopped."
        case let .failed(message): message
        }
    }
}

/// Replays macro steps on a background thread. Esc stops playback at any time.
final class MacroPlayer {
    private final class CancelToken {
        private let lock = NSLock()
        private let semaphore = DispatchSemaphore(value: 0)
        private var cancelled = false

        var isCancelled: Bool { lock.withLock { cancelled } }

        func cancel() {
            lock.withLock { cancelled = true }
            semaphore.signal()
        }

        /// Sleeps for `ms`; returns early if cancelled.
        func sleep(ms: Double) throws {
            if ms >= 1 {
                if semaphore.wait(timeout: .now() + .microseconds(Int(ms * 1000))) == .success {
                    semaphore.signal() // keep it signalled for later waits
                }
            }
            if isCancelled { throw MacroPlaybackError.cancelled }
        }
    }

    private var token: CancelToken?
    private var escTap: EventTap?
    private(set) var isPlaying = false

    /// `progress(done, total, loop)` and `completion` are called on the main thread.
    func play(_ macro: Macro,
              progress: @escaping (Int, Int, Int) -> Void,
              completion: @escaping (MacroPlaybackError?) -> Void) {
        guard !isPlaying else { return }
        isPlaying = true
        let token = CancelToken()
        self.token = token

        // Esc stops playback (ignoring our own synthetic events).
        let esc = EventTap(mask: EventTap.mask([.keyDown])) { _, event in
            if !InputSynth.isSynthetic(event), event.getIntegerValueField(.keyboardEventKeycode) == 53 {
                token.cancel()
            }
            return false
        }
        esc.start()
        escTap = esc

        // Snapshot so edits in Macro Studio during playback can't break the loop.
        let steps = macro.steps
        let speed = macro.speed <= 0 ? 1 : macro.speed
        let loops = macro.loopUntilStopped ? Int.max : max(1, macro.repeatCount)

        let thread = Thread { [weak self] in
            var failure: MacroPlaybackError?
            do {
                try MacroPlayer.run(steps, speed: speed, loops: loops, token: token) { done, total, loop in
                    DispatchQueue.main.async { progress(done, total, loop) }
                }
            } catch let e as MacroPlaybackError {
                failure = e
            } catch {
                failure = .failed(error.localizedDescription)
            }
            DispatchQueue.main.async {
                self?.escTap?.stop()
                self?.escTap = nil
                self?.isPlaying = false
                self?.token = nil
                completion(failure)
            }
        }
        thread.name = "NotchDeck macro playback"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func cancel() { token?.cancel() }

    private static func run(_ steps: [MacroStep], speed: Double, loops: Int, token: CancelToken,
                            progress: (Int, Int, Int) -> Void) throws {
        var state = PlaybackState()
        defer { state.releaseEverything() }

        try waitForModifiersReleased(token)
        var lastReport = Date.distantPast
        for loop in 0..<loops {
            for (i, step) in steps.enumerated() {
                try token.sleep(ms: Double(step.delayMs) / speed)
                try execute(step, state: &state)
                if Date().timeIntervalSince(lastReport) >= 0.1 || i == steps.count - 1 {
                    progress(i + 1, steps.count, loop + 1)
                    lastReport = Date()
                }
            }
            if steps.isEmpty { break }
        }
    }

    /// A macro started by its shortcut would otherwise run with ⌃/⌥ still held.
    private static func waitForModifiersReleased(_ token: CancelToken) throws {
        let deadline = Date().addingTimeInterval(3)
        while !InputSynth.heldModifiers.isEmpty && Date() < deadline {
            try token.sleep(ms: 15)
        }
    }

    /// Keys, buttons and modifiers held by the macro so far.
    private struct PlaybackState {
        var heldKeys = Set<Int>()
        var heldButtons = Set<PointerButton>()
        var flags: CGEventFlags = []
        var lastClick: (button: PointerButton, time: Date, point: CGPoint, count: Int64)?

        mutating func setModifier(_ keyCode: Int, down: Bool) {
            guard let flag = KeyCodes.modifierFlags[keyCode], keyCode != 57 else { return }
            if down {
                flags.insert(flag)
            } else {
                // Only clear the flag when neither side of the modifier is still held.
                let partner = [56: 60, 60: 56, 59: 62, 62: 59, 58: 61, 61: 58, 55: 54, 54: 55][keyCode]
                if partner == nil || !heldKeys.contains(partner!) { flags.remove(flag) }
            }
        }

        func releaseEverything() {
            for keyCode in heldKeys { InputSynth.key(keyCode, down: false, flags: []) }
            for button in heldButtons {
                let location = CGEvent(source: nil)?.location ?? .zero
                InputSynth.mouse(upType(button), at: location, button: button)
            }
        }
    }

    private static func downType(_ b: PointerButton) -> CGEventType {
        b == .left ? .leftMouseDown : b == .right ? .rightMouseDown : .otherMouseDown
    }

    private static func upType(_ b: PointerButton) -> CGEventType {
        b == .left ? .leftMouseUp : b == .right ? .rightMouseUp : .otherMouseUp
    }

    private static func dragType(_ b: PointerButton) -> CGEventType {
        b == .left ? .leftMouseDragged : b == .right ? .rightMouseDragged : .otherMouseDragged
    }

    private static func execute(_ step: MacroStep, state: inout PlaybackState) throws {
        switch step.action {
        case let .key(keyCode, vk, _, _, down):
            guard let code = KeyCodes.macKeyCode(keyCode: keyCode, vk: vk) else { return }
            if down { state.heldKeys.insert(code) } else { state.heldKeys.remove(code) }
            if KeyCodes.isModifier(code) { state.setModifier(code, down: down) }
            InputSynth.key(code, down: down, flags: state.flags)

        case let .move(x, y):
            let point = CGPoint(x: x, y: y)
            if let held = state.heldButtons.sorted(by: { $0.buttonNumber < $1.buttonNumber }).first {
                InputSynth.mouse(dragType(held), at: point, button: held, flags: state.flags)
            } else {
                InputSynth.mouse(.mouseMoved, at: point, button: .left, flags: state.flags)
            }

        case let .mouse(button, down, x, y):
            let point = CGPoint(x: x, y: y)
            if down {
                // Synthetic clicks need an explicit click count for double-clicks to register.
                var count: Int64 = 1
                if let last = state.lastClick, last.button == button,
                   Date().timeIntervalSince(last.time) <= NSEvent.doubleClickInterval,
                   abs(last.point.x - point.x) <= 4, abs(last.point.y - point.y) <= 4 {
                    count = last.count + 1
                }
                state.lastClick = (button, Date(), point, count)
                state.heldButtons.insert(button)
                InputSynth.mouse(downType(button), at: point, button: button, clickState: count, flags: state.flags)
            } else {
                state.heldButtons.remove(button)
                InputSynth.mouse(upType(button), at: point, button: button,
                                 clickState: state.lastClick?.count ?? 1, flags: state.flags)
            }

        case let .wheel(delta, horizontal, x, y):
            InputSynth.mouse(.mouseMoved, at: CGPoint(x: x, y: y), button: .left)
            InputSynth.scroll(delta: delta, horizontal: horizontal)

        case let .text(text):
            for character in text {
                switch character {
                case "\r": continue
                case "\n", "\r\n": tap(36)
                case "\t": tap(48)
                default: InputSynth.character(character)
                }
                usleep(2000) // some apps drop characters that arrive in the same tick
            }

        case let .hotkey(keys):
            guard let hotkey = Hotkey.parse(keys) else {
                throw MacroPlaybackError.failed("\"\(keys)\" isn't a valid shortcut.")
            }
            var flags: CGEventFlags = []
            let flagFor: [Int: CGEventFlags] = [59: .maskControl, 58: .maskAlternate, 56: .maskShift, 55: .maskCommand]
            for code in hotkey.modifierKeyCodes {
                flags.insert(flagFor[code]!)
                InputSynth.key(code, down: true, flags: flags)
            }
            InputSynth.key(hotkey.key.keyCode, down: true, flags: flags)
            InputSynth.key(hotkey.key.keyCode, down: false, flags: flags)
            for code in hotkey.modifierKeyCodes.reversed() {
                flags.remove(flagFor[code]!)
                InputSynth.key(code, down: false, flags: flags)
            }

        case let .launch(target, arguments):
            var failure: String?
            DispatchQueue.main.sync { failure = Launcher.open(target, arguments: arguments) }
            if let failure { throw MacroPlaybackError.failed(failure) }

        case .wait:
            break
        }
    }

    private static func tap(_ keyCode: Int) {
        InputSynth.key(keyCode, down: true, flags: [])
        InputSynth.key(keyCode, down: false, flags: [])
    }
}

// MARK: - Launcher

/// Opens an app, file, folder or URL for `launch` steps.
/// Understands a few Windows program names so shared macros still do something sensible.
enum Launcher {
    private static let windowsAliases: [String: String] = [
        "notepad": "TextEdit", "wordpad": "TextEdit", "calc": "Calculator", "explorer": "Finder",
        "cmd": "Terminal", "powershell": "Terminal", "wt": "Terminal", "mspaint": "Preview",
        "chrome": "Google Chrome", "msedge": "Safari", "firefox": "Firefox", "code": "Visual Studio Code",
        "spotify": "Spotify", "outlook": "Microsoft Outlook", "winword": "Microsoft Word", "excel": "Microsoft Excel",
    ]

    /// Returns an error message, or nil on success. Call on the main thread.
    static func open(_ rawTarget: String, arguments: String?) -> String? {
        let target = rawTarget.trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty else { return "An open step needs a target." }
        let args = arguments.map { $0.split(separator: " ").map(String.init) } ?? []

        // URL with a scheme (https:, mailto:, x-apple.systempreferences: …).
        if let url = URL(string: target), let scheme = url.scheme, scheme.count > 1, !target.hasPrefix("/") {
            return NSWorkspace.shared.open(url) ? nil : "Couldn't open \(target)."
        }

        // File or folder path.
        let path = (target as NSString).expandingTildeInPath
        if FileManager.default.fileExists(atPath: path) {
            return openURL(URL(fileURLWithPath: path), args: args)
        }

        if let app = applicationURL(named: target) { return openURL(app, args: args) }
        return "Couldn't find \"\(target)\" on this Mac."
    }

    /// Finds an app by bundle identifier, name, or Windows program name.
    static func applicationURL(named rawName: String) -> URL? {
        var name = rawName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !name.contains("/") else { return nil }
        if name.contains("."), !name.lowercased().hasSuffix(".exe"),
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: name) {
            return url
        }
        if name.lowercased().hasSuffix(".exe") { name = String(name.dropLast(4)) }
        if name.lowercased().hasSuffix(".app") { name = String(name.dropLast(4)) }
        name = windowsAliases[name.lowercased()] ?? name
        let folders = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                       "/Applications/Utilities", ("~/Applications" as NSString).expandingTildeInPath,
                       "/System/Library/CoreServices"] // Finder
        return folders.map { "\($0)/\(name).app" }
            .first { FileManager.default.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }
    }

    private static func openURL(_ url: URL, args: [String]) -> String? {
        if url.pathExtension == "app" {
            let config = NSWorkspace.OpenConfiguration()
            config.arguments = args
            config.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: config)
            return nil
        }
        return NSWorkspace.shared.open(url) ? nil : "Couldn't open \(url.path)."
    }
}

// MARK: - Global shortcuts

/// System-wide shortcuts through Carbon's RegisterEventHotKey (no permission needed).
final class GlobalHotkeys {
    static let shared = GlobalHotkeys()

    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var nextID: UInt32 = 1
    private var installed = false

    /// Returns an id, or nil when the shortcut is taken by another app.
    func register(_ hotkey: Hotkey, action: @escaping () -> Void) -> UInt32? {
        installHandlerIfNeeded()
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x4E44_4B21), id: id)
        let status = RegisterEventHotKey(UInt32(hotkey.key.keyCode), hotkey.carbonModifiers, hotKeyID,
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return nil }
        refs[id] = ref
        handlers[id] = action
        return id
    }

    func unregister(_ id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
        handlers.removeValue(forKey: id)
    }

    fileprivate func fire(_ id: UInt32) {
        handlers[id]?()
    }

    private func installHandlerIfNeeded() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            if status == noErr {
                let id = hotKeyID.id
                DispatchQueue.main.async { GlobalHotkeys.shared.fire(id) }
            }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
