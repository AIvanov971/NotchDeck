import AppKit
import EventKit
import Observation

/// The workflow library: creates workflows from sentences, watches their triggers and runs them.
/// Runs happen one at a time, in the order they were triggered.
@Observable
final class WorkflowService {
    /// The "describe what you want" box in the notch.
    enum Composer: Equatable {
        case idle
        case generating
        case review(WorkflowDraft)
    }

    struct Running: Equatable {
        let workflowID: String
        let name: String
        var step: Int
        let total: Int
    }

    struct LastRun: Equatable {
        let date: Date
        var output: String?
        var error: String?
        var wasShortened = false
    }

    enum ModelStatus: Equatable {
        case unknown
        case ready(name: String, installed: [String])
        case unavailable(String)
    }

    private(set) var workflows: [Workflow] = []
    private(set) var composer: Composer = .idle
    private(set) var running: Running?
    private(set) var lastRuns: [String: LastRun] = [:]
    private(set) var modelStatus: ModelStatus = .unknown
    /// Triggers that couldn't be set up, by workflow (e.g. the shortcut is taken).
    private var triggerProblems: [String: String] = [:]
    var request = ""
    var composerError: String?
    /// The request field has the keyboard: the island stays open while the user types.
    var isTyping = false

    @ObservationIgnored private let store: WorkflowStore?
    @ObservationIgnored private let timer: TimerModel
    @ObservationIgnored private let macros: MacroService
    @ObservationIgnored private let calendar: CalendarModel
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private let model: OllamaModel

    @ObservationIgnored private var started = false
    @ObservationIgnored private var isPreview = false
    @ObservationIgnored private var hotkeyIDs: [UInt32] = []
    @ObservationIgnored private var folderWatchers: [String: (pattern: String, watcher: FolderWatcher)] = [:]
    @ObservationIgnored private let copiedText = CopiedTextWatcher()
    @ObservationIgnored private var clock = WorkflowClock(now: Date())
    @ObservationIgnored private var clockTimer: Timer?
    @ObservationIgnored private var queue: [(id: String, input: WorkflowInput, byHand: Bool)] = []
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var composeTask: Task<Void, Never>?
    @ObservationIgnored private var pendingSaves: [String: DispatchWorkItem] = [:]
    private static let maxQueued = 20

    init(timer: TimerModel, macros: MacroService, calendar: CalendarModel,
         settings: AppSettings = .shared, store: WorkflowStore? = WorkflowStore()) {
        self.timer = timer
        self.macros = macros
        self.calendar = calendar
        self.settings = settings
        self.store = store
        model = OllamaModel(chosen: { settings.workflowModel })
        workflows = store?.loadAll() ?? []
        copiedText.onText = { [weak self] in self?.textCopied($0) }
        copiedText.isSuspended = { [weak self] in self?.isDrivingOtherApps ?? false }
    }

    var context: WorkflowContext { WorkflowContext(macros: macros.macros) }

    func problems(_ workflow: Workflow) -> [String] { WorkflowRules.problems(workflow, context: context) }

    /// Why an enabled workflow can't start by itself right now, if so.
    func triggerProblem(_ workflow: Workflow) -> String? {
        if workflow.enabled && workflow.trigger.type == .beforeMeeting && !calendar.hasAccess && !calendar.canRequest {
            return "NotchDeck needs calendar access (Settings → Permissions)."
        }
        return triggerProblems[workflow.id]
    }

    // MARK: Lifecycle

    func start() {
        started = true
        clock = WorkflowClock(now: Date())
        refreshTriggers()
    }

    func shutdown() {
        started = false
        for (id, work) in pendingSaves {
            work.cancel()
            if let workflow = workflows.first(where: { $0.id == id }) { persist(workflow) }
        }
        pendingSaves = [:]
        queue = []
        runTask?.cancel()
        cancelRequest()
        refreshTriggers()
    }

    // MARK: Library

    func add(_ workflow: Workflow) {
        workflows.append(workflow)
        persist(workflow)
        refreshTriggers()
    }

    func update(_ workflow: Workflow) {
        guard let index = workflows.firstIndex(where: { $0.id == workflow.id }) else { return }
        let old = workflows[index]
        workflows[index] = workflow
        // Edits arrive per keystroke; write the file once typing pauses.
        pendingSaves[workflow.id]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingSaves[workflow.id] = nil
            if let latest = self.workflows.first(where: { $0.id == workflow.id }) { self.persist(latest) }
            self.refreshTriggers()
        }
        pendingSaves[workflow.id] = work
        if old.enabled != workflow.enabled {
            work.perform()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
        }
    }

    func delete(id: String) {
        pendingSaves.removeValue(forKey: id)?.cancel()
        workflows.removeAll { $0.id == id }
        queue.removeAll { $0.id == id }
        lastRuns[id] = nil
        if running?.workflowID == id { stopRun() }
        store?.delete(id: id)
        refreshTriggers()
    }

    /// Turning on is refused while something is missing; `problems` says what.
    func setEnabled(_ id: String, _ on: Bool) {
        guard var workflow = workflows.first(where: { $0.id == id }), !on || problems(workflow).isEmpty else { return }
        workflow.enabled = on
        update(workflow)
        if on { askForPermissions(workflow) }
    }

    /// Asks now, while the user is looking, rather than in the middle of the first run.
    private func askForPermissions(_ workflow: Workflow) {
        if workflow.trigger.type == .beforeMeeting && calendar.canRequest { calendar.requestAccess() }
        if workflow.steps.contains(where: { [.notify, .startTimer].contains($0.type) }) {
            Notifier.shared.requestAuthorization()
        }
    }

    private func persist(_ workflow: Workflow) {
        do {
            try store?.save(workflow)
        } catch {
            composerError = "Couldn't save \"\(workflow.name)\": \(error.localizedDescription)"
        }
    }

    // MARK: Sentence → workflow

    func refreshModelStatus() {
        guard !isPreview else { return }
        Task { @MainActor in
            do {
                let installed = try await model.client.models()
                modelStatus = .ready(name: try await model.name(), installed: installed)
            } catch {
                modelStatus = .unavailable(error.localizedDescription)
            }
        }
    }

    func createFromRequest() {
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, composer == .idle else { return }
        composerError = nil
        composer = .generating
        isTyping = false
        let context = context
        composeTask = Task { @MainActor in
            do {
                let draft = try await WorkflowGenerator(model: model).draft(from: text, context: context)
                guard !Task.isCancelled else { return }
                composer = .review(draft)
            } catch {
                guard !Task.isCancelled else { return }
                composer = .idle
                composerError = error.localizedDescription
                refreshModelStatus()
            }
        }
    }

    /// Stops generating, or drops the draft. The sentence stays so it can be changed.
    func cancelRequest() {
        composeTask?.cancel()
        composeTask = nil
        composer = .idle
    }

    /// Saves the reviewed draft; it's turned on only if nothing is missing.
    @discardableResult
    func acceptDraft(enable: Bool) -> String? {
        guard case .review(let draft) = composer else { return nil }
        add(draft.workflow)
        if enable { setEnabled(draft.workflow.id, true) }
        composer = .idle
        request = ""
        return draft.workflow.id
    }

    // MARK: Triggers

    /// Workflows that may start by themselves.
    private var active: [Workflow] {
        started ? workflows.filter { $0.enabled && problems($0).isEmpty } : []
    }

    /// Makes the shortcuts, watchers and timers match the enabled workflows.
    private func refreshTriggers() {
        let active = active
        var problems: [String: String] = [:]

        for id in hotkeyIDs { GlobalHotkeys.shared.unregister(id) }
        hotkeyIDs = []
        for workflow in active where workflow.trigger.type == .hotkey {
            guard let hotkey = Hotkey.parse(workflow.trigger.value) else { continue }
            let id = workflow.id
            if let registered = GlobalHotkeys.shared.register(hotkey, action: { [weak self] in
                self?.enqueue(id, WorkflowInput(text: CopiedTextWatcher.currentText() ?? ""))
            }) {
                hotkeyIDs.append(registered)
            } else {
                problems[id] = "\(hotkey.symbols) is already in use."
            }
        }

        let folders = active.filter { $0.trigger.type == .fileAdded }
        for (id, entry) in folderWatchers where !folders.contains(where: { $0.id == id && $0.trigger.value == entry.pattern }) {
            entry.watcher.stop()
            folderWatchers[id] = nil
        }
        for workflow in folders where folderWatchers[workflow.id] == nil {
            guard let pattern = FolderPattern(workflow.trigger.value) else { continue }
            let id = workflow.id
            let watcher = FolderWatcher(pattern: pattern) { [weak self] in self?.enqueue(id, WorkflowInput(file: $0)) }
            folderWatchers[id] = (workflow.trigger.value, watcher)
            watcher.start { [weak self] in
                self?.folderWatchers[id] = nil
                self?.triggerProblems[id] = "NotchDeck isn't allowed to read \(pattern.folder.lastPathComponent). Allow it in Privacy & Security → Files & Folders."
            }
        }

        if active.contains(where: { $0.trigger.type == .clipboardChanged }) { copiedText.start() } else { copiedText.stop() }

        let needsClock = active.contains { [.schedule, .beforeMeeting].contains($0.trigger.type) }
        if needsClock && clockTimer == nil {
            clock = WorkflowClock(now: Date())
            let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in self?.checkClock() }
            timer.tolerance = 2
            RunLoop.main.add(timer, forMode: .common)
            clockTimer = timer
        } else if !needsClock {
            clockTimer?.invalidate()
            clockTimer = nil
        }
        triggerProblems = problems
    }

    private func checkClock() {
        for item in clock.due(active, now: Date(), meetings: { calendar.meetings(startingIn: $0) }) {
            enqueue(item.workflow.id, item.input)
        }
    }

    private func textCopied(_ text: String) {
        for workflow in active where workflow.trigger.type == .clipboardChanged {
            // Only the latest text matters if the user copies several things in a row.
            queue.removeAll { $0.id == workflow.id }
            enqueue(workflow.id, WorkflowInput(text: text))
        }
    }

    /// A macro or Shortcut is at work: what it copies must not start workflows (or loop forever).
    private var isDrivingOtherApps: Bool {
        if macros.isPlaying { return true }
        guard let running, let workflow = workflows.first(where: { $0.id == running.workflowID }),
              workflow.steps.indices.contains(running.step) else { return false }
        return [.runMacro, .runShortcut].contains(workflow.steps[running.step].type)
    }

    // MARK: Running

    /// The Run button. Uses the same kind of input the trigger would give.
    func runNow(_ workflow: Workflow) {
        var input = WorkflowInput()
        switch workflow.trigger.type {
        case .manual, .hotkey, .clipboardChanged:
            input.text = CopiedTextWatcher.currentText() ?? ""
        case .fileAdded:
            guard let file = FolderPattern(workflow.trigger.value)?.newestFile() else {
                lastRuns[workflow.id] = LastRun(date: Date(), error: "There's no matching file in the folder to try it on.")
                return
            }
            input.file = file
        case .beforeMeeting:
            let soon = DateInterval(start: Date(), duration: 24 * 3600)
            input.text = calendar.meetings(startingIn: soon).first?.title ?? "Example meeting"
        case .schedule:
            break
        }
        enqueue(workflow.id, input, byHand: true)
    }

    func stopRun() {
        runTask?.cancel()
    }

    private func enqueue(_ id: String, _ input: WorkflowInput, byHand: Bool = false) {
        guard queue.count < Self.maxQueued else {
            lastRuns[id] = LastRun(date: Date(), error: "Skipped: too many runs are waiting.")
            return
        }
        queue.append((id, input, byHand))
        runNext()
    }

    private func runNext() {
        guard running == nil, !queue.isEmpty else { return }
        let next = queue.removeFirst()
        guard let workflow = workflows.first(where: { $0.id == next.id }), problems(workflow).isEmpty else {
            runNext()
            return
        }
        running = Running(workflowID: workflow.id, name: workflow.name, step: 0, total: workflow.steps.count)
        runTask = Task { @MainActor in
            let copiedText = copiedText
            let actions = SystemWorkflowActions(timer: timer, macros: macros) { copiedText.ignoreCurrent() }
            let watcher = folderWatchers[workflow.id]?.watcher
            var last = LastRun(date: Date())
            do {
                let result = try await WorkflowRunner.run(workflow, input: next.input, model: model, actions: actions) {
                    running?.step = $0
                    watcher?.setPaused([.runMacro, .runShortcut].contains(workflow.steps[$0].type))
                }
                last.output = result.output
                last.wasShortened = result.wasShortened
            } catch is CancellationError {
                last.error = "Stopped."
            } catch {
                last.error = error.localizedDescription
                // Nobody is watching a run that started by itself, so say that it failed.
                if !next.byHand { actions.notify(title: "\"\(workflow.name)\" didn't finish", body: error.localizedDescription) }
            }
            watcher?.setPaused(false)
            if workflows.contains(where: { $0.id == workflow.id }) { lastRuns[workflow.id] = last }
            running = nil
            runTask = nil
            runNext()
        }
    }

    // MARK: Preview support

    func loadPreview(workflows: [Workflow], composer: Composer, modelStatus: ModelStatus) {
        isPreview = true
        self.workflows = workflows
        self.composer = composer
        self.modelStatus = modelStatus
    }
}

extension FolderPattern {
    /// The most recently added matching file, for trying a workflow out.
    func newestFile() -> URL? {
        let keys: [URLResourceKey] = [.addedToDirectoryDateKey, .isRegularFileKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        return files.compactMap { url -> (URL, Date)? in
            guard matches(url.lastPathComponent), let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true else { return nil }
            return (url, values.addedToDirectoryDate ?? .distantPast)
        }
        .max { $0.1 < $1.1 }?.0
    }
}

extension CalendarModel {
    /// Timed events that start within the interval, soonest first.
    func meetings(startingIn interval: DateInterval) -> [UpcomingMeeting] {
        events(in: interval)
            .filter { !$0.isAllDay && $0.startDate >= interval.start && $0.startDate <= interval.end }
            .sorted { $0.startDate < $1.startDate }
            .map { UpcomingMeeting(id: $0.calendarItemIdentifier, title: $0.title ?? "Untitled", start: $0.startDate) }
    }
}
