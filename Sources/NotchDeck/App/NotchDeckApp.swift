import SwiftUI
import AppKit

@main
struct NotchDeckApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("NotchDeck", systemImage: "rectangle.topthird.inset.filled") {
            MenuContent(delegate: appDelegate)
        }
    }
}

private struct MenuContent: View {
    let delegate: AppDelegate

    var body: some View {
        Button("Settings…") { delegate.showSettings() }
            .keyboardShortcut(",")
        let updater = UpdaterController.shared
        if updater.isAvailable {
            Button(updater.pendingVersion.map { "Update to \($0)…" } ?? "Check for Updates…") {
                updater.checkForUpdates()
            }
            .disabled(!updater.canCheckForUpdates)
        }
        if delegate.vm.host.isEnabled(.macros) {
            Divider()
            Button(delegate.vm.macros.isRecording ? "Stop Recording Macro" : "Record Macro") {
                delegate.vm.macros.toggleRecording()
            }
            Button("Macro Studio…") { delegate.showMacroStudio(selecting: nil) }
            Button("Workflow Studio…") { delegate.showWorkflowStudio(selecting: nil) }
        }
        Divider()
        Button(delegate.vm.isPaused ? "Resume NotchDeck" : "Pause NotchDeck") {
            delegate.vm.isPaused.toggle()
            if delegate.vm.isPaused { delegate.vm.onRequestCollapse?() }
        }
        Divider()
        Button("Quit NotchDeck") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) static weak var shared: AppDelegate?

    let vm = NotchViewModel()
    private var windowController: NotchWindowController?
    private var mediaKeys: MediaKeyController?
    private var settingsWindow: NSWindow?
    private var studioWindow: NSWindow?
    private var workflowWindow: NSWindow?

    override init() {
        super.init()
        AppDelegate.shared = self
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        let args = CommandLine.arguments
        if let flag = args.firstIndex(of: "--diagnose-permissions") {
            // Troubleshooting: writes what macOS reports for this exact copy, then quits.
            // Launch with `open -n NotchDeck.app --args --diagnose-permissions <file>` so the
            // app (not the terminal) is the one macOS checks.
            let path = args.indices.contains(flag + 1) ? args[flag + 1] : "notchdeck-permissions.txt"
            let report = PermissionDiagnostics.report()
            try? report.write(toFile: path, atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
            return
        }
        if let flag = args.firstIndex(of: "--render-previews") {
            let path = args.indices.contains(flag + 1) ? args[flag + 1] : "previews"
            PreviewRenderer.run(outputDirectory: URL(fileURLWithPath: path))
            NSApp.terminate(nil)
            return
        }

        let controller = NotchWindowController(vm: vm)
        controller.start()
        windowController = controller

        // The HUD module drives the media keys, so they exist before the modules start.
        let keys = MediaKeyController(vm: vm)
        mediaKeys = keys
        vm.mediaKeys = keys

        vm.start()

        UpdaterController.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        vm.host.stop()
    }

    /// Turns the volume/brightness HUD replacement on or off (called from Settings).
    /// Only this path asks for Accessibility; at launch the HUD just waits for it.
    func setHUDEnabled(_ enabled: Bool) {
        vm.hudPromptsForPermission = enabled
        vm.host.setEnabled(.hud, enabled)
        vm.hudPromptsForPermission = false
    }

    /// Opens Macro Studio, optionally with one macro selected.
    func showMacroStudio(selecting id: String?) {
        vm.onRequestCollapse?()
        if studioWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 600),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "Macro Studio"
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("NotchDeckMacroStudio")
            studioWindow = window
        }
        // A fresh view each time so the requested macro is selected.
        studioWindow?.contentViewController = NSHostingController(
            rootView: MacroStudioView(service: vm.macros, initialSelection: id))
        if studioWindow?.isVisible == false { studioWindow?.center() }
        NSApp.activate(ignoringOtherApps: true)
        studioWindow?.makeKeyAndOrderFront(nil)
    }

    /// Opens Workflow Studio, optionally with one workflow selected.
    func showWorkflowStudio(selecting id: String?) {
        vm.onRequestCollapse?()
        if workflowWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 600),
                                  styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                  backing: .buffered, defer: false)
            window.title = "Workflow Studio"
            window.isReleasedWhenClosed = false
            window.setFrameAutosaveName("NotchDeckWorkflowStudio")
            workflowWindow = window
        }
        workflowWindow?.contentViewController = NSHostingController(
            rootView: WorkflowStudioView(service: vm.workflows, macros: vm.macros, initialSelection: id))
        if workflowWindow?.isVisible == false { workflowWindow?.center() }
        NSApp.activate(ignoringOtherApps: true)
        workflowWindow?.makeKeyAndOrderFront(nil)
    }

    func showSettings() {
        vm.onRequestCollapse?()
        if settingsWindow == nil {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 520),
                                  styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered, defer: false)
            window.title = "NotchDeck Settings"
            window.isReleasedWhenClosed = false
            window.contentViewController = NSHostingController(rootView: SettingsView(vm: vm))
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}
