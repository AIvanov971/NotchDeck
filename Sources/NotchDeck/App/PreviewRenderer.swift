import AppKit
import SwiftUI

/// Renders every notch state with sample data to PNG files, then quits.
///
///     build/NotchDeck.app/Contents/MacOS/NotchDeck --render-previews docs/screenshots
///
/// Useful for README screenshots and for checking layout without hovering the notch.
enum PreviewRenderer {
    static func run(outputDirectory: URL) {
        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        Notifier.shared.isEnabled = false

        let vm = NotchViewModel()
        vm.notchSize = CGSize(width: 185, height: 32)
        // Modules are created for their views but not started (no polling, no shortcuts).
        vm.host.start(startModules: false)
        loadSampleData(into: vm)
        // The tab remembers its list, so put the user's choice back at the end.
        let showedMacros = AppSettings.shared.showsMacroList
        defer { AppSettings.shared.showsMacroList = showedMacros }

        let states: [(String, (NotchViewModel) -> Void)] = [
            ("collapsed-idle", { vm in
                vm.isExpanded = false
                vm.nowPlaying.info.isPlaying = false
            }),
            ("collapsed-music", { vm in
                vm.nowPlaying.info.isPlaying = true
            }),
            ("collapsed-volume-hud", { vm in
                vm.showTransient(.volume(level: 0.62, muted: false), for: 60)
            }),
            ("collapsed-charging", { vm in
                vm.showTransient(.charging(percent: 84), for: 60)
            }),
            ("expanded-home", { vm in
                vm.showTransient(.volume(level: 0, muted: false), for: 0)
                vm.isExpanded = true
                vm.tab = .home
            }),
            ("expanded-shelf", { vm in vm.tab = .module(.shelf) }),
            ("expanded-clipboard", { vm in vm.tab = .module(.clipboard) }),
            ("expanded-timer", { vm in
                vm.timer.start(seconds: 25 * 60)
                vm.tab = .module(.timer)
            }),
            ("expanded-workflows", { vm in
                vm.timer.cancel()
                AppSettings.shared.showsMacroList = false
                vm.tab = .module(.macros)
            }),
            ("expanded-workflow-review", { vm in
                vm.workflows.loadPreview(workflows: vm.workflows.workflows, composer: .review(sampleDraft()),
                                         modelStatus: vm.workflows.modelStatus)
            }),
            ("expanded-macros", { vm in
                vm.workflows.loadPreview(workflows: vm.workflows.workflows, composer: .idle,
                                         modelStatus: vm.workflows.modelStatus)
                AppSettings.shared.showsMacroList = true
            }),
            ("expanded-macros-recording", { vm in
                vm.macros.loadPreview(macros: vm.macros.macros, state: .recording(started: Date().addingTimeInterval(-14)))
            }),
            ("collapsed-recording", { vm in
                vm.isExpanded = false
            }),
            ("collapsed-macro-playing", { vm in
                vm.macros.loadPreview(macros: vm.macros.macros,
                                      state: .playing(name: "Daily standup note", done: 3, total: 4, loop: 1))
            }),
        ]

        for (name, configure) in states {
            configure(vm)
            let url = outputDirectory.appendingPathComponent("\(name).png")
            render(vm, to: url)
            print("Rendered \(url.path)")
        }
        vm.timer.cancel()
    }

    private static func render(_ vm: NotchViewModel, to url: URL) {
        let size = CGSize(width: vm.expandedSize.width + 120, height: vm.expandedSize.height + 40)
        let scene = ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.32, green: 0.36, blue: 0.62), Color(red: 0.78, green: 0.52, blue: 0.62)],
                           startPoint: .top, endPoint: .bottom)
            // Fake menu bar so the notch has context.
            Rectangle()
                .fill(Color.white.opacity(0.22))
                .frame(height: vm.notchSize.height)
            NotchRootView(vm: vm)
        }
        .frame(width: size.width, height: size.height)

        let host = NSHostingView(rootView: scene)
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        window.orderFrontRegardless()

        // Let SwiftUI lay out and finish its springs.
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))
        host.layoutSubtreeIfNeeded()

        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
        window.orderOut(nil)
    }

    private static func loadSampleData(into vm: NotchViewModel) {
        var info = NowPlayingInfo()
        info.title = "Midnight Drive"
        info.artist = "Neon Coast"
        info.album = "Night Shift"
        info.bundleID = "com.apple.Music"
        info.isPlaying = true
        info.duration = 214
        info.elapsed = 78
        info.timestamp = Date()
        info.artwork = sampleArtwork()
        vm.nowPlaying.info = info

        let cal = Calendar.current
        let now = Date()
        func at(_ hour: Int, _ minute: Int, dayOffset: Int = 0) -> Date {
            let day = cal.date(byAdding: .day, value: dayOffset, to: now) ?? now
            return cal.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? now
        }
        vm.calendar.forceAccessForPreview = true
        vm.calendar.items = [
            .init(id: "1", title: "Design review", start: now.addingTimeInterval(-600), end: now.addingTimeInterval(1800),
                  isAllDay: false, color: .orange),
            .init(id: "2", title: "Lunch with Sam", start: now.addingTimeInterval(7200), end: now.addingTimeInterval(10800),
                  isAllDay: false, color: .green),
            .init(id: "3", title: "Gym", start: at(8, 0, dayOffset: 1), end: at(9, 0, dayOffset: 1),
                  isAllDay: false, color: .blue),
        ]

        var standup = Macro()
        standup.name = "Daily standup note"
        standup.hotkey = "Ctrl+Alt+1"
        standup.steps = [
            MacroStep(delayMs: 0, .launch(target: "TextEdit", arguments: nil)),
            MacroStep(delayMs: 800, .wait),
            MacroStep(delayMs: 0, .text("Yesterday:\n- \nToday:\n- \n")),
            MacroStep(delayMs: 200, .hotkey("Cmd+S")),
        ]
        var rename = Macro()
        rename.name = "Rename screenshots"
        rename.steps = (0..<42).map { MacroStep(delayMs: 120, .key(keyCode: 0, vk: 0x41, scan: 0, extended: false, down: $0 % 2 == 0)) }
        var form = Macro()
        form.name = "Fill in timesheet"
        form.hotkey = "Ctrl+Alt+T"
        form.steps = (0..<118).map { _ in MacroStep(delayMs: 90, .move(x: 400, y: 300)) }
        vm.macros.loadPreview(macros: [form, rename, standup], state: .idle)

        var translate = Workflow()
        translate.name = "Translate what I copy"
        translate.trigger = WorkflowTrigger(type: .clipboardChanged)
        translate.steps = [WorkflowStep(.askAI, "Translate it to English"), WorkflowStep(.notify, WorkflowPlaceholder.previous)]
        var morning = Workflow()
        morning.name = "Morning start"
        morning.enabled = true
        morning.trigger = WorkflowTrigger(type: .schedule, value: "0 9 * * 1-5")
        morning.steps = [WorkflowStep(.openApp, "Calendar"), WorkflowStep(.runMacro, standup.id)]
        vm.workflows.loadPreview(workflows: [translate, morning, sampleDraft().workflow], composer: .idle,
                                 modelStatus: .ready(name: "qwen3:8b", installed: ["qwen3:8b"]))

        vm.clipboard.items = [
            .init(content: .text("https://github.com/notchdeck/NotchDeck"), date: now.addingTimeInterval(-40), sourceApp: "Safari"),
            .init(content: .text("let island = NotchShape(topRadius: 14, bottomRadius: 26)"), date: now.addingTimeInterval(-300), sourceApp: "Xcode"),
            .init(content: .image(sampleArtwork()), date: now.addingTimeInterval(-900), sourceApp: "Preview"),
            .init(content: .text("Meeting notes: ship v0.1 on Friday"), date: now.addingTimeInterval(-3600), sourceApp: "Notes"),
        ]
    }

    private static func sampleDraft() -> WorkflowDraft {
        var workflow = Workflow()
        workflow.name = "Invoice summaries"
        workflow.request = "When a PDF lands in Downloads, summarise it and show me"
        workflow.enabled = true
        workflow.trigger = WorkflowTrigger(type: .fileAdded, value: "~/Downloads/*.pdf")
        workflow.steps = [WorkflowStep(.askAI, "Summarise it in two sentences"), WorkflowStep(.notify, WorkflowPlaceholder.previous)]
        return WorkflowDraft(workflow: workflow)
    }

    private static func sampleArtwork() -> NSImage {
        NSImage(size: NSSize(width: 200, height: 200), flipped: false) { rect in
            NSGradient(colors: [.systemPink, .systemOrange, .systemYellow])?.draw(in: rect, angle: 45)
            NSColor.white.withAlphaComponent(0.85).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 70, dy: 70)).fill()
            return true
        }
    }
}
