import AppKit
import Foundation

struct NowPlayingInfo: Equatable {
    var title = ""
    var artist = ""
    var album = ""
    var bundleID: String?
    var isPlaying = false
    var duration: TimeInterval = 0
    /// Elapsed time as measured at `timestamp`.
    var elapsed: TimeInterval = 0
    var timestamp = Date()
    var playbackRate: Double = 1
    var artwork: NSImage?

    var hasMedia: Bool { !title.isEmpty }

    func elapsed(at date: Date) -> TimeInterval {
        guard isPlaying else { return elapsed }
        let value = elapsed + date.timeIntervalSince(timestamp) * (playbackRate == 0 ? 1 : playbackRate)
        return duration > 0 ? min(duration, max(0, value)) : max(0, value)
    }
}

/// MediaRemote command identifiers (also used by the adapter's `send` command).
enum MediaCommand: Int {
    case play = 0, pause = 1, togglePlayPause = 2, nextTrack = 4, previousTrack = 5
}

protocol NowPlayingBackend: AnyObject {
    var name: String { get }
    func start(onUpdate: @escaping (NowPlayingInfo) -> Void, onFailure: @escaping () -> Void)
    func stop()
    func send(_ command: MediaCommand)
    func seek(to seconds: TimeInterval)
}

// MARK: - MediaRemote adapter (any app: Music, Spotify, browsers, podcasts…)

/// Runs the bundled open-source `mediaremote-adapter` through `/usr/bin/perl`,
/// which is entitled to use Apple's private MediaRemote framework (macOS 15.4+).
final class MediaRemoteAdapterBackend: NowPlayingBackend {
    let name = "System Now Playing (mediaremote-adapter)"

    private let script: URL
    private let framework: URL
    private let testClient: URL
    private var process: Process?
    private var buffer = Data()
    private var state: [String: Any] = [:]
    private var lastArtworkKey: String?
    private var artwork: NSImage?
    private var onUpdate: ((NowPlayingInfo) -> Void)?
    private var onFailure: (() -> Void)?
    private var stopped = false
    private var quickExits = 0
    private let queue = DispatchQueue(label: "notchdeck.mediaremote")

    init?() {
        guard let resources = Bundle.main.resourceURL?.appendingPathComponent("MediaRemoteAdapter") else { return nil }
        script = resources.appendingPathComponent("mediaremote-adapter.pl")
        framework = resources.appendingPathComponent("MediaRemoteAdapter.framework")
        testClient = resources.appendingPathComponent("MediaRemoteAdapterTestClient")
        let fm = FileManager.default
        guard fm.fileExists(atPath: script.path), fm.fileExists(atPath: framework.path) else { return nil }
    }

    func start(onUpdate: @escaping (NowPlayingInfo) -> Void, onFailure: @escaping () -> Void) {
        self.onUpdate = onUpdate
        self.onFailure = onFailure
        stopped = false
        queue.async { [weak self] in
            guard let self else { return }
            if FileManager.default.isExecutableFile(atPath: self.testClient.path) {
                let ok = self.runSync([self.script.path, self.framework.path, self.testClient.path, "test"]) == 0
                if !ok {
                    NSLog("NotchDeck: mediaremote-adapter self-test failed; falling back")
                    DispatchQueue.main.async { self.onFailure?() }
                    return
                }
            }
            self.launchStream()
        }
    }

    func stop() {
        stopped = true
        process?.terminate()
        process = nil
    }

    func send(_ command: MediaCommand) {
        run([script.path, framework.path, "send", String(command.rawValue)])
    }

    func seek(to seconds: TimeInterval) {
        run([script.path, framework.path, "seek", String(Int(max(0, seconds) * 1_000_000))])
    }

    // MARK: Process plumbing

    private func launchStream() {
        guard !stopped else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = [script.path, framework.path, "stream", "--micros", "--debounce=50"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let started = Date()

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty else { return }
            self?.queue.async { self?.consume(data) }
        }
        process.terminationHandler = { [weak self] proc in
            pipe.fileHandleForReading.readabilityHandler = nil
            guard let self else { return }
            self.queue.async {
                guard !self.stopped else { return }
                if Date().timeIntervalSince(started) < 3 { self.quickExits += 1 } else { self.quickExits = 0 }
                if self.quickExits >= 3 {
                    NSLog("NotchDeck: mediaremote-adapter keeps exiting (status \(proc.terminationStatus)); falling back")
                    DispatchQueue.main.async { self.onFailure?() }
                    return
                }
                self.queue.asyncAfter(deadline: .now() + 2) { self.launchStream() }
            }
        }

        do {
            try process.run()
            self.process = process
        } catch {
            NSLog("NotchDeck: failed to launch mediaremote-adapter: \(error)")
            DispatchQueue.main.async { self.onFailure?() }
        }
    }

    private func consume(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer.subdata(in: buffer.startIndex..<newline)
            buffer.removeSubrange(buffer.startIndex...newline)
            handle(line: line)
        }
    }

    private func handle(line: Data) {
        guard !line.isEmpty,
              let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let payload = object["payload"] as? [String: Any] else { return }

        if (object["diff"] as? Bool) == true {
            for (key, value) in payload {
                if value is NSNull { state.removeValue(forKey: key) } else { state[key] = value }
            }
        } else {
            state = payload
        }
        publish()
    }

    private func publish() {
        var info = NowPlayingInfo()
        info.title = state["title"] as? String ?? ""
        info.artist = state["artist"] as? String ?? ""
        info.album = state["album"] as? String ?? ""
        info.bundleID = (state["parentApplicationBundleIdentifier"] as? String) ?? (state["bundleIdentifier"] as? String)
        info.isPlaying = state["playing"] as? Bool ?? false
        info.duration = (state["durationMicros"] as? Double ?? 0) / 1_000_000
        info.elapsed = (state["elapsedTimeMicros"] as? Double ?? 0) / 1_000_000
        if let micros = state["timestampEpochMicros"] as? Double {
            info.timestamp = Date(timeIntervalSince1970: micros / 1_000_000)
        }
        info.playbackRate = state["playbackRate"] as? Double ?? 1

        if let base64 = state["artworkData"] as? String {
            let key = "\(base64.count)-\(base64.suffix(32))"
            if key != lastArtworkKey {
                lastArtworkKey = key
                artwork = Data(base64Encoded: base64, options: .ignoreUnknownCharacters).flatMap(NSImage.init(data:))
            }
        } else {
            lastArtworkKey = nil
            artwork = nil
        }
        info.artwork = artwork

        DispatchQueue.main.async { [weak self] in self?.onUpdate?(info) }
    }

    private func run(_ arguments: [String]) {
        queue.async { [weak self] in _ = self?.runSync(arguments) }
    }

    @discardableResult
    private func runSync(_ arguments: [String]) -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        } catch {
            return -1
        }
    }
}

// MARK: - AppleScript fallback (Apple Music + Spotify)

final class AppleScriptBackend: NowPlayingBackend {
    let name = "Apple Music & Spotify (AppleScript)"

    private enum Player: String {
        case music = "com.apple.Music"
        case spotify = "com.spotify.client"
        var appName: String { self == .music ? "Music" : "Spotify" }
    }

    private let queue = DispatchQueue(label: "notchdeck.applescript")
    private var timer: DispatchSourceTimer?
    private var onUpdate: ((NowPlayingInfo) -> Void)?
    private var activePlayer: Player?
    private var lastTrackKey = ""
    private var artwork: NSImage?

    func start(onUpdate: @escaping (NowPlayingInfo) -> Void, onFailure: @escaping () -> Void) {
        self.onUpdate = onUpdate
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 1.5)
        timer.setEventHandler { [weak self] in self?.poll() }
        timer.resume()
        self.timer = timer
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    func send(_ command: MediaCommand) {
        guard let player = activePlayer ?? runningPlayers().first else { return }
        let verb: String
        switch command {
        case .play: verb = "play"
        case .pause: verb = "pause"
        case .togglePlayPause: verb = "playpause"
        case .nextTrack: verb = "next track"
        case .previousTrack: verb = "previous track"
        }
        queue.async { [weak self] in
            _ = self?.execute("tell application \"\(player.appName)\" to \(verb)")
            self?.poll()
        }
    }

    func seek(to seconds: TimeInterval) {
        guard let player = activePlayer else { return }
        let value = String(format: "%.2f", seconds)
        queue.async { [weak self] in
            _ = self?.execute("tell application \"\(player.appName)\" to set player position to \(value)")
        }
    }

    private func runningPlayers() -> [Player] {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        return [Player.music, .spotify].filter { running.contains($0.rawValue) }
    }

    private func poll() {
        var best: (Player, NowPlayingInfo)?
        for player in runningPlayers() {
            guard let info = read(player) else { continue }
            if best == nil || (info.isPlaying && !(best!.1.isPlaying)) { best = (player, info) }
        }
        guard let (player, polled) = best else {
            activePlayer = nil
            lastTrackKey = ""
            artwork = nil
            DispatchQueue.main.async { [weak self] in self?.onUpdate?(NowPlayingInfo()) }
            return
        }
        activePlayer = player
        var info = polled
        let key = "\(player.rawValue)|\(info.title)|\(info.artist)"
        if key != lastTrackKey {
            lastTrackKey = key
            artwork = loadArtwork(player)
        }
        info.artwork = artwork
        DispatchQueue.main.async { [weak self] in self?.onUpdate?(info) }
    }

    private func read(_ player: Player) -> NowPlayingInfo? {
        let durationExpr = player == .spotify ? "((duration of t) / 1000)" : "(duration of t)"
        let source = """
        tell application "\(player.appName)"
            if player state is stopped then return ""
            set t to current track
            return (player state as text) & linefeed & (name of t) & linefeed & (artist of t) & linefeed & (album of t) & linefeed & \(durationExpr) & linefeed & (player position)
        end tell
        """
        guard let output = execute(source)?.stringValue, !output.isEmpty else { return nil }
        let parts = output.components(separatedBy: "\n")
        guard parts.count >= 6 else { return nil }
        func number(_ s: String) -> Double { Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        var info = NowPlayingInfo()
        info.isPlaying = parts[0] == "playing"
        info.title = parts[1]
        info.artist = parts[2]
        info.album = parts[3]
        info.duration = number(parts[4])
        info.elapsed = number(parts[5])
        info.timestamp = Date()
        info.bundleID = player.rawValue
        return info
    }

    private func loadArtwork(_ player: Player) -> NSImage? {
        switch player {
        case .music:
            let data = execute("tell application \"Music\" to get raw data of artwork 1 of current track")?.data
            return data.flatMap(NSImage.init(data:))
        case .spotify:
            guard let urlString = execute("tell application \"Spotify\" to get artwork url of current track")?.stringValue,
                  let url = URL(string: urlString),
                  let data = try? Data(contentsOf: url) else { return nil }
            return NSImage(data: data)
        }
    }

    private func execute(_ source: String) -> NSAppleEventDescriptor? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        return error == nil ? result : nil
    }
}
