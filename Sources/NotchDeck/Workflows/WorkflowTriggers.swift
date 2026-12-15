import AppKit

// MARK: - New files

/// Calls back on the main thread for each new, finished file in a folder.
final class FolderWatcher {
    private let pattern: FolderPattern
    private let onFile: (URL) -> Void
    private let queue = DispatchQueue(label: "NotchDeck folder watcher", qos: .utility)
    private var source: DispatchSourceFileSystemObject?
    private var known = Set<String>()
    private var stopped = false
    private var paused = false

    init(pattern: FolderPattern, onFile: @escaping (URL) -> Void) {
        self.pattern = pattern
        self.onFile = onFile
    }

    /// `onFailure` (main thread) is called if the folder can't be read, e.g. access was declined.
    func start(onFailure: @escaping () -> Void) {
        // Off the main thread: macOS may show its "access your Downloads folder?" question here.
        queue.async { [self] in
            guard !stopped else { return }
            let descriptor = open(pattern.folder.path, O_EVTONLY)
            guard descriptor >= 0, let names = names() else {
                if descriptor >= 0 { close(descriptor) }
                DispatchQueue.main.async(execute: onFailure)
                return
            }
            known = names
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write, queue: queue)
            source.setEventHandler { [weak self] in self?.scan() }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            self.source = source
        }
    }

    func stop() {
        queue.async { [self] in
            stopped = true
            source?.cancel()
            source = nil
        }
    }

    /// While paused, new files are treated as already there: a Shortcut or macro that saves
    /// into the watched folder must not start its own workflow again, forever.
    func setPaused(_ on: Bool) {
        queue.async { [self] in
            scan()
            paused = on
        }
    }

    private func names() -> Set<String>? {
        (try? FileManager.default.contentsOfDirectory(atPath: pattern.folder.path)).map(Set.init)
    }

    private func scan() {
        guard let current = names() else { return }
        let new = current.subtracting(known)
        known = current
        guard !paused else { return }
        for name in new.sorted() where pattern.matches(name) {
            waitUntilComplete(pattern.folder.appendingPathComponent(name), lastSize: -1, attempts: 600)
        }
    }

    /// A file may still be copying: wait until its size stops changing (10 minutes at most).
    private func waitUntilComplete(_ url: URL, lastSize: Int, attempts: Int) {
        queue.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, !self.stopped, attempts > 0,
                  let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  attributes[.type] as? FileAttributeType != .typeDirectory else { return }
            let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
            if size == lastSize && size > 0 {
                DispatchQueue.main.async { self.onFile(url) }
            } else {
                self.waitUntilComplete(url, lastSize: size, attempts: attempts - 1)
            }
        }
    }
}

// MARK: - Copied text

/// Notices when the user copies text. Skips what password managers mark as private.
final class CopiedTextWatcher {
    private var timer: Timer?
    private var lastChangeCount = 0
    var onText: ((String) -> Void)?
    /// While true, changes are skipped (e.g. a macro is pressing ⌘C).
    var isSuspended: () -> Bool = { false }

    var isRunning: Bool { timer != nil }

    func start() {
        guard timer == nil else { return }
        ignoreCurrent()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.poll() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func ignoreCurrent() { lastChangeCount = NSPasteboard.general.changeCount }

    private func poll() {
        let count = NSPasteboard.general.changeCount
        guard count != lastChangeCount else { return }
        lastChangeCount = count
        guard !isSuspended(), let text = Self.currentText() else { return }
        onText?(text)
    }

    /// The text on the clipboard, or nil if there's none or it's marked private.
    static func currentText() -> String? {
        let pasteboard = NSPasteboard.general
        let types = Set((pasteboard.types ?? []).map(\.rawValue))
        guard types.isDisjoint(with: ClipboardMonitor.ignoredTypes), !types.contains(NSPasteboard.PasteboardType.fileURL.rawValue),
              let text = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return nil }
        return text
    }
}

// MARK: - Time and meetings

struct UpcomingMeeting: Equatable {
    let id: String
    let title: String
    let start: Date
}

/// Decides what's due. Pure, so the timing rules can be tested; `WorkflowService` asks it every few seconds.
struct WorkflowClock {
    /// A run missed by more than this (the Mac was asleep) is skipped rather than done late.
    static let grace: TimeInterval = 15 * 60

    private var lastCheck: Date
    private var announced: [String: Date] = [:]

    init(now: Date) { lastCheck = now }

    mutating func due(_ workflows: [Workflow], now: Date, calendar: Calendar = .current,
                      meetings: (DateInterval) -> [UpcomingMeeting]) -> [(workflow: Workflow, input: WorkflowInput)] {
        var due: [(Workflow, WorkflowInput)] = []
        let from = max(lastCheck, now.addingTimeInterval(-Self.grace))
        for workflow in workflows {
            switch workflow.trigger.type {
            case .schedule:
                if let next = CronSchedule(workflow.trigger.value)?.next(after: from, calendar: calendar), next <= now {
                    due.append((workflow, WorkflowInput()))
                }
            case .beforeMeeting:
                guard let minutes = Int(workflow.trigger.value) else { continue }
                // Also catches a meeting that was added less than `minutes` before it starts.
                let window = DateInterval(start: now, duration: TimeInterval(minutes * 60))
                for meeting in meetings(window) where meeting.start > now && meeting.start <= window.end {
                    let key = "\(workflow.id)|\(meeting.id)|\(meeting.start.timeIntervalSince1970)"
                    guard announced[key] == nil else { continue }
                    announced[key] = meeting.start
                    due.append((workflow, WorkflowInput(text: meeting.title)))
                }
            default:
                break
            }
        }
        announced = announced.filter { $0.value > now }
        lastCheck = max(lastCheck, now)
        return due
    }
}
