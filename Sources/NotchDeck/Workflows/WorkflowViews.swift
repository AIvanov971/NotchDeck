import SwiftUI
import AppKit

// MARK: - Words for triggers and steps

extension WorkflowTrigger.Kind {
    var title: String {
        switch self {
        case .manual: "I click Run"
        case .hotkey: "I press a shortcut"
        case .schedule: "It's time"
        case .clipboardChanged: "I copy text"
        case .fileAdded: "A file appears"
        case .beforeMeeting: "A meeting is coming up"
        }
    }

    var symbol: String {
        switch self {
        case .manual: "hand.tap"
        case .hotkey: "command"
        case .schedule: "clock"
        case .clipboardChanged: "doc.on.clipboard"
        case .fileAdded: "folder.badge.plus"
        case .beforeMeeting: "calendar"
        }
    }
}

extension WorkflowTrigger {
    /// Follows "When …", e.g. "I copy text", "it's 9:00 on weekdays".
    var summary: String {
        switch type {
        case .manual: return "I click Run"
        case .hotkey: return "I press \(Hotkey.parse(value)?.symbols ?? "a shortcut")"
        case .clipboardChanged: return "I copy text"
        case .beforeMeeting: return "a meeting starts in \(value) min"
        case .fileAdded:
            guard let pattern = FolderPattern(value) else { return "a file appears" }
            let kind = pattern.extensions.isEmpty ? "file" : pattern.extensions.sorted().map { $0.uppercased() }.joined(separator: " or ")
            return "a new \(kind) appears in \(pattern.folder.lastPathComponent)"
        case .schedule:
            guard let schedule = CronSchedule(value) else { return "it's time" }
            guard let simple = schedule.simple else { return "the schedule says so (\(value))" }
            return "it's \(String(format: "%d:%02d", simple.hour, simple.minute)) \(Self.days(simple.weekdays))"
        }
    }

    private static func days(_ days: Set<Int>) -> String {
        if days.count == 7 { return "every day" }
        if days == [1, 2, 3, 4, 5] { return "on weekdays" }
        if days == [0, 6] { return "on weekends" }
        let names = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        return "on " + [1, 2, 3, 4, 5, 6, 0].filter(days.contains).map { names[$0] }.joined(separator: ", ")
    }
}

extension WorkflowStep.Kind {
    var title: String {
        switch self {
        case .openApp: "Open app"
        case .openURL: "Open web address"
        case .askAI: "Ask AI"
        case .setClipboard: "Copy to clipboard"
        case .notify: "Show notification"
        case .startTimer: "Start timer"
        case .runShortcut: "Run Shortcut"
        case .runMacro: "Play macro"
        }
    }

    var symbol: String {
        switch self {
        case .openApp: "app.badge"
        case .openURL: "link"
        case .askAI: "sparkles"
        case .setClipboard: "doc.on.clipboard"
        case .notify: "bell"
        case .startTimer: "timer"
        case .runShortcut: "square.2.layers.3d"
        case .runMacro: "bolt.fill"
        }
    }
}

extension WorkflowStep {
    func summary(macros: [Macro]) -> String {
        switch type {
        case .openApp: "Open \(value)"
        case .openURL: "Open \(value)"
        case .askAI: "Ask AI: \(value)"
        case .setClipboard: value == WorkflowPlaceholder.previous ? "Copy the result" : "Copy \"\(readable)\""
        case .notify: value == WorkflowPlaceholder.previous ? "Show the result" : "Notify: \(readable)"
        case .startTimer: "Start a \(value)-minute timer"
        case .runShortcut: "Run the Shortcut \"\(value)\""
        case .runMacro: "Play the macro \"\(macros.first { $0.id == value }?.name ?? value)\""
        }
    }

    private var readable: String { value.replacingOccurrences(of: WorkflowPlaceholder.previous, with: "[result]") }
}

// MARK: - Controls
// The island usually isn't the active window, and macOS draws its own switches and buttons
// grey there, so on and off would look the same.

private struct IslandSwitchStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Capsule()
                .fill(configuration.isOn ? Color.purple : Color.white.opacity(0.18))
                .frame(width: 26, height: 15)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(.white).padding(2)
                }
                .animation(.easeOut(duration: 0.15), value: configuration.isOn)
                .opacity(isEnabled ? 1 : 0.4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

private struct IslandButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(prominent && isEnabled ? Color.purple : Color.white.opacity(0.14),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .opacity(!isEnabled ? 0.4 : configuration.isPressed ? 0.7 : 1)
            .contentShape(Rectangle())
    }
}

// MARK: - The tab: workflows or macros

struct AutomationTab: View {
    let workflows: WorkflowService
    let macros: MacroService
    @Bindable var settings: AppSettings

    var body: some View {
        // A recording or playback is always shown, whichever list was open.
        if settings.showsMacroList || macros.state != .idle {
            MacrosWidget(service: macros) { picker }
        } else {
            WorkflowsWidget(service: workflows, macros: macros) { picker }
        }
    }

    private var picker: some View {
        HStack(spacing: 10) {
            option("Workflows", showsMacros: false)
            option("Macros", showsMacros: true)
        }
    }

    private func option(_ title: String, showsMacros: Bool) -> some View {
        let selected = settings.showsMacroList == showsMacros
        return Button { settings.showsMacroList = showsMacros } label: {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .textCase(.uppercase)
                .foregroundStyle(.white.opacity(selected ? 0.9 : 0.4))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct WorkflowsWidget<Picker: View>: View {
    let service: WorkflowService
    let macros: MacroService
    @ViewBuilder let picker: Picker

    var body: some View {
        Group {
            if case .review(let draft) = service.composer {
                Card { DraftReview(service: service, macros: macros, draft: draft) }
            } else {
                HStack(spacing: 12) {
                    Card { WorkflowComposer(service: service) }
                        .frame(width: 240)
                    Card { library }
                }
            }
        }
        .onAppear { service.refreshModelStatus() }
    }

    private var library: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                picker
                Spacer()
                Button { AppDelegate.shared?.showWorkflowStudio(selecting: nil) } label: {
                    Label("Studio", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.6))
            }
            if service.workflows.isEmpty {
                VStack(spacing: 4) {
                    Image(systemName: "wand.and.stars").font(.system(size: 20))
                    Text("Say what should happen and when. You check it before it runs.")
                        .font(.system(size: 11))
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(.white.opacity(0.5))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 4) {
                        ForEach(service.workflows.reversed()) { WorkflowRow(service: service, workflow: $0) }
                    }
                }
            }
        }
    }
}

// MARK: - Composer

private struct WorkflowComposer: View {
    @Bindable var service: WorkflowService
    @FocusState private var focused: Bool

    private var isEmpty: Bool { service.request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("New workflow").cardTitle()
            if service.composer == .generating {
                Text(service.request)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(3)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Thinking…").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                    Spacer()
                    Button("Cancel") { service.cancelRequest() }.buttonStyle(IslandButtonStyle())
                }
            } else {
                TextField("Workflow request", text: $service.request,
                          prompt: Text("When I copy text, translate it to English").foregroundStyle(.white.opacity(0.35)),
                          axis: .vertical)
                    .labelsHidden()
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .lineLimit(3, reservesSpace: true)
                    .padding(7)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .focused($focused)
                    .onSubmit { service.createFromRequest() }
                    .onExitCommand { focused = false }
                HStack(spacing: 6) {
                    status
                    Spacer(minLength: 4)
                    Button { service.createFromRequest() } label: { Label("Create", systemImage: "sparkles") }
                        .buttonStyle(IslandButtonStyle(prominent: true))
                        .disabled(isEmpty)
                }
            }
        }
        .onChange(of: focused) { service.isTyping = focused }
        .onDisappear { service.isTyping = false }
    }

    @ViewBuilder private var status: some View {
        if let error = service.composerError {
            Text(error)
                .font(.system(size: 10))
                .foregroundStyle(.orange)
                .lineLimit(3)
                .help(error)
        } else {
            switch service.modelStatus {
            case .unknown:
                EmptyView()
            case .ready(let name, _):
                Text(OllamaClient.isCloud(name) ? "\(name), not on this Mac" : "\(name), on this Mac")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
            case .unavailable(let reason):
                OllamaHelp(reason: reason) { service.refreshModelStatus() }
            }
        }
    }
}

/// What's wrong with Ollama and the one button that helps.
private struct OllamaHelp: View {
    let reason: String
    let retry: () -> Void

    private var app: URL? { Launcher.applicationURL(named: "Ollama") }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(app == nil ? "Needs the free Ollama app." : reason)
                .foregroundStyle(.orange)
                .lineLimit(2)
            Button(app == nil ? "Get Ollama" : "Open Ollama") {
                NSWorkspace.shared.open(app ?? URL(string: "https://ollama.com/download")!)
                DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: retry)
            }
            .buttonStyle(.plain)
            .underline()
            .foregroundStyle(.white.opacity(0.7))
        }
        .font(.system(size: 10))
    }
}

// MARK: - Draft review

/// The model's proposal. Nothing is saved or run until a button here is clicked.
private struct DraftReview: View {
    let service: WorkflowService
    let macros: MacroService
    let draft: WorkflowDraft

    var body: some View {
        let problems = service.problems(draft.workflow)
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(draft.workflow.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 5) {
                        line(draft.workflow.trigger.type.symbol, "When \(draft.workflow.trigger.summary)", .purple)
                        ForEach(draft.workflow.steps) { step in
                            line(step.type.symbol, step.summary(macros: macros.macros), .white.opacity(0.7))
                        }
                        ForEach(problems, id: \.self) { line("exclamationmark.triangle.fill", $0, .orange) }
                        if let unsupported = draft.unsupported {
                            line("questionmark.circle.fill", "Not included: \(unsupported)", .orange)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 6) {
                Button { service.acceptDraft(enable: true) } label: { Text("Turn on").frame(maxWidth: .infinity) }
                    .buttonStyle(IslandButtonStyle(prominent: true))
                    .disabled(!problems.isEmpty)
                Button {
                    if let id = service.acceptDraft(enable: false) { AppDelegate.shared?.showWorkflowStudio(selecting: id) }
                } label: { Text("Edit…").frame(maxWidth: .infinity) }
                Button { service.cancelRequest() } label: { Text("Back").frame(maxWidth: .infinity) }
            }
            .buttonStyle(IslandButtonStyle())
            .frame(width: 92)
        }
    }

    private func line(_ symbol: String, _ text: String, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol).font(.system(size: 10)).foregroundStyle(color).frame(width: 14)
            Text(text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Library row

private struct WorkflowRow: View {
    let service: WorkflowService
    let workflow: Workflow

    private var isRunning: Bool { service.running?.workflowID == workflow.id }

    var body: some View {
        let problem = service.problems(workflow).first ?? service.triggerProblem(workflow)
        HStack(spacing: 8) {
            Toggle("\(workflow.name) is on", isOn: Binding(
                get: { workflow.enabled },
                set: { service.setEnabled(workflow.id, $0) }))
                .labelsHidden()
                .toggleStyle(IslandSwitchStyle())
                .disabled(!workflow.enabled && !service.problems(workflow).isEmpty)
            VStack(alignment: .leading, spacing: 1) {
                Text(workflow.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                detail(problem: problem)
                    .font(.system(size: 10))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            RoundButton(symbol: "pencil", size: 22) { AppDelegate.shared?.showWorkflowStudio(selecting: workflow.id) }
                .help("Edit in Workflow Studio")
            RoundButton(symbol: isRunning ? "stop.fill" : "play.fill", size: 22) {
                isRunning ? service.stopRun() : service.runNow(workflow)
            }
            .disabled(!service.problems(workflow).isEmpty)
            .help(isRunning ? "Stop" : "Run now")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    @ViewBuilder private func detail(problem: String?) -> some View {
        if let running = service.running, isRunning {
            Text("Running step \(running.step + 1) of \(running.total)…").foregroundStyle(.purple)
        } else if let text = problem ?? service.lastRuns[workflow.id]?.error {
            Text(text).foregroundStyle(.orange).help(text)
        } else {
            Text("When \(workflow.trigger.summary)").foregroundStyle(.white.opacity(0.5))
        }
    }
}
