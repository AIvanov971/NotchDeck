import AppKit
import Observation
import Sparkle

/// Automatic updates through Sparkle 2.
///
/// The feed (`SUFeedURL` in Info.plist) is published to GitHub Pages by
/// `.github/workflows/appcast.yml` when a release is published. Every update is
/// checked against the EdDSA key in `SUPublicEDKey`, and the feed itself must be
/// signed (`SURequireSignedFeed`). Updates replace the app in place, so it keeps
/// its signature and macOS keeps its Accessibility permission.
@Observable
final class UpdaterController: NSObject {
    static let shared = UpdaterController()

    enum Channel: String, CaseIterable, Identifiable {
        case stable, beta
        var id: String { rawValue }
        var title: String { self == .stable ? "Stable" : "Beta" }
    }

    static let channelKey = SettingsKeys.updatesChannel
    /// Testing only: points the app at another feed (e.g. a local server).
    /// Updates must still carry a valid signature from the release key.
    static let feedOverrideKey = SettingsKeys.updatesFeedURL

    /// False in development builds (`swift run`, no app bundle) and when Info.plist
    /// has no feed or key. Then nothing is checked and the UI says so.
    private(set) var isAvailable = false
    private(set) var canCheckForUpdates = false
    /// Version of an update Sparkle found in the background but hasn't shown yet.
    private(set) var pendingVersion: String?

    var automaticallyChecks: Bool = false {
        didSet {
            guard let updater = controller?.updater,
                  updater.automaticallyChecksForUpdates != automaticallyChecks else { return }
            updater.automaticallyChecksForUpdates = automaticallyChecks
        }
    }

    var channel: Channel {
        didSet {
            UserDefaults.standard.set(channel.rawValue, forKey: Self.channelKey)
            // Look again right away so switching to Beta finds the newest beta.
            if oldValue != channel { controller?.updater.resetUpdateCycleAfterShortDelay() }
        }
    }

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var canCheckObservation: NSKeyValueObservation?

    private override init() {
        _ = AppSettings.shared  // runs the settings migration (settings.updates.channel → updates.channel)
        channel = Channel(rawValue: UserDefaults.standard.string(forKey: Self.channelKey) ?? "") ?? .stable
        super.init()
    }

    /// Starts scheduled checks. Call once, after launch.
    func start() {
        guard controller == nil else { return }
        guard Self.isConfigured(Bundle.main) else {
            NSLog("NotchDeck: updates are off (not an app bundle, or no SUFeedURL / SUPublicEDKey)")
            return
        }
        let controller = SPUStandardUpdaterController(startingUpdater: false,
                                                      updaterDelegate: self,
                                                      userDriverDelegate: self)
        self.controller = controller
        do {
            try controller.updater.start()
        } catch {
            NSLog("NotchDeck: could not start the updater: \(error)")
            self.controller = nil
            return
        }
        isAvailable = true
        automaticallyChecks = controller.updater.automaticallyChecksForUpdates
        canCheckForUpdates = controller.updater.canCheckForUpdates
        canCheckObservation = controller.updater.observe(\.canCheckForUpdates, options: [.new]) { [weak self] updater, _ in
            DispatchQueue.main.async { self?.canCheckForUpdates = updater.canCheckForUpdates }
        }
    }

    /// "Check for Updates…": shows Sparkle's window with the result.
    func checkForUpdates() {
        NSApp.activate(ignoringOtherApps: true)
        controller?.checkForUpdates(nil)
    }

    static func isConfigured(_ bundle: Bundle) -> Bool {
        guard bundle.bundleURL.pathExtension == "app" else { return false }
        let feed = bundle.object(forInfoDictionaryKey: "SUFeedURL") as? String ?? ""
        let key = bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        return !feed.isEmpty && !key.isEmpty && !key.hasPrefix("$")
    }
}

extension UpdaterController: SPUUpdaterDelegate {
    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        let channel = UserDefaults.standard.string(forKey: Self.channelKey)
        return channel == Channel.beta.rawValue ? [Channel.beta.rawValue] : []
    }

    func feedURLString(for updater: SPUUpdater) -> String? {
        guard let override = UserDefaults.standard.string(forKey: Self.feedOverrideKey),
              !override.isEmpty else { return nil }
        return override
    }
}

extension UpdaterController: SPUStandardUserDriverDelegate {
    // NotchDeck lives in the menu bar, so a scheduled update found in the background
    // shouldn't jump in front of the user's work. Sparkle shows it when the app is
    // active; otherwise the menu offers "Update to X…" until the user looks at it.
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                              andInImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool,
                                                   forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        if !handleShowingUpdate && !state.userInitiated {
            pendingVersion = update.displayVersionString
        }
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        pendingVersion = nil
    }

    func standardUserDriverWillFinishUpdateSession() {
        pendingVersion = nil
    }
}
