import SwiftUI

/// Clipboard history: its own tab; watches the pasteboard only while enabled.
final class ClipboardModule: NotchModule {
    private let model: ClipboardMonitor

    init(model: ClipboardMonitor) { self.model = model }

    func start() { model.start() }
    func stop() { model.stop() }

    func makeTabView() -> AnyView? { AnyView(ClipboardWidget(clipboard: model)) }
}
