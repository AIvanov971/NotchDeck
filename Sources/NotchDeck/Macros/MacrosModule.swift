import SwiftUI

/// Workflows and macros: one tab, plus their triggers, shortcuts and the recorder in the
/// background. The ID is still `macros`, since IDs are permanent (they're settings keys).
/// Macro recording and playback are shown beside the notch by the island itself (always,
/// even with live activities off); this module's live activity is for workflows.
final class MacrosModule: NotchModule {
    /// Above a timer: a run is short, and the user may be waiting for its result.
    static let livePriority = 30

    private let service: MacroService
    private let workflows: WorkflowService

    init(service: MacroService, workflows: WorkflowService) {
        self.service = service
        self.workflows = workflows
    }

    func start() {
        service.start()
        workflows.start()
    }

    func stop() {
        workflows.shutdown()
        service.shutdown()
    }

    func makeTabView() -> AnyView? {
        AnyView(AutomationTab(workflows: workflows, macros: service, settings: .shared))
    }

    func makeSettingsView() -> AnyView? {
        AnyView(VStack(alignment: .leading, spacing: 10) {
            WorkflowSettings(service: workflows, settings: .shared)
            MacroSettings(service: service, settings: .shared)
        })
    }

    var liveActivity: LiveActivity? {
        let trailing: AnyView
        if let running = workflows.running {
            trailing = AnyView(Text("\(running.step + 1)/\(running.total)").monospacedDigit().foregroundStyle(.purple))
        } else if workflows.composer == .generating {
            trailing = AnyView(ProgressView().controlSize(.small))
        } else if case .review = workflows.composer {
            trailing = AnyView(Text("Ready").foregroundStyle(.purple))
        } else {
            return nil
        }
        return LiveActivity(id: .macros, priority: Self.livePriority, sideWidth: 60,
                            leading: AnyView(Image(systemName: "sparkles").foregroundStyle(.purple)), trailing: trailing)
    }
}

/// Which local model writes workflows and answers "Ask AI" steps.
private struct WorkflowSettings: View {
    let service: WorkflowService
    @Bindable var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            switch service.modelStatus {
            case .ready(_, let installed):
                Picker("AI model", selection: $settings.workflowModel) {
                    Text("Automatic (\(OllamaClient.preferred(from: installed) ?? "none"))").tag("")
                    ForEach(installed, id: \.self) { Text($0).tag($0) }
                    if !settings.workflowModel.isEmpty && !installed.contains(settings.workflowModel) {
                        Text("\(settings.workflowModel) (not installed)").tag(settings.workflowModel)
                    }
                }
                .onChange(of: settings.workflowModel) { service.refreshModelStatus() }
            case .unavailable(let reason):
                LabeledContent("AI model") {
                    Text(reason).foregroundStyle(.orange)
                    Button("Try again") { service.refreshModelStatus() }
                }
            case .unknown:
                LabeledContent("AI model") { ProgressView().controlSize(.small) }
            }
            Text(OllamaClient.isCloud(settings.workflowModel)
                 ? "This model runs on Ollama's servers: your requests, and the text or files workflows use, are sent there."
                 : "Runs on this Mac through Ollama. Your text isn't sent anywhere.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .onAppear { service.refreshModelStatus() }
        Button("Open Workflow Studio…") { AppDelegate.shared?.showWorkflowStudio(selecting: nil) }
    }
}

/// Macros' options in Settings → Widgets: shortcuts, mouse recording, Macro Studio.
private struct MacroSettings: View {
    let service: MacroService
    @Bindable var settings: AppSettings

    var body: some View {
        HotkeySettingRow(title: "Record / stop", text: $settings.macroRecordHotkey) {
            service.registerHotkeys()
        }
        HotkeySettingRow(title: "Play last macro", text: $settings.macroPlayLastHotkey) {
            service.registerHotkeys()
        }
        Toggle("Record mouse movement (not just clicks)", isOn: $settings.recordMouseMoves)
        ForEach(service.hotkeyProblems, id: \.self) { problem in
            Text(problem).font(.caption).foregroundStyle(.red)
        }
        Button("Open Macro Studio…") { AppDelegate.shared?.showMacroStudio(selecting: nil) }
    }
}
