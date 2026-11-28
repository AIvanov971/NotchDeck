import SwiftUI
import AppKit
import QuickLookThumbnailing
import UniformTypeIdentifiers
import Observation

/// A temporary holding area for files dragged onto the notch.
/// Stores bookmarks (references), never copies of the files.
@Observable
final class ShelfModel {
    struct Item: Identifiable {
        let id = UUID()
        let url: URL
        var thumbnail: NSImage?
    }

    private static let defaultsKey = "shelf.bookmarks"
    private(set) var items: [Item] = []

    init() {
        load()
    }

    func add(providers: [NSItemProvider]) {
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            _ = provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { [weak self] data, _ in
                guard let data, let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                DispatchQueue.main.async { self?.add(urls: [url]) }
            }
        }
    }

    func add(urls: [URL]) {
        for url in urls where !items.contains(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) {
            let item = Item(url: url, thumbnail: NSWorkspace.shared.icon(forFile: url.path))
            items.append(item)
            makeThumbnail(for: item)
        }
        save()
    }

    func remove(_ item: Item) {
        items.removeAll { $0.id == item.id }
        save()
    }

    func clear() {
        items.removeAll()
        save()
    }

    func open(_ item: Item) {
        NSWorkspace.shared.open(item.url)
    }

    func reveal(_ item: Item) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    func airDrop(_ selection: [Item]? = nil) {
        let urls = (selection ?? items).map(\.url)
        guard !urls.isEmpty, let service = NSSharingService(named: .sendViaAirDrop) else { return }
        service.perform(withItems: urls)
    }

    // MARK: Persistence

    private func save() {
        let bookmarks = items.compactMap { try? $0.url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) }
        UserDefaults.standard.set(bookmarks, forKey: Self.defaultsKey)
    }

    private func load() {
        guard let bookmarks = UserDefaults.standard.array(forKey: Self.defaultsKey) as? [Data] else { return }
        for data in bookmarks {
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale),
                  FileManager.default.fileExists(atPath: url.path) else { continue }
            let item = Item(url: url, thumbnail: NSWorkspace.shared.icon(forFile: url.path))
            items.append(item)
            makeThumbnail(for: item)
        }
    }

    private func makeThumbnail(for item: Item) {
        let request = QLThumbnailGenerator.Request(fileAt: item.url,
                                                   size: CGSize(width: 96, height: 96),
                                                   scale: NSScreen.main?.backingScaleFactor ?? 2,
                                                   representationTypes: .thumbnail)
        QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] rep, _ in
            guard let image = rep?.nsImage else { return }
            DispatchQueue.main.async {
                guard let self, let index = self.items.firstIndex(where: { $0.id == item.id }) else { return }
                self.items[index].thumbnail = image
            }
        }
    }
}

struct ShelfWidget: View {
    let shelf: ShelfModel
    let isTargeted: Bool

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Shelf").cardTitle()
                    Spacer()
                    if !shelf.items.isEmpty {
                        Button { shelf.airDrop() } label: {
                            Label("AirDrop", systemImage: "airplayaudio")
                        }
                        .help("Send everything with AirDrop")
                        Button("Clear") { shelf.clear() }
                    }
                }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.6))

                if shelf.items.isEmpty {
                    dropHint
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(shelf.items) { item in
                                ShelfTile(item: item)
                                    .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
                                    .onTapGesture(count: 2) { shelf.open(item) }
                                    .contextMenu {
                                        Button("Open") { shelf.open(item) }
                                        Button("Show in Finder") { shelf.reveal(item) }
                                        Button("AirDrop") { shelf.airDrop([item]) }
                                        Divider()
                                        Button("Remove from Shelf", role: .destructive) { shelf.remove(item) }
                                    }
                            }
                        }
                    }
                }
            }
        }
    }

    private var dropHint: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            .foregroundStyle(.white.opacity(isTargeted ? 0.7 : 0.25))
            .overlay {
                VStack(spacing: 4) {
                    Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 20))
                    Text("Drop files here to keep them handy").font(.system(size: 11))
                }
                .foregroundStyle(.white.opacity(0.55))
            }
    }
}

private struct ShelfTile: View {
    let item: ShelfModel.Item

    var body: some View {
        VStack(spacing: 4) {
            Group {
                if let thumbnail = item.thumbnail {
                    Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: "doc").font(.system(size: 28))
                }
            }
            .frame(width: 60, height: 60)
            Text(item.url.lastPathComponent)
                .font(.system(size: 10))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(width: 84)
        }
        .padding(6)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(Rectangle())
        .help(item.url.path)
    }
}
