import SwiftUI
import AppKit

/// The window for building and changing workflows step by step.
struct WorkflowStudioView: View {
    let service: WorkflowService
    let macros: MacroService
    @ViewState private var selection: String?

    init(service: WorkflowService, macros: MacroService, initialSelection: String?) {
        self.service = service
        self.macros = macros
        _selection = ViewState(initialValue: initialSelection ?? service.workflows.last?.id)
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                List(selection: $selection) {
                    ForEach(service.workflows.reversed()) { workflow in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(workflow.name).lineLimit(1)
                            Text(workflow.enabled ? "On" : "Off").font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(workflow.id)
                    }
                }
                Divider()
                HStack(spacing: 2) {
                    Button { newWorkflow() } label: { Image(systemName: "plus") }.help("New workflow")
                    Button { deleteSelected() } label: { Image(systemName: "minus") }
                        .help("Delete workflow")
                        .disabled(selection == nil)
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(8)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 210)
        } detail: {
            if let id = selection, service.workflows.contains(where: { $0.id == id }) {
                WorkflowEditor(service: service, macros: macros, workflowID: id).id(id)
            } else {
                ContentUnavailableView("No workflow selected", systemImage: "wand.and.stars",
                                       description: Text("Describe one in the notch, or click + to build one step by step."))
            }
        }
        .frame(minWidth: 720, minHeight: 480)
    }

    private func newWorkflow() {
        var workflow = Workflow()
        workflow.steps = [WorkflowStep(.notify, "Hello from NotchDeck!")]
        service.add(workflow)
        selection = workflow.id
    }

    private func deleteSelected() {
        guard let id = selection, let workflow = service.workflows.first(where: { $0.id == id }) else { return }
        let alert = NSAlert()
        alert.messageText = "Delete \"\(workflow.name)\"?"
        alert.informativeText = "This removes the workflow and its file. It can't be undone."
        alert.addButton(withTitle: "Delete").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        service.delete(id: id)
        selection = service.workflows.last?.id
    }
}

private struct WorkflowEditor: View {
    let service: WorkflowService
    let macros: MacroService
    let workflowID: String

    private var workflow: Binding<Workflow> {
        Binding(get: { service.workflows.first { $0.id == workflowID } ?? Workflow() },
                set: { service.update($0) })
    }

    var body: some View {
        let current = workflow.wrappedValue
        let problems = service.problems(current)
        Form {
            Section {
                TextField("Name", text: workflow.name)
                Toggle("On", isOn: Binding(get: { current.enabled }, set: { service.setEnabled(workflowID, $0) }))
                    .disabled(!current.enabled && !problems.isEmpty)
                if let request = current.request {
                    LabeledContent("Made from") { Text(request).foregroundStyle(.secondary).textSelection(.enabled) }
                }
                ForEach(problems + [service.triggerProblem(current)].compactMap { $0 }, id: \.self) { problem in
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout)
                }
            }
            Section("When") { TriggerEditor(trigger: workflow.trigger) }
            Section("Do this, in order") {
                ForEach(workflow.steps) { $step in
                    StepEditor(step: $step, macros: macros.macros,
                               canMoveUp: step.id != current.steps.first?.id,
                               canMoveDown: step.id != current.steps.last?.id) { move(step.id, by: $0) } delete: {
                        workflow.wrappedValue.steps.removeAll { $0.id == step.id }
                    }
                }
                Menu("Add step") {
                    ForEach(WorkflowStep.Kind.allCases) { kind in
                        Button { workflow.wrappedValue.steps.append(WorkflowStep(kind, Self.startValue(kind))) } label: {
                            Label(kind.title, systemImage: kind.symbol)
                        }
                    }
                }
                .fixedSize()
            }
            Section("Try it") { tryIt(current, ready: problems.isEmpty) }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private func tryIt(_ current: Workflow, ready: Bool) -> some View {
        HStack {
            if let running = service.running, running.workflowID == workflowID {
                ProgressView().controlSize(.small)
                Text("Step \(running.step + 1) of \(running.total)").foregroundStyle(.secondary)
                Spacer()
                Button("Stop") { service.stopRun() }
            } else {
                Text(Self.tryHint(current.trigger.type)).foregroundStyle(.secondary).font(.callout)
                Spacer()
                Button("Run now") { service.runNow(current) }.disabled(!ready)
            }
        }
        if let last = service.lastRuns[workflowID] {
            if let error = last.error {
                Label(error, systemImage: "xmark.circle.fill").foregroundStyle(.orange)
            } else {
                Label("Finished at \(last.date.formatted(date: .omitted, time: .standard))", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
            if last.wasShortened {
                Text("The text was long, so only its beginning was used.").font(.callout).foregroundStyle(.secondary)
            }
            if let output = last.output { Text(output).textSelection(.enabled) }
        }
    }

    private static func tryHint(_ kind: WorkflowTrigger.Kind) -> String {
        switch kind {
        case .manual, .hotkey, .clipboardChanged: "Uses the text on your clipboard."
        case .fileAdded: "Uses the newest matching file."
        case .beforeMeeting: "Uses your next meeting."
        case .schedule: "Runs the steps right away."
        }
    }

    private static func startValue(_ kind: WorkflowStep.Kind) -> String {
        switch kind {
        case .setClipboard, .notify: WorkflowPlaceholder.previous
        case .startTimer: "25"
        default: ""
        }
    }

    private func move(_ id: UUID, by offset: Int) {
        guard let index = workflow.wrappedValue.steps.firstIndex(where: { $0.id == id }),
              workflow.wrappedValue.steps.indices.contains(index + offset) else { return }
        workflow.wrappedValue.steps.swapAt(index, index + offset)
    }
}

// MARK: - Trigger

private struct TriggerEditor: View {
    @Binding var trigger: WorkflowTrigger

    var body: some View {
        Picker("Start when", selection: Binding(get: { trigger.type }, set: { kind in
            guard kind != trigger.type else { return }
            trigger = WorkflowTrigger(type: kind, value: Self.startValue(kind))
        })) {
            ForEach(WorkflowTrigger.Kind.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
        }
        switch trigger.type {
        case .manual:
            EmptyView()
        case .clipboardChanged:
            Text("Runs for every text you copy. Passwords copied from a password manager are skipped.")
                .font(.callout).foregroundStyle(.secondary)
        case .hotkey:
            HotkeySettingRow(title: "Shortcut", text: $trigger.value) {}
        case .schedule:
            schedule
        case .fileAdded:
            folder
        case .beforeMeeting:
            let minutes = Binding(get: { Int(trigger.value) ?? 10 }, set: { trigger.value = String($0) })
            Stepper("\(minutes.wrappedValue) minutes before it starts", value: minutes, in: 1...120)
        }
    }

    private static func startValue(_ kind: WorkflowTrigger.Kind) -> String {
        switch kind {
        case .schedule: "0 9 * * 1-5"
        case .fileAdded: "~/Downloads"
        case .beforeMeeting: "10"
        default: ""
        }
    }

    @ViewBuilder private var schedule: some View {
        if let simple = CronSchedule(trigger.value)?.simple {
            DatePicker("At", selection: Binding(
                get: { Calendar.current.date(bySettingHour: simple.hour, minute: simple.minute, second: 0, of: Date()) ?? Date() },
                set: { date in
                    var new = simple
                    let time = Calendar.current.dateComponents([.hour, .minute], from: date)
                    new.hour = time.hour ?? 9
                    new.minute = time.minute ?? 0
                    trigger.value = new.cron
                }), displayedComponents: .hourAndMinute)
            LabeledContent("On") {
                HStack(spacing: 4) {
                    ForEach([1, 2, 3, 4, 5, 6, 0], id: \.self) { day in
                        Toggle(Calendar.current.shortWeekdaySymbols[day], isOn: Binding(
                            get: { simple.weekdays.contains(day) },
                            set: { on in
                                var new = simple
                                if on { new.weekdays.insert(day) } else { new.weekdays.remove(day) }
                                // An empty choice would mean "every day" in cron.
                                if !new.weekdays.isEmpty { trigger.value = new.cron }
                            }))
                            .toggleStyle(.button)
                            .controlSize(.small)
                    }
                }
            }
        } else {
            TextField("Schedule (cron)", text: $trigger.value, prompt: Text("0 9 * * 1-5"))
                .monospaced()
        }
    }

    @ViewBuilder private var folder: some View {
        let pattern = FolderPattern(trigger.value)
        LabeledContent("Folder") {
            HStack {
                Text(pattern.map { ($0.folder.path as NSString).abbreviatingWithTildeInPath } ?? "None")
                    .foregroundStyle(.secondary)
                Button("Choose…") { chooseFolder(keeping: pattern) }
            }
        }
        TextField("File types", text: Binding(
            get: { pattern?.extensions.sorted().joined(separator: ", ") ?? "" },
            set: { text in
                guard let folder = pattern?.folder.path else { return }
                let types = text.lowercased().split { !$0.isLetter && !$0.isNumber }.joined(separator: ",")
                trigger.value = types.isEmpty ? folder : "\(folder)/*.{\(types)}"
            }), prompt: Text("Any"))
    }

    private func chooseFolder(keeping pattern: FolderPattern?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = pattern?.folder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let types = pattern?.extensions.sorted().joined(separator: ",") ?? ""
        trigger.value = FolderPattern(types.isEmpty ? url.path : "\(url.path)/*.{\(types)}")?.canonical ?? url.path
    }
}

// MARK: - Step

private struct StepEditor: View {
    @Binding var step: WorkflowStep
    let macros: [Macro]
    let canMoveUp: Bool
    let canMoveDown: Bool
    let move: (Int) -> Void
    let delete: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Label(step.type.title, systemImage: step.type.symbol)
                .frame(width: 150, alignment: .leading)
            field
                .frame(maxWidth: .infinity, alignment: .leading)
            Button { move(-1) } label: { Image(systemName: "chevron.up") }.disabled(!canMoveUp).help("Move up")
            Button { move(1) } label: { Image(systemName: "chevron.down") }.disabled(!canMoveDown).help("Move down")
            Button(action: delete) { Image(systemName: "trash") }.help("Delete step")
        }
        .buttonStyle(.borderless)
    }

    @ViewBuilder private var field: some View {
        switch step.type {
        case .openApp: text("App", "Slack")
        case .openURL: text("Web address", "https://example.com")
        case .askAI: text("Instruction", "Translate it to English", lines: 1...4)
        case .runShortcut: text("Shortcut", "Name of the Shortcut")
        case .setClipboard, .notify:
            VStack(alignment: .leading, spacing: 2) {
                text("Text", WorkflowPlaceholder.previous, lines: 1...4)
                Text("\(WorkflowPlaceholder.previous) is the result so far.").font(.caption).foregroundStyle(.secondary)
            }
        case .startTimer:
            let minutes = Binding(get: { Int(step.value) ?? 25 }, set: { step.value = String($0) })
            Stepper("\(minutes.wrappedValue) minutes", value: minutes, in: WorkflowRules.minutesRange)
        case .runMacro:
            Picker("Macro", selection: $step.value) {
                Text("Choose…").tag("")
                ForEach(macros) { Text($0.name).tag($0.id) }
            }
            .labelsHidden()
        }
    }

    private func text(_ title: String, _ prompt: String, lines: ClosedRange<Int> = 1...1) -> some View {
        TextField(title, text: $step.value, prompt: Text(prompt), axis: lines.upperBound > 1 ? .vertical : .horizontal)
            .labelsHidden()
            .lineLimit(lines)
    }
}
