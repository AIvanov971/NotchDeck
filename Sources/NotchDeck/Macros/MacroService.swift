import AppKit
import ApplicationServices
import Observation
import UniformTypeIdentifiers

/// Saves each macro as `<id>.json` in ~/Library/Application Support/NotchDeck/Macros.
struct MacroStore {
    let directory: URL

    init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.directory = support.appendingPathComponent("NotchDeck/Macros", isDirectory: true)
        }
    }

    func loadAll() -> [Macro] {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        else { return [] }
        let decoder = JSONDecoder()
        return files
            .filter { $0.pathExtension == "json" }
            .compactMap { url -> Macro? in
                guard let data = try? Data(contentsOf: url) else { return nil }
                do {
                    return try MacroSchema.validate(decoder.decode(Macro.self, from: data))
                } catch {
                    NSLog("NotchDeck: skipping unreadable macro \(url.lastPathComponent): \(error)")
                    return nil
                }
            }
            .sorted { $0.createdAt < $1.createdAt }
    }

    func save(_ macro: Macro) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try MacroSchema.toJSON(macro).write(to: url(for: macro.id), options: .atomic)
    }

    func delete(id: String) {
        try? FileManager.default.removeItem(at: url(for: id))
    }

    private func url(for id: String) -> URL {
        let safe = id.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        return directory.appendingPathComponent("\(safe.isEmpty ? Macro.newID() : safe).json")
    }
}

/// Recording, playback, the macro library and its global shortcuts.
@Observable
final class MacroService {
    enum State: Equatable {
        case idle
        case recording(started: Date)
        case playing(name: String, done: Int, total: Int, loop: Int)
    }

    private(set) var macros: [Macro] = []
    private(set) var state: State = .idle
    var lastError: String?
    private(set) var lastPlayedID: String?
    /// Shortcuts that couldn't be registered (already taken or invalid).
    private(set) var hotkeyProblems: [String] = []

    /// Set by the notch window: is a point (CGEvent coordinates) over the open island?
    @ObservationIgnored var isPointOverIsland: ((CGPoint) -> Bool)?

    @ObservationIgnored private let store: MacroStore?
    @ObservationIgnored private let recorder = MacroRecorder()
    @ObservationIgnored private let player = MacroPlayer()
    @ObservationIgnored private var hotkeyIDs: [UInt32] = []
    @ObservationIgnored private var lastRecordingStop = Date.distantPast
    @ObservationIgnored private var started = false
    @ObservationIgnored private var pendingSaves: [String: DispatchWorkItem] = [:]
    @ObservationIgnored private let settings = AppSettings.shared

    init(store: MacroStore? = MacroStore()) {
        self.store = store
        macros = store?.loadAll() ?? []
        lastPlayedID = macros.last?.id
    }

    var isRecording: Bool { if case .recording = state { true } else { false } }
    var isPlaying: Bool { if case .playing = state { true } else { false } }
    var recordedEventCount: Int { recorder.stepCount }

    func start() {
        started = true
        registerHotkeys()
    }

    func shutdown() {
        for (id, work) in pendingSaves {
            work.cancel()
            if let macro = macros.first(where: { $0.id == id }) { persist(macro) }
        }
        pendingSaves = [:]
        player.cancel()
        if isRecording { _ = recorder.stop() }
        for id in hotkeyIDs { GlobalHotkeys.shared.unregister(id) }
        hotkeyIDs = []
        started = false
    }

    // MARK: Recording

    func toggleRecording() {
        isRecording ? stopRecording() : startRecording()
    }

    func startRecording() {
        guard state == .idle else { return }
        // Ignore the shortcut's own repeat right after stopping.
        guard Date().timeIntervalSince(lastRecordingStop) > 0.5 else { return }
        guard ensureAccessibility() else { return }
        lastError = nil
        recorder.recordMouseMoves = settings.recordMouseMoves
        recorder.stopHotkey = Hotkey.parse(settings.macroRecordHotkey)
        recorder.ignorePoint = { [weak self] point in self?.isPointOverIsland?(point) ?? false }
        recorder.onStopRequested = { [weak self] in self?.stopRecording() }
        guard recorder.start() else {
            lastError = "Couldn't start recording. Check Accessibility permission in System Settings."
            return
        }
        state = .recording(started: Date())
    }

    func stopRecording() {
        guard isRecording else { return }
        let steps = recorder.stop()
        state = .idle
        lastRecordingStop = Date()
        guard !steps.isEmpty else {
            lastError = "Nothing was recorded."
            return
        }
        var macro = Macro()
        macro.name = "Recording " + Date().formatted(date: .abbreviated, time: .shortened)
        macro.steps = steps
        add(macro)
        lastPlayedID = macro.id
    }

    // MARK: Playback

    /// `completion` gets nil when the macro played to the end, or why it didn't.
    func play(_ macro: Macro, completion: ((String?) -> Void)? = nil) {
        guard state == .idle, !macro.steps.isEmpty else {
            completion?(macro.steps.isEmpty ? "\"\(macro.name)\" has no steps." : "Another macro is recording or playing.")
            return
        }
        guard ensureAccessibility() else {
            completion?("Macros need Accessibility permission.")
            return
        }
        lastError = nil
        lastPlayedID = macro.id
        state = .playing(name: macro.name, done: 0, total: macro.steps.count, loop: 1)
        player.play(macro, progress: { [weak self] done, total, loop in
            guard let self, self.isPlaying else { return }
            self.state = .playing(name: macro.name, done: done, total: total, loop: loop)
        }, completion: { [weak self] error in
            self?.state = .idle
            if case let .failed(message) = error { self?.lastError = message }
            completion?(error?.localizedDescription)
        })
    }

    func playLast() {
        if let macro = macros.first(where: { $0.id == lastPlayedID }) ?? macros.last { play(macro) }
    }

    func stopPlayback() { player.cancel() }

    // MARK: Library

    func add(_ macro: Macro) {
        macros.append(macro)
        persist(macro)
        if macro.hotkey != nil { registerHotkeys() }
    }

    func update(_ macro: Macro) {
        guard let index = macros.firstIndex(where: { $0.id == macro.id }) else { return }
        let hotkeyChanged = macros[index].hotkey != macro.hotkey
        macros[index] = macro
        // Macro Studio edits arrive per keystroke; write the file once typing pauses.
        pendingSaves[macro.id]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let latest = self.macros.first(where: { $0.id == macro.id }) else { return }
            self.pendingSaves[macro.id] = nil
            self.persist(latest)
        }
        pendingSaves[macro.id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
        if hotkeyChanged { registerHotkeys() }
    }

    func delete(id: String) {
        pendingSaves.removeValue(forKey: id)?.cancel()
        let hadHotkey = macros.first { $0.id == id }?.hotkey != nil
        macros.removeAll { $0.id == id }
        store?.delete(id: id)
        if hadHotkey { registerHotkeys() }
    }

    func duplicate(_ macro: Macro) -> Macro {
        var copy = macro
        copy.id = Macro.newID()
        copy.name = macro.name + " copy"
        copy.hotkey = nil
        copy.createdAt = Date()
        add(copy)
        return copy
    }

    /// Imports one or more JSON files. Returns the imported macros.
    @discardableResult
    func importFiles(_ urls: [URL]) -> [Macro] {
        var imported: [Macro] = []
        var problems: [String] = []
        for url in urls {
            do {
                for macro in try MacroSchema.fromJSON(Data(contentsOf: url)) {
                    add(macro)
                    imported.append(macro)
                }
            } catch {
                problems.append("\(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        lastError = problems.isEmpty ? nil : problems.joined(separator: "\n")
        return imported
    }

    func export(_ macro: Macro, to url: URL) {
        do {
            try MacroSchema.toJSON(macro).write(to: url, options: .atomic)
        } catch {
            lastError = "Couldn't export: \(error.localizedDescription)"
        }
    }

    private func persist(_ macro: Macro) {
        do {
            try store?.save(macro)
        } catch {
            lastError = "Couldn't save \"\(macro.name)\": \(error.localizedDescription)"
        }
    }

    // MARK: Shortcuts

    /// (Re)registers the record, play-last and per-macro shortcuts.
    func registerHotkeys() {
        for id in hotkeyIDs { GlobalHotkeys.shared.unregister(id) }
        hotkeyIDs = []
        guard started else { return }
        var problems: [String] = []

        func register(_ text: String?, label: String, action: @escaping () -> Void) {
            guard let text, !text.isEmpty else { return }
            guard let hotkey = Hotkey.parse(text) else {
                problems.append("\(label): \"\(text)\" isn't a valid shortcut.")
                return
            }
            guard hotkey.canBeGlobal else {
                problems.append("\(label): add ⌃, ⌥, ⇧ or ⌘ to \(hotkey.symbols).")
                return
            }
            if let id = GlobalHotkeys.shared.register(hotkey, action: action) {
                hotkeyIDs.append(id)
            } else {
                problems.append("\(label): \(hotkey.symbols) is already used by another app.")
            }
        }

        register(settings.macroRecordHotkey, label: "Record") { [weak self] in self?.toggleRecording() }
        register(settings.macroPlayLastHotkey, label: "Play last") { [weak self] in
            guard let self else { return }
            self.isPlaying ? self.stopPlayback() : self.playLast()
        }
        for macro in macros {
            let id = macro.id
            register(macro.hotkey, label: "\"\(macro.name)\"") { [weak self] in
                guard let self, let macro = self.macros.first(where: { $0.id == id }) else { return }
                self.isPlaying ? self.stopPlayback() : self.play(macro)
            }
        }
        hotkeyProblems = problems
    }

    // MARK: Permission

    var hasAccessibility: Bool { AXIsProcessTrusted() }

    /// Recording and playback both need Accessibility. Prompts the first time.
    private func ensureAccessibility() -> Bool {
        if AXIsProcessTrusted() { return true }
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        // A switch that is already on usually belongs to an older build: each new version
        // has a new signature, and macOS no longer matches it to the old permission.
        lastError = "Turn NotchDeck on in Privacy & Security. Already on? Select it, click −, then try again."
        return false
    }

    // MARK: Preview support

    func loadPreview(macros: [Macro], state: State) {
        self.macros = macros
        self.state = state
    }
}
