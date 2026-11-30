import SwiftUI

/// File shelf: its own tab, where files dragged onto the notch land.
final class ShelfModule: NotchModule {
    private let model: ShelfModel
    private let isDropTargeted: () -> Bool

    init(model: ShelfModel, isDropTargeted: @escaping () -> Bool) {
        self.model = model
        self.isDropTargeted = isDropTargeted
    }

    func makeTabView() -> AnyView? { AnyView(ShelfWidget(shelf: model, isTargeted: isDropTargeted())) }
}
