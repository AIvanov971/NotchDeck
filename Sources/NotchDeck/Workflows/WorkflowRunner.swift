import AppKit
import PDFKit

/// What started a run: the copied text, the new file or the meeting's title.
struct WorkflowInput: Equatable {
    var text = ""
    var file: URL?
}

/// What the steps do to the Mac. A protocol, so the runner is tested without touching anything.
@MainActor
protocol WorkflowActions {
    func openApp(_ name: String) throws
    func openURL(_ address: String) throws
    func setClipboard(_ text: String)
    func notify(title: String, body: String)
    func startTimer(minutes: Int)
    func runShortcut(_ name: String) async throws
    func runMacro(id: String) async throws
}

/// Runs a workflow's steps in order and stops at the first one that fails.
enum WorkflowRunner {
    struct Result: Equatable {
        /// The last AI answer, if there was one.
        var output: String?
        /// Set when a file or text was too long and only its beginning was used.
        var wasShortened = false
    }

    /// Leaves room in an 8K context for the instruction and the answer (Cyrillic takes more tokens).
    static let maxCharacters = 12_000

    @MainActor
    static func run(_ workflow: Workflow, input: WorkflowInput, model: any AIModel, actions: any WorkflowActions,
                    progress: (Int) -> Void = { _ in }) async throws -> Result {
        var result = Result()
        var unreadFile = input.file
        var previous = input.text.isEmpty ? input.file?.lastPathComponent ?? "" : input.text

        for (index, step) in workflow.steps.enumerated() {
            try Task.checkCancellation()
            progress(index)
            switch step.type {
            case .askAI:
                if let file = unreadFile {
                    previous = try await Task.detached { try FileText.read(file) }.value
                    unreadFile = nil
                }
                if previous.count > maxCharacters {
                    previous = String(previous.prefix(maxCharacters))
                    result.wasShortened = true
                }
                previous = try await model.complete(WorkflowPrompt.ask(step.value, about: previous))
                result.output = previous
            case .openApp: try actions.openApp(step.value)
            case .openURL: try actions.openURL(step.value)
            case .setClipboard: actions.setClipboard(WorkflowPlaceholder.fill(step.value, with: previous))
            case .notify: actions.notify(title: workflow.name, body: WorkflowPlaceholder.fill(step.value, with: previous))
            case .startTimer: actions.startTimer(minutes: Int(step.value) ?? 1)
            case .runShortcut: try await actions.runShortcut(step.value)
            case .runMacro: try await actions.runMacro(id: step.value)
            }
        }
        return result
    }
}

// MARK: - Text from files

enum FileText {
    private static let documents: Set<String> = ["rtf", "rtfd", "doc", "docx", "odt", "html", "htm"]
    private static let maxBytes = 50_000_000

    static func read(_ url: URL) throws -> String {
        let name = url.lastPathComponent
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= maxBytes else { throw WorkflowError("\(name) is too big to read.") }

        let ext = url.pathExtension.lowercased()
        let text: String?
        if ext == "pdf" {
            text = PDFDocument(url: url)?.string
        } else if documents.contains(ext) {
            // NSAttributedString's HTML importer needs the main thread and may load remote
            // images, so HTML is read as plain text instead.
            text = ext.hasPrefix("htm") ? try? String(contentsOf: url, encoding: .utf8)
                : try? NSAttributedString(url: url, options: [:], documentAttributes: nil).string
        } else {
            text = try? String(contentsOf: url, encoding: .utf8)
        }
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            throw WorkflowError("Couldn't find any text in \(name).")
        }
        return text
    }
}

// MARK: - The real thing

@MainActor
final class SystemWorkflowActions: WorkflowActions {
    private let timer: TimerModel
    private let macros: MacroService
    /// Called after NotchDeck writes to the clipboard, so that doesn't count as the user copying.
    private let didWriteClipboard: () -> Void

    init(timer: TimerModel, macros: MacroService, didWriteClipboard: @escaping () -> Void) {
        self.timer = timer
        self.macros = macros
        self.didWriteClipboard = didWriteClipboard
    }

    func openApp(_ name: String) throws {
        // Only apps: `Launcher.open` would also open files and any kind of link.
        guard let url = Launcher.applicationURL(named: name) else {
            throw WorkflowError("Couldn't find the app \"\(name)\".")
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    func openURL(_ address: String) throws {
        guard WorkflowRules.isAllowedAddress(address), let url = URL(string: address), NSWorkspace.shared.open(url) else {
            throw WorkflowError("Couldn't open \(address).")
        }
    }

    func setClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        didWriteClipboard()
    }

    func notify(title: String, body: String) {
        Notifier.shared.requestAuthorization()
        Notifier.shared.post(title: title, body: body)
    }

    func startTimer(minutes: Int) { timer.start(seconds: TimeInterval(minutes * 60)) }

    func runShortcut(_ name: String) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        process.arguments = ["run", name]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
                do { try process.run() } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
        didWriteClipboard()
        try Task.checkCancellation()
        guard status == 0 else { throw WorkflowError("The Shortcut \"\(name)\" failed or doesn't exist.") }
    }

    func runMacro(id: String) async throws {
        guard let macro = macros.macros.first(where: { $0.id == id }) else {
            throw WorkflowError("The macro no longer exists.")
        }
        defer { didWriteClipboard() }
        let macros = macros
        let failure: String? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                macros.play(macro) { continuation.resume(returning: $0) }
            }
        } onCancel: {
            DispatchQueue.main.async { macros.stopPlayback() }
        }
        if let failure { throw WorkflowError(failure) }
    }
}
