import Foundation

// MARK: - Workflow

/// "When something happens, do these steps". Made from a sentence by a language model or
/// built by hand; either way it's only data, and nothing runs until the user turns it on.
struct Workflow: Identifiable, Equatable, Codable {
    var id = Macro.newID()
    var name = "New workflow"
    /// The sentence it was made from, if any.
    var request: String?
    var enabled = false
    var trigger = WorkflowTrigger(type: .manual)
    var steps: [WorkflowStep] = []
    var createdAt = Date()
    var schemaVersion = 1
}

/// What starts a workflow. The meaning of `value` depends on the type.
struct WorkflowTrigger: Equatable, Codable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        /// Only from the Run button.
        case manual
        /// `value`: a shortcut such as "Ctrl+Alt+M".
        case hotkey
        /// `value`: five cron fields, e.g. "0 9 * * 1-5".
        case schedule
        /// Text was copied.
        case clipboardChanged
        /// `value`: a folder, optionally with a file type, e.g. "~/Downloads/*.pdf".
        case fileAdded
        /// `value`: minutes before a calendar event starts.
        case beforeMeeting

        var id: String { rawValue }
    }

    var type: Kind
    var value = ""
}

struct WorkflowStep: Identifiable, Equatable, Codable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case openApp, openURL, askAI, setClipboard, notify, startTimer, runShortcut
        /// `value`: the macro's ID (so renaming a macro doesn't break the workflow).
        case runMacro

        var id: String { rawValue }
    }

    var id = UUID()
    var type: Kind
    var value = ""

    init(_ type: Kind, _ value: String = "") {
        self.type = type
        self.value = value
    }

    private enum CodingKeys: String, CodingKey { case type, value }

    static func == (a: WorkflowStep, b: WorkflowStep) -> Bool { a.type == b.type && a.value == b.value }
}

// MARK: - Placeholder

/// `{{previous}}` stands for the last AI answer or, before one, what started the workflow.
enum WorkflowPlaceholder {
    static let previous = "{{previous}}"

    static func fill(_ text: String, with previous: String) -> String {
        text.replacingOccurrences(of: Self.previous, with: previous)
    }
}

// MARK: - Schedule

/// The usual five cron fields (minute hour day month weekday), in local time.
struct CronSchedule: Equatable {
    let minutes: Set<Int>
    let hours: Set<Int>
    let days: Set<Int>
    let months: Set<Int>
    /// 0 = Sunday.
    let weekdays: Set<Int>
    private let anyDay: Bool
    private let anyWeekday: Bool

    init?(_ text: String) {
        let fields = text.split(separator: " ").map { $0.lowercased() }
        guard fields.count == 5,
              let minutes = Self.parse(fields[0], 0...59),
              let hours = Self.parse(fields[1], 0...23),
              let days = Self.parse(fields[2], 1...31),
              let months = Self.parse(fields[3], 1...12, names: ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"], firstName: 1),
              let weekdays = Self.parse(fields[4], 0...7, names: ["sun", "mon", "tue", "wed", "thu", "fri", "sat"], firstName: 0)
        else { return nil }
        self.minutes = minutes
        self.hours = hours
        self.days = days
        self.months = months
        self.weekdays = Set(weekdays.map { $0 % 7 })
        anyDay = fields[2] == "*"
        anyWeekday = fields[4] == "*"
    }

    /// Lists, ranges and steps: "1-5", "0,30", "*/15".
    private static func parse(_ field: String, _ bounds: ClosedRange<Int>, names: [String] = [], firstName: Int = 0) -> Set<Int>? {
        func number(_ s: Substring) -> Int? {
            if let index = names.firstIndex(of: String(s)) { return index + firstName }
            return Int(s)
        }
        var result = Set<Int>()
        for part in field.split(separator: ",", omittingEmptySubsequences: false) {
            let pieces = part.split(separator: "/", omittingEmptySubsequences: false)
            guard (1...2).contains(pieces.count) else { return nil }
            var step = 1
            if pieces.count == 2 {
                guard let s = Int(pieces[1]), s > 0 else { return nil }
                step = s
            }
            var range = bounds
            if pieces[0] != "*" {
                let ends = pieces[0].split(separator: "-", omittingEmptySubsequences: false)
                guard (1...2).contains(ends.count), let low = number(ends[0]),
                      let high = ends.count == 2 ? number(ends[1]) : (pieces.count == 2 ? bounds.upperBound : low),
                      low <= high, bounds.contains(low), bounds.contains(high) else { return nil }
                range = low...high
            }
            result.formUnion(stride(from: range.lowerBound, through: range.upperBound, by: step))
        }
        return result.isEmpty ? nil : result
    }

    /// The first matching minute strictly after `date`, or nil if there's none in five years
    /// (e.g. 30 February).
    func next(after date: Date, calendar: Calendar = .current) -> Date? {
        var day = calendar.startOfDay(for: date)
        for _ in 0..<(366 * 5) {
            let c = calendar.dateComponents([.day, .month, .weekday], from: day)
            if months.contains(c.month!), matchesDay(c.day!, weekday: c.weekday! - 1) {
                for hour in hours.sorted() {
                    for minute in minutes.sorted() {
                        guard let time = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day),
                              calendar.component(.hour, from: time) == hour else { continue }
                        if time > date { return time }
                    }
                }
            }
            guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
            day = tomorrow
        }
        return nil
    }

    /// As in cron: if both the day and the weekday are limited, either may match.
    private func matchesDay(_ day: Int, weekday: Int) -> Bool {
        if anyDay { return weekdays.contains(weekday) }
        if anyWeekday { return days.contains(day) }
        return days.contains(day) || weekdays.contains(weekday)
    }

    /// One time of day on some weekdays: the shape the editor can show without cron.
    struct Simple: Equatable {
        var hour: Int
        var minute: Int
        /// 0 = Sunday.
        var weekdays: Set<Int>

        var cron: String {
            let days = weekdays.count == 7 || weekdays.isEmpty ? "*"
                : weekdays == [1, 2, 3, 4, 5] ? "1-5"
                : weekdays.sorted().map(String.init).joined(separator: ",")
            return "\(minute) \(hour) * * \(days)"
        }
    }

    var simple: Simple? {
        guard anyDay, months.count == 12, minutes.count == 1, hours.count == 1 else { return nil }
        return Simple(hour: hours.first!, minute: minutes.first!, weekdays: weekdays)
    }
}

// MARK: - Watched folder

/// "~/Downloads/*.pdf" → the folder and the file types to react to (none = any).
struct FolderPattern: Equatable {
    let folder: URL
    let extensions: Set<String>

    private static let wellKnown = ["downloads": "~/Downloads", "desktop": "~/Desktop", "documents": "~/Documents"]

    init?(_ text: String) {
        var path = text.trimmingCharacters(in: .whitespaces)
        var types = Set<String>()
        if let star = path.range(of: "*", options: .backwards) {
            let suffix = path[star.upperBound...]
            path = String(path[..<star.lowerBound])
            if suffix.hasPrefix(".") && suffix.count > 1 {
                types = Set(suffix.dropFirst().lowercased().trimmingCharacters(in: ["{", "}"])
                    .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
            }
        }
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        path = Self.wellKnown[path.lowercased()] ?? path
        guard path.hasPrefix("/") || path.hasPrefix("~") else { return nil }
        folder = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
        extensions = types
    }

    /// Unfinished downloads and hidden files never count as new files.
    private static let temporary: Set<String> = ["download", "crdownload", "part", "partial", "tmp", "opdownload"]

    func matches(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        guard !name.hasPrefix("."), !name.hasPrefix("~$"), !Self.temporary.contains(ext) else { return false }
        return extensions.isEmpty || extensions.contains(ext)
    }

    /// Written with ~ for the home folder, as stored in the workflow.
    var canonical: String {
        let path = (folder.path as NSString).abbreviatingWithTildeInPath
        guard !extensions.isEmpty else { return path }
        let types = extensions.sorted().joined(separator: ",")
        return "\(path)/*." + (extensions.count > 1 ? "{\(types)}" : types)
    }
}

// MARK: - Tidying and checking

/// What a workflow may refer to on this Mac. Injected so tests don't depend on it.
struct WorkflowContext {
    var macros: [Macro] = []
    var appExists: (String) -> Bool = { Launcher.applicationURL(named: $0) != nil }
    var folderExists: (URL) -> Bool = {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: $0.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}

enum WorkflowRules {
    static let minutesRange = 1...1440

    /// Puts values into their stored form: "10 minutes" → "10", "zoom.us" → "https://zoom.us",
    /// a macro's name → its ID. Anything it can't make sense of is left for `problems`.
    static func tidy(_ workflow: Workflow, context: WorkflowContext) -> Workflow {
        var result = workflow
        result.name = workflow.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.name.isEmpty { result.name = "New workflow" }

        let value = workflow.trigger.value.trimmingCharacters(in: .whitespacesAndNewlines)
        result.trigger.value = switch workflow.trigger.type {
        case .manual, .clipboardChanged: ""
        case .hotkey: Hotkey.parse(value)?.canonical ?? value
        case .schedule: value.split(separator: " ").joined(separator: " ")
        case .fileAdded: FolderPattern(value)?.canonical ?? value
        case .beforeMeeting: firstNumber(in: value) ?? value
        }

        result.steps = workflow.steps.map { step in
            var step = step
            step.value = step.value.trimmingCharacters(in: .whitespacesAndNewlines)
            switch step.type {
            case .openApp where !context.appExists(step.value) && looksLikeAddress(step.value):
                step.type = .openURL
                step.value = withScheme(step.value)
            case .openURL:
                step.value = withScheme(step.value)
            case .setClipboard, .notify:
                if step.value.isEmpty { step.value = WorkflowPlaceholder.previous }
            case .startTimer:
                step.value = firstNumber(in: step.value) ?? step.value
            case .runMacro:
                if let macro = context.macros.first(where: {
                    $0.name.compare(step.value, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
                }) { step.value = macro.id }
            default:
                break
            }
            return step
        }
        return result
    }

    /// Why a workflow can't be turned on yet; empty when it's ready.
    static func problems(_ workflow: Workflow, context: WorkflowContext) -> [String] {
        var problems: [String] = []
        let value = workflow.trigger.value
        switch workflow.trigger.type {
        case .manual, .clipboardChanged:
            break
        case .hotkey:
            if let hotkey = Hotkey.parse(value) {
                if !hotkey.canBeGlobal { problems.append("Add ⌃, ⌥, ⇧ or ⌘ to the shortcut \(hotkey.symbols).") }
            } else {
                problems.append(value.isEmpty ? "Choose a shortcut." : "\"\(value)\" isn't a valid shortcut.")
            }
        case .schedule:
            if CronSchedule(value)?.next(after: Date()) == nil { problems.append("Choose when it should run.") }
        case .fileAdded:
            if let pattern = FolderPattern(value) {
                if !context.folderExists(pattern.folder) { problems.append("There's no folder \(pattern.folder.path).") }
            } else {
                problems.append("Choose a folder to watch.")
            }
        case .beforeMeeting:
            if !isMinutes(value) { problems.append("Choose how many minutes before the meeting.") }
        }

        if workflow.steps.isEmpty { problems.append("Add at least one step.") }
        for step in workflow.steps {
            if let problem = self.problem(step, context: context) { problems.append(problem) }
        }
        return problems
    }

    static func problem(_ step: WorkflowStep, context: WorkflowContext) -> String? {
        let value = step.value
        // Copied text, file contents and AI answers may end up in text, never in what gets opened or run.
        let takesText = [.setClipboard, .notify].contains(step.type)
        if !takesText && value.contains(WorkflowPlaceholder.previous) {
            return "Only notifications and the clipboard can use the result of an earlier step."
        }
        switch step.type {
        case .openApp:
            if value.isEmpty { return "Choose an app to open." }
            return context.appExists(value) ? nil : "Couldn't find the app \"\(value)\" on this Mac."
        case .openURL:
            return isAllowedAddress(value) ? nil : value.isEmpty ? "Enter a web address." : "\"\(value)\" isn't a web address."
        case .askAI:
            return value.isEmpty ? "Tell the AI what to do." : nil
        case .setClipboard, .notify:
            return nil
        case .startTimer:
            return isMinutes(value) ? nil : "Choose the timer's length in minutes."
        case .runShortcut:
            return value.isEmpty || value.hasPrefix("-") ? "Enter the name of a Shortcut." : nil
        case .runMacro:
            return context.macros.contains { $0.id == value } ? nil
                : value.isEmpty ? "Choose a macro." : "The macro \"\(value)\" doesn't exist. Choose another one."
        }
    }

    static func isAllowedAddress(_ text: String) -> Bool {
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased() else { return false }
        if scheme == "mailto" { return text.count > "mailto:".count }
        return ["http", "https"].contains(scheme) && url.host?.isEmpty == false
    }

    private static func isMinutes(_ text: String) -> Bool { Int(text).map(minutesRange.contains) ?? false }

    private static func firstNumber(in text: String) -> String? {
        text.split { !$0.isASCII || !$0.isNumber }.first.map(String.init)
    }

    private static func looksLikeAddress(_ text: String) -> Bool {
        guard !text.contains(" "), !text.lowercased().hasSuffix(".app") else { return false }
        return isAllowedAddress(withScheme(text)) && text.contains(".")
    }

    private static func withScheme(_ text: String) -> String {
        guard !text.isEmpty, !text.contains("://"), !text.lowercased().hasPrefix("mailto:") else { return text }
        return "https://" + text
    }
}

extension Hotkey {
    /// A global shortcut needs a modifier, unless it's a function key.
    var canBeGlobal: Bool { hasModifiers || (key.name.hasPrefix("F") && key.name.count > 1) }
}

// MARK: - Files on disk

/// Saves each workflow as `<id>.json` in ~/Library/Application Support/NotchDeck/Workflows.
struct WorkflowStore {
    let directory: URL

    init(directory: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.directory = directory ?? support.appendingPathComponent("NotchDeck/Workflows", isDirectory: true)
    }

    func loadAll() -> [Workflow] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return files.filter { $0.pathExtension == "json" }.compactMap { url -> Workflow? in
            do {
                return try decoder.decode(Workflow.self, from: Data(contentsOf: url))
            } catch {
                NSLog("NotchDeck: skipping unreadable workflow \(url.lastPathComponent): \(error)")
                return nil
            }
        }
        .sorted { $0.createdAt < $1.createdAt }
    }

    func save(_ workflow: Workflow) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(workflow).write(to: url(for: workflow.id), options: .atomic)
    }

    func delete(id: String) { try? FileManager.default.removeItem(at: url(for: id)) }

    private func url(for id: String) -> URL {
        directory.appendingPathComponent(id.filter { $0.isLetter || $0.isNumber } + ".json")
    }
}
