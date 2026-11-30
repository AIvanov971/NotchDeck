import SwiftUI

/// Volume and brightness HUD: replaces the system HUD with one in the notch.
/// Needs Accessibility; it asks only when the user turns it on in Settings, not at launch.
final class HudModule: NotchModule {
    private let controller: () -> MediaKeyController?
    private let promptForPermission: () -> Bool

    init(controller: @escaping () -> MediaKeyController?, promptForPermission: @escaping () -> Bool) {
        self.controller = controller
        self.promptForPermission = promptForPermission
    }

    func start() { controller()?.start(promptForPermission: promptForPermission()) }
    func stop() { controller()?.stop() }

    func makeSettingsView() -> AnyView? {
        AnyView(Text("The HUD needs Accessibility permission to read the volume and brightness keys.")
            .font(.caption)
            .foregroundStyle(.secondary))
    }
}
