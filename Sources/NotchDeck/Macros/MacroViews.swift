import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Macros tab (inside the notch)

struct MacrosWidget<Picker: View>: View {
    let service: MacroService
    /// The Workflows / Macros switch, shown as the list's title.
    @ViewBuilder let picker: Picker

    var body: some View {
        HStack(spacing: 12) {
            Card { control }
                .frame(width: 210)
            Card { library }
        }
    }

    private var recordShortcut: String {
        Hotkey.parse(AppSettings.shared.macroRecordHotkey)?.symbols ?? "—"
    }

    @ViewBuilder private var control: some View {
        switch service.state {
        case .idle:
            VStack(alignment: .leading, spacing: 8) {
                Text("Macros").cardTitle()
                Button { service.startRecording() } label: {
                    HStack(spacing: 7) {
                        Circle().fill(Color.red).frame(width: 10, height: 10)
                        Text("Record").font(.system(size: 13, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity, minHeight: 32)
                    .background(Color.red.opacity(0.2), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Text("\(recordShortcut) starts and stops recording. Esc stops playback.")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)
                if let error = service.lastError {
                    Text(error)
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                        .lineLimit(3)
                }
            }

        case .recording(let started):
            VStack(alignment: .leading, spacing: 8) {
                TimelineView(.periodic(from: .now, by: 0.5)) { context in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Image(systemName: "record.circle.fill")
                                .foregroundStyle(.red)
                                .symbolEffect(.pulse)
                            Text("REC").font(.system(size: 13, weight: .bold)).foregroundStyle(.red)
                            Text(elapsed(since: started, now: context.date))
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                        }
                        Text("\(service.recordedEventCount) events")
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.5))
                    }
                }
                Button { service.stopRecording() } label: {
                    Text("Stop and save")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Text("or press \(recordShortcut)")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.45))
            }

        case let .playing(name, done, total, loop):
            VStack(alignment: .leading, spacing: 8) {
                Label {
                    Text(name).lineLimit(1)
                } icon: {
                    Image(systemName: "bolt.fill").foregroundStyle(.yellow)
                }
                .font(.system(size: 12, weight: .semibold))
                ProgressView(value: Double(done), total: Double(max(total, 1)))
                    .tint(.yellow)
                Text("Step \(done) of \(total)" + (loop > 1 ? " · run \(loop)" : ""))
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.5))
                Button { service.stopPlayback() } label: {
                    Text("Stop (Esc)")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 26)
                        .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var library: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                picker
                Spacer()
                Button {
                    AppDelegate.shared?.showMacroStudio(selecting: nil)
                } label: {
                    Label("Studio", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.6))
            }
            if service.macros.isEmpty {
                VStack(spacing: 4) {
                    Image(systemName: "bolt.badge.clock").font(.system(size: 20))
                    Text("Record your keyboard and mouse once, replay it any time.")
                        .font(.system(size: 11))
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(.white.opacity(0.5))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 4) {
                        ForEach(service.macros.reversed()) { macro in
                            MacroRow(macro: macro, canPlay: service.state == .idle) {
                                service.play(macro)
                            } edit: {
                                AppDelegate.shared?.showMacroStudio(selecting: macro.id)
                            }
                        }
                    }
                }
            }
        }
    }

    private func elapsed(since start: Date, now: Date) -> String {
        let s = max(0, Int(now.timeIntervalSince(start)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

private struct MacroRow: View {
    let macro: Macro
    let canPlay: Bool
    let play: () -> Void
    let edit: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(macro.name)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(macro.summary)
                    if let hotkey = macro.hotkey.flatMap(Hotkey.parse) {
                        Text(hotkey.symbols)
                            .padding(.horizontal, 4)
                            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 3))
                    }
                }
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.5))
            }
            Spacer(minLength: 4)
            RoundButton(symbol: "pencil", size: 22, action: edit)
                .help("Edit in Macro Studio")
            RoundButton(symbol: "play.fill", size: 22, action: play)
                .disabled(!canPlay)
                .opacity(canPlay ? 1 : 0.4)
                .help("Play")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: - Macro Studio window

struct MacroStudioView: View {
    let service: MacroService
    @ViewState private var selection: String?

    init(service: MacroService, initialSelection: String?) {
        self.service = service
        _selection = ViewState(initialValue: initialSelection ?? service.macros.last?.id)
    }

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                List(selection: $selection) {
                    ForEach(service.macros.reversed()) { macro in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(macro.name).lineLimit(1)
                            Text(macro.summary).font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(macro.id)
                    }
                }
                Divider()
                HStack(spacing: 2) {
                    Button { newMacro() } label: { Image(systemName: "plus") }
                        .help("New macro")
                    Button { deleteSelected() } label: { Image(systemName: "minus") }
                        .help("Delete macro")
                        .disabled(selection == nil)
                    Spacer()
                    Button { importMacros() } label: { Image(systemName: "square.and.arrow.down") }
                        .help("Import JSON…")
                    Button { exportSelected() } label: { Image(systemName: "square.and.arrow.up") }
                        .help("Export JSON…")
                        .disabled(selection == nil)
                }
                .buttonStyle(.borderless)
                .padding(8)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } detail: {
            if let id = selection, service.macros.contains(where: { $0.id == id }) {
                MacroEditor(service: service, macroID: id)
                    .id(id)
            } else {
                ContentUnavailableView("No macro selected", systemImage: "bolt",
                                       description: Text("Record one from the notch, or click + to build one step by step."))
            }
        }
        .frame(minWidth: 760, minHeight: 480)
    }

    private func newMacro() {
        var macro = Macro()
        macro.name = "New macro"
        macro.steps = [MacroStep(delayMs: 0, .text("Hello from NotchDeck!"))]
        service.add(macro)
        selection = macro.id
    }

    private func deleteSelected() {
        guard let id = selection, let macro = service.macros.first(where: { $0.id == id }) else { return }
        let alert = NSAlert()
        alert.messageText = "Delete \"\(macro.name)\"?"
        alert.informativeText = "This removes the macro and its file. It can't be undone."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        service.delete(id: id)
        selection = service.macros.last?.id
    }

    private func importMacros() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = true
        panel.message = "Choose NotchDeck macro files (from a Mac or Windows PC)"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }
        let imported = service.importFiles(panel.urls)
        if let last = imported.last { selection = last.id }
        if let error = service.lastError {
            let alert = NSAlert()
            alert.messageText = "Some files couldn't be imported"
            alert.informativeText = error
            alert.runModal()
        }
    }

    private func exportSelected() {
        guard let id = selection, let macro = service.macros.first(where: { $0.id == id }) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = macro.name.replacingOccurrences(of: "/", with: "-") + ".json"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        service.export(macro, to: url)
    }
}

private struct MacroEditor: View {
    let service: MacroService
    let macroID: String
    @ViewState private var hotkeyDraft = ""
    @ViewState private var hotkeyMessage: String?
    @ViewState private var selectedSteps = Set<UUID>()

    private var macro: Binding<Macro> {
        Binding(get: { service.macros.first { $0.id == macroID } ?? Macro() },
                set: { service.update($0) })
    }

    var body: some View {
        VStack(spacing: 0) {
            settingsForm
            Divider()
            stepsHeader
            stepsList
        }
        .onAppear { hotkeyDraft = macro.wrappedValue.hotkey ?? "" }
    }

    private var settingsForm: some View {
        Form {
            TextField("Name", text: macro.name)
            LabeledContent("Shortcut") {
                HStack {
                    TextField("Shortcut", text: $hotkeyDraft, prompt: Text("e.g. Ctrl+Alt+1"))
                        .labelsHidden()
                        .onSubmit(applyHotkey)
                    Button("Set", action: applyHotkey)
                    if let message = hotkeyMessage {
                        Text(message).font(.caption).foregroundStyle(.red)
                    } else if let hotkey = macro.wrappedValue.hotkey.flatMap(Hotkey.parse) {
                        Text(hotkey.symbols).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            LabeledContent("Speed") {
                HStack {
                    Slider(value: macro.speed, in: 0.25...4, step: 0.25)
                    Text(String(format: "%.2g×", macro.wrappedValue.speed))
                        .monospacedDigit()
                        .frame(width: 44, alignment: .trailing)
                }
            }
            HStack {
                Stepper("Repeat \(macro.wrappedValue.repeatCount)×", value: macro.repeatCount, in: 1...10_000)
                    .disabled(macro.wrappedValue.loopUntilStopped)
                Spacer()
                Toggle("Loop until stopped", isOn: macro.loopUntilStopped)
            }
            HStack {
                Text(macro.wrappedValue.summary).foregroundStyle(.secondary)
                if macro.wrappedValue.platform != "macos" && macro.wrappedValue.steps.contains(where: { !$0.isSemantic }) {
                    Text("· Recorded on Windows: clicks use that PC's screen positions.")
                        .foregroundStyle(.orange)
                }
                Spacer()
                Button {
                    service.play(macro.wrappedValue)
                } label: {
                    Label("Play", systemImage: "play.fill")
                }
                .disabled(service.state != .idle || macro.wrappedValue.steps.isEmpty)
            }
            .font(.callout)
        }
        .formStyle(.grouped)
        .frame(height: 250)
    }

    private var stepsHeader: some View {
        HStack {
            Text("Steps").font(.headline)
            Spacer()
            Menu {
                Button("Type text") { addStep(.text("Hello")) }
                Button("Press shortcut") { addStep(.hotkey("Cmd+S")) }
                Button("Wait") { addStep(.wait, delay: 1000) }
                Button("Open app, file or URL") { addStep(.launch(target: "TextEdit", arguments: nil)) }
            } label: {
                Label("Add step", systemImage: "plus")
            }
            .fixedSize()
            Button(role: .destructive) {
                macro.wrappedValue.steps.removeAll { selectedSteps.contains($0.id) }
                selectedSteps = []
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .disabled(selectedSteps.isEmpty)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var stepsList: some View {
        List(selection: $selectedSteps) {
            ForEach(macro.steps) { $step in
                StepRow(step: $step)
                    .tag(step.id)
            }
            .onMove { from, to in macro.wrappedValue.steps.move(fromOffsets: from, toOffset: to) }
            .onDelete { offsets in macro.wrappedValue.steps.remove(atOffsets: offsets) }
        }
    }

    private func addStep(_ action: StepAction, delay: Int = 200) {
        let step = MacroStep(delayMs: delay, action)
        if let anchor = macro.wrappedValue.steps.lastIndex(where: { selectedSteps.contains($0.id) }) {
            macro.wrappedValue.steps.insert(step, at: anchor + 1)
        } else {
            macro.wrappedValue.steps.append(step)
        }
        selectedSteps = [step.id]
    }

    private func applyHotkey() {
        let text = hotkeyDraft.trimmingCharacters(in: .whitespaces)
        if text.isEmpty {
            macro.wrappedValue.hotkey = nil
            hotkeyMessage = nil
            return
        }
        guard let hotkey = Hotkey.parse(text) else {
            hotkeyMessage = "Not a valid shortcut"
            return
        }
        guard hotkey.hasModifiers else {
            hotkeyMessage = "Add ⌃, ⌥, ⇧ or ⌘"
            return
        }
        hotkeyDraft = hotkey.canonical
        macro.wrappedValue.hotkey = hotkey.canonical
        hotkeyMessage = service.hotkeyProblems.first { $0.contains(hotkey.symbols) }
    }
}

private struct StepRow: View {
    @Binding var step: MacroStep

    var body: some View {
        HStack(spacing: 10) {
            Text(step.kind)
                .font(.caption.weight(.semibold))
                .foregroundStyle(step.isSemantic ? Color.accentColor : .secondary)
                .frame(width: 64, alignment: .leading)
            editor
            Spacer(minLength: 8)
            TextField("Delay", value: $step.delayMs, format: .number)
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: 64)
            Text("ms").foregroundStyle(.secondary).font(.caption)
        }
    }

    @ViewBuilder private var editor: some View {
        switch step.action {
        case let .text(text):
            TextField("Text to type", text: Binding(get: { text }, set: { step.action = .text($0) }))
        case let .hotkey(keys):
            HStack {
                TextField("Shortcut", text: Binding(get: { keys }, set: { step.action = .hotkey($0) }))
                    .frame(width: 140)
                if Hotkey.parse(keys) == nil {
                    Text("not a valid shortcut").font(.caption).foregroundStyle(.red)
                }
            }
        case let .launch(target, arguments):
            TextField("App name, file path or URL",
                      text: Binding(get: { target }, set: { step.action = .launch(target: $0, arguments: arguments) }))
        default:
            Text(step.description)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}
