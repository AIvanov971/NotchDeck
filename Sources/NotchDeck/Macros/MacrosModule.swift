import SwiftUI

/// Macros: its own tab, plus global shortcuts and the recorder in the background.
/// Recording and playback are shown beside the notch by the island itself (always,
/// even with live activities off), so they're not this module's live activity.
final class MacrosModule: NotchModule {
    private let service: MacroService

    init(service: MacroService) { self.service = service }

    func start() { service.start() }
    func stop() { service.shutdown() }

    func makeTabView() -> AnyView? { AnyView(MacrosWidget(service: service)) }

    func makeSettingsView() -> AnyView? { AnyView(MacroSettings(service: service, settings: .shared)) }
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
