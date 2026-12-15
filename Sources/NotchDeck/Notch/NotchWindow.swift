import AppKit
import SwiftUI

// MARK: - Geometry

/// Where the notch (or a virtual one) sits, in global screen coordinates (origin bottom-left).
struct NotchGeometry {
    let screen: NSScreen
    let notchRect: NSRect
    let hasPhysicalNotch: Bool

    static func resolve(_ choice: AppSettings.ScreenChoice) -> NotchGeometry? {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return nil }
        let notched = screens.first { $0.safeAreaInsets.top > 0 }
        let screen: NSScreen
        switch choice {
        case .builtIn: screen = notched ?? screens[0]
        case .main: screen = screens[0] // the screen holding the menu bar
        }
        return NotchGeometry(screen: screen)
    }

    init(screen: NSScreen) {
        self.screen = screen
        let frame = screen.frame
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            let width = frame.width - left.width - right.width
            let height = screen.safeAreaInsets.top
            notchRect = NSRect(x: frame.minX + left.width, y: frame.maxY - height, width: width, height: height)
            hasPhysicalNotch = true
        } else {
            let menuBar = max(24, frame.maxY - screen.visibleFrame.maxY)
            let width: CGFloat = 180
            notchRect = NSRect(x: frame.midX - width / 2, y: frame.maxY - menuBar, width: width, height: menuBar)
            hasPhysicalNotch = false
        }
    }
}

// MARK: - Panel

/// A borderless, non-activating panel that floats above the menu bar on every Space.
final class NotchPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(contentRect: contentRect,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = true
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    // Allow the frame to overlap the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

// MARK: - Controller (window placement + hover logic)

final class NotchWindowController {
    let vm: NotchViewModel
    private var panel: NotchPanel?
    private var geometry: NotchGeometry?
    private var monitors: [Any] = []
    private var expandWork: DispatchWorkItem?
    private var collapseWork: DispatchWorkItem?
    private var dragCountAtMouseDown = NSPasteboard(name: .drag).changeCount
    /// Extra room around the expanded island so its shadow is not clipped.
    private let margin = CGSize(width: 40, height: 30)

    init(vm: NotchViewModel) {
        self.vm = vm
    }

    func start() {
        layout()
        installMonitors()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.layout() }
        vm.onRequestExpand = { [weak self] in self?.setExpanded(true) }
        vm.onRequestCollapse = { [weak self] in self?.setExpanded(false) }
        vm.onScreenChoiceChanged = { [weak self] in self?.layout() }
        vm.macros.isPointOverIsland = { [weak self] cgPoint in
            guard let self, self.vm.isExpanded, let primary = NSScreen.screens.first else { return false }
            let cocoa = NSPoint(x: cgPoint.x, y: primary.frame.maxY - cgPoint.y)
            return self.expandedRect.contains(cocoa)
        }
    }

    /// (Re)computes the notch position and places the panel.
    func layout() {
        guard let geo = NotchGeometry.resolve(vm.settings.screenChoice) else { return }
        geometry = geo
        vm.notchSize = geo.notchRect.size
        vm.hasPhysicalNotch = geo.hasPhysicalNotch

        let size = CGSize(width: vm.expandedSize.width + margin.width * 2,
                          height: vm.expandedSize.height + margin.height)
        let frame = NSRect(x: geo.notchRect.midX - size.width / 2,
                           y: geo.screen.frame.maxY - size.height,
                           width: size.width, height: size.height)

        if let panel {
            panel.setFrame(frame, display: true)
        } else {
            let panel = NotchPanel(contentRect: frame)
            let host = NSHostingView(rootView: NotchRootView(vm: vm))
            host.sizingOptions = []
            host.frame = NSRect(origin: .zero, size: frame.size)
            host.autoresizingMask = [.width, .height]
            panel.contentView = host
            panel.setFrame(frame, display: true)
            panel.orderFrontRegardless()
            self.panel = panel
        }
    }

    // MARK: Hover

    private func installMonitors() {
        let moveMask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: moveMask, handler: { [weak self] event in
            self?.handleMouse(dragging: event.type == .leftMouseDragged)
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: moveMask, handler: { [weak self] event in
            self?.handleMouse(dragging: event.type == .leftMouseDragged)
            return event
        }) { monitors.append(local) }
        if let down = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown], handler: { [weak self] _ in
            guard let self else { return }
            self.dragCountAtMouseDown = NSPasteboard(name: .drag).changeCount
            if self.vm.isHeldOpen && !self.expandedRect.contains(NSEvent.mouseLocation) { self.setExpanded(false) }
        }) { monitors.append(down) }
    }

    /// The collapsed island in screen coordinates, padded so it is easy to hit.
    private var hotRect: NSRect {
        guard let geo = geometry else { return .zero }
        let size = vm.collapsedSize
        return NSRect(x: geo.notchRect.midX - size.width / 2 - 8,
                      y: geo.screen.frame.maxY - size.height - 4,
                      width: size.width + 16,
                      height: size.height + 8)
    }

    private var expandedRect: NSRect {
        guard let geo = geometry else { return .zero }
        let size = vm.expandedSize
        return NSRect(x: geo.notchRect.midX - size.width / 2,
                      y: geo.screen.frame.maxY - size.height,
                      width: size.width, height: size.height + 4)
            .insetBy(dx: -12, dy: -12)
    }

    private var isFileDrag: Bool {
        let pb = NSPasteboard(name: .drag)
        guard pb.changeCount != dragCountAtMouseDown else { return false }
        return pb.types?.contains(.fileURL) ?? false
    }

    private func handleMouse(dragging: Bool) {
        guard !vm.isPaused else { return }
        let point = NSEvent.mouseLocation

        if vm.isExpanded {
            if expandedRect.contains(point) {
                collapseWork?.cancel(); collapseWork = nil
            } else if collapseWork == nil && !vm.isHeldOpen {
                let work = DispatchWorkItem { [weak self] in
                    self?.collapseWork = nil
                    if self?.vm.isHeldOpen == true { return }
                    self?.setExpanded(false)
                }
                collapseWork = work
                DispatchQueue.main.asyncAfter(deadline: .now() + vm.settings.collapseDelay, execute: work)
            }
            return
        }

        let wantsExpand = hotRect.contains(point) && (!dragging || isFileDrag)
        if wantsExpand {
            guard expandWork == nil else { return }
            let fileDrag = dragging
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.expandWork = nil
                // Still inside after the delay?
                guard self.hotRect.contains(NSEvent.mouseLocation) else { return }
                if fileDrag && self.vm.isShelfEnabled { self.vm.tab = .module(.shelf) }
                self.setExpanded(true)
            }
            expandWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + vm.settings.hoverDelay, execute: work)
        } else {
            expandWork?.cancel(); expandWork = nil
        }
    }

    func setExpanded(_ expanded: Bool) {
        guard vm.isExpanded != expanded else { return }
        collapseWork?.cancel(); collapseWork = nil
        expandWork?.cancel(); expandWork = nil
        vm.isExpanded = expanded
        panel?.ignoresMouseEvents = !expanded
        if expanded {
            vm.didExpand()
        } else {
            panel?.resignKey()
            vm.didCollapse()
        }
    }
}
