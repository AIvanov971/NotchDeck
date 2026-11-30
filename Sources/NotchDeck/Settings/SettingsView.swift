import SwiftUI
import ApplicationServices
import EventKit

struct SettingsView: View {
    let vm: NotchViewModel

    var body: some View {
        TabView {
            GeneralSettings(vm: vm)
                .tabItem { Label("General", systemImage: "gearshape") }
            WidgetSettings(vm: vm)
                .tabItem { Label("Widgets", systemImage: "square.grid.2x2") }
            PermissionsSettings(vm: vm)
                .tabItem { Label("Permissions", systemImage: "lock.shield") }
            AboutSettings()
                .tabItem { Label("About", systemImage: "info.circle") }
        }
        .padding(20)
        .frame(width: 520, height: 500)
    }
}

private struct GeneralSettings: View {
    let vm: NotchViewModel

    var body: some View {
        @Bindable var settings = vm.settings
        Form {
            Toggle("Launch NotchDeck at login", isOn: Binding(
                get: { settings.launchAtLogin },
                set: { settings.setLaunchAtLogin($0) }))

            Picker("Show on", selection: $settings.screenChoice) {
                ForEach(AppSettings.ScreenChoice.allCases) { Text($0.title).tag($0) }
            }
            .onChange(of: settings.screenChoice) { vm.onScreenChoiceChanged?() }

            LabeledContent("Open delay") {
                HStack {
                    Slider(value: $settings.hoverDelay, in: 0...0.6, step: 0.05)
                    Text("\(Int(settings.hoverDelay * 1000)) ms").monospacedDigit().frame(width: 56, alignment: .trailing)
                }
            }
            LabeledContent("Close delay") {
                HStack {
                    Slider(value: $settings.collapseDelay, in: 0...1.5, step: 0.05)
                    Text("\(Int(settings.collapseDelay * 1000)) ms").monospacedDigit().frame(width: 56, alignment: .trailing)
                }
            }

            Toggle("Show live activities beside the notch (music, timer)", isOn: $settings.liveActivities)
        }
        .formStyle(.grouped)
    }
}

private struct WidgetSettings: View {
    let vm: NotchViewModel

    var body: some View {
        @Bindable var settings = vm.settings
        Form {
            Section("Home") {
                Toggle("Now Playing", isOn: $settings.showNowPlaying)
                    .onChange(of: settings.showNowPlaying) { _, on in on ? vm.nowPlaying.start() : vm.nowPlaying.stop() }
                Toggle("Calendar", isOn: $settings.showCalendar)
            }
            Section("Tabs") {
                Toggle("File shelf", isOn: $settings.showShelf)
                Toggle("Clipboard history", isOn: $settings.showClipboard)
                    .onChange(of: settings.showClipboard) { _, on in on ? vm.clipboard.start() : vm.clipboard.stop() }
                Toggle("Timer", isOn: $settings.showTimer)
            }
            Section("Macros") {
                Toggle("Macro recorder", isOn: $settings.showMacros)
                    .onChange(of: settings.showMacros) { _, on in on ? vm.macros.start() : vm.macros.shutdown() }
                HotkeySettingRow(title: "Record / stop", text: $settings.macroRecordHotkey) {
                    vm.macros.registerHotkeys()
                }
                HotkeySettingRow(title: "Play last macro", text: $settings.macroPlayLastHotkey) {
                    vm.macros.registerHotkeys()
                }
                Toggle("Record mouse movement (not just clicks)", isOn: $settings.recordMouseMoves)
                ForEach(vm.macros.hotkeyProblems, id: \.self) { problem in
                    Text(problem).font(.caption).foregroundStyle(.red)
                }
                Button("Open Macro Studio…") { AppDelegate.shared?.showMacroStudio(selecting: nil) }
            }
            Section("System") {
                Toggle("Battery indicator & charging animation", isOn: $settings.showBattery)
                    .onChange(of: settings.showBattery) { _, on in if on { vm.battery.start() } }
                Toggle("Replace volume & brightness HUD", isOn: Binding(
                    get: { settings.replaceSystemHUD },
                    set: { AppDelegate.shared?.setHUDEnabled($0) }))
                Text("The HUD needs Accessibility permission to read the volume and brightness keys.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

/// A shortcut text field that only saves valid shortcuts.
private struct HotkeySettingRow: View {
    let title: String
    @Binding var text: String
    let onChange: () -> Void
    @ViewState private var draft = ""
    @ViewState private var message: String?

    var body: some View {
        LabeledContent(title) {
            HStack {
                TextField(title, text: $draft, prompt: Text("e.g. Ctrl+Alt+R"))
                    .labelsHidden()
                    .frame(width: 150)
                    .onSubmit(apply)
                Button("Set", action: apply)
                if let message {
                    Text(message).font(.caption).foregroundStyle(.red)
                } else if let hotkey = Hotkey.parse(text) {
                    Text(hotkey.symbols).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear { draft = text }
    }

    private func apply() {
        let value = draft.trimmingCharacters(in: .whitespaces)
        if value.isEmpty {
            text = ""
            message = nil
            onChange()
            return
        }
        guard let hotkey = Hotkey.parse(value), hotkey.hasModifiers else {
            message = "Use a modifier, e.g. Ctrl+Alt+R"
            return
        }
        message = nil
        draft = hotkey.canonical
        text = hotkey.canonical
        onChange()
    }
}

private struct PermissionsSettings: View {
    let vm: NotchViewModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            Form {
                PermissionRow(title: "Calendar",
                              detail: "Shows today's events.",
                              granted: EKEventStore.authorizationStatus(for: .event) == .fullAccess) {
                    if EKEventStore.authorizationStatus(for: .event) == .notDetermined {
                        vm.calendar.requestAccess()
                    } else {
                        open("Privacy_Calendars")
                    }
                }
                PermissionRow(title: "Accessibility",
                              detail: "Volume/brightness HUD, and recording and playing macros.",
                              granted: AXIsProcessTrusted()) {
                    AppDelegate.shared?.setHUDEnabled(true)
                    open("Privacy_Accessibility")
                }
                PermissionRow(title: "Automation",
                              detail: "Only used by the AppleScript fallback to control Music and Spotify.",
                              granted: nil) {
                    open("Privacy_Automation")
                }
                if !AXIsProcessTrusted() {
                    Text("Is NotchDeck already switched on in Privacy & Security but still asking? That permission is for an older version. Select NotchDeck in the list, remove it with −, then click Grant… again.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("Now Playing source") {
                    Text(vm.nowPlaying.backendName).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
        }
    }

    private func open(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}

private struct PermissionRow: View {
    let title: String
    let detail: String
    /// nil when the state cannot be queried.
    let granted: Bool?
    let action: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if granted == true {
                Label("Granted", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .labelStyle(.titleAndIcon)
            } else {
                Button(granted == nil ? "Open Settings" : "Grant…", action: action)
            }
        }
    }
}

private struct UpdateSettings: View {
    @Bindable var updater: UpdaterController

    var body: some View {
        if updater.isAvailable {
            VStack(spacing: 8) {
                Button(updater.pendingVersion.map { "Update to \($0)…" } ?? "Check for Updates…") {
                    updater.checkForUpdates()
                }
                .disabled(!updater.canCheckForUpdates)
                Toggle("Check for updates automatically", isOn: $updater.automaticallyChecks)
                Picker("Updates", selection: $updater.channel) {
                    ForEach(UpdaterController.Channel.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 220)
                Text(updater.channel == .beta
                     ? "You'll get beta versions as well as stable ones."
                     : "You'll get stable versions only.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else {
            Text("Updates are off in development builds.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

private struct AboutSettings: View {
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "rectangle.topthird.inset.filled")
                .font(.system(size: 44))
                .foregroundStyle(.tint)
            Text("NotchDeck").font(.title2.bold())
            Text("Version \(version)").foregroundStyle(.secondary)
            Text("An open-source home for your MacBook notch.\nReleased under the MIT License.")
                .multilineTextAlignment(.center)
                .font(.callout)
            Divider().padding(.vertical, 4)
            UpdateSettings(updater: UpdaterController.shared)
            Divider().padding(.vertical, 4)
            Text("Now Playing uses mediaremote-adapter by Jonas van den Berg (BSD 3-Clause).\nUpdates use Sparkle (MIT).")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
