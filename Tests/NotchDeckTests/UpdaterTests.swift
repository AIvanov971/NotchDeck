import Foundation
import Testing
@testable import NotchDeck

@Suite("Updater configuration")
struct UpdaterTests {
    /// Makes a throwaway bundle with the given Info.plist entries.
    private func bundle(named name: String, info: [String: Any]) throws -> (Bundle, URL) {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("notchdeck-updater-\(UUID().uuidString)")
        let contents = root.appendingPathComponent(name).appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        var plist: [String: Any] = ["CFBundleIdentifier": "io.github.notchdeck.tests.\(UUID().uuidString)"]
        plist.merge(info) { $1 }
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        let bundle = try #require(Bundle(url: root.appendingPathComponent(name)))
        return (bundle, root)
    }

    private let feed = "https://aivanov971.github.io/NotchDeck/appcast.xml"

    @Test func configuredWithFeedAndKey() throws {
        let (b, root) = try bundle(named: "NotchDeck.app",
                                   info: ["SUFeedURL": feed, "SUPublicEDKey": "c2FtcGxlLXB1YmxpYy1rZXk="])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(UpdaterController.isConfigured(b))
    }

    @Test func offWhileTheKeyIsThePlaceholder() throws {
        let (b, root) = try bundle(named: "NotchDeck.app",
                                   info: ["SUFeedURL": feed, "SUPublicEDKey": "$(SPARKLE_PUBLIC_ED_KEY)"])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!UpdaterController.isConfigured(b))
    }

    @Test func offWithoutAFeed() throws {
        let (b, root) = try bundle(named: "NotchDeck.app", info: ["SUPublicEDKey": "c2FtcGxlLXB1YmxpYy1rZXk="])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!UpdaterController.isConfigured(b))
    }

    @Test func offOutsideAnAppBundle() throws {
        let (b, root) = try bundle(named: "NotchDeck",
                                   info: ["SUFeedURL": feed, "SUPublicEDKey": "c2FtcGxlLXB1YmxpYy1rZXk="])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!UpdaterController.isConfigured(b))
    }

    @Test func shippedInfoPlistPointsAtTheFeed() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/NotchDeck/Resources/Info.plist")
        let data = try Data(contentsOf: url)
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(plist["SUFeedURL"] as? String == feed)
        #expect(plist["SURequireSignedFeed"] as? Bool == true)
        #expect(plist["SUVerifyUpdateBeforeExtraction"] as? Bool == true)
        #expect((plist["SUPublicEDKey"] as? String)?.isEmpty == false)
    }
}
