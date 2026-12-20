import AppKit
import Combine
import SwiftUI

/// A borderless, non-activating floating panel: clicking it never steals focus
/// from the app you're working in, just like the real Dock.
final class DockPanel: NSPanel {
    init() {
        super.init(contentRect: .zero,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        becomesKeyOnlyIfNeeded = true
        acceptsMouseMovedEvents = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Lets the first click on an icon work even though the app is never active.
final class DockHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

extension NSScreen {
    var displayID: UInt32 {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

/// Positions the dock panel, tracks the mouse for magnification and runs auto-hide.
@MainActor
final class DockController {
    private let store: DockStore
    private let ui: DockUIState
    private let panel: DockPanel
    private var isHidden = false
    private var lastNearDock = Date()
    private var monitors: [Any] = []
    private var cancellables = Set<AnyCancellable>()
    private var timer: Timer?
    private var stacks: StackController!
    private var lastShownFrame: NSRect = .zero

    init(store: DockStore) {
        self.store = store
        self.ui = DockUIState()
        self.panel = DockPanel()

        let host = DockHostingView(rootView: DockView(store: store, ui: ui))
        host.sizingOptions = []
        panel.contentView = host
        stacks = StackController(ui: ui, dockPanel: panel)
        store.activationHandler = { [weak self] item, anchor in self?.activate(item, anchor: anchor) }

        store.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.layout() } }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.layout() } }
            .store(in: &cancellables)

        // Mouse-moved events go to the frontmost app, so watch them globally
        // (no Accessibility permission is needed for mouse events) and locally.
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handleMouse(event) }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handleMouse(event) }
            return event
        }) {
            monitors.append(local)
        }

        // Scheduled in the default run loop mode only, so it pauses while a
        // context menu is open and the dock doesn't hide underneath it.
        timer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }

        isHidden = store.autoHide
        layout()
    }

    // MARK: - Geometry

    private var screen: NSScreen? {
        let screens = NSScreen.screens
        if store.displayID != 0, let match = screens.first(where: { $0.displayID == store.displayID }) {
            return match
        }
        return screens.first
    }

    private struct Placement {
        let shown: NSRect
        let hidden: NSRect
        let visibleFrame: NSRect
        let metrics: DockMetrics
    }

    private func placement() -> Placement? {
        guard let screen else { return nil }
        let vf = screen.visibleFrame
        let edge = store.edge
        let m = DockMetrics(store: store, available: edge.isHorizontal ? vf.width : vf.height)
        let size = m.panelSize

        var frame = NSRect(origin: .zero, size: size)
        switch edge {
        case .bottom: frame.origin = CGPoint(x: vf.midX - size.width / 2, y: vf.minY)
        case .top: frame.origin = CGPoint(x: vf.midX - size.width / 2, y: vf.maxY - size.height)
        case .left: frame.origin = CGPoint(x: vf.minX, y: vf.midY - size.height / 2)
        case .right: frame.origin = CGPoint(x: vf.maxX - size.width, y: vf.midY - size.height / 2)
        }
        frame = frame.integral

        var hidden = frame
        let shift: CGFloat = 24
        switch edge {
        case .bottom: hidden.origin.y -= shift
        case .top: hidden.origin.y += shift
        case .left: hidden.origin.x -= shift
        case .right: hidden.origin.x += shift
        }
        return Placement(shown: frame, hidden: hidden, visibleFrame: vf, metrics: m)
    }

    /// The strip of the panel that is actually dock (excluding room reserved for labels).
    private func hotRect(_ frame: NSRect, _ m: DockMetrics) -> NSRect {
        let a = m.hotAcross
        switch store.edge {
        case .bottom: return NSRect(x: frame.minX, y: frame.minY, width: frame.width, height: a)
        case .top: return NSRect(x: frame.minX, y: frame.maxY - a, width: frame.width, height: a)
        case .left: return NSRect(x: frame.minX, y: frame.minY, width: a, height: frame.height)
        case .right: return NSRect(x: frame.maxX - a, y: frame.minY, width: a, height: frame.height)
        }
    }

    func layout() {
        guard let p = placement() else { return }
        let available = store.edge.isHorizontal ? p.visibleFrame.width : p.visibleFrame.height
        if ui.availableLength != available { ui.availableLength = available }
        ui.dockScreenRect = hotRect(p.shown, p.metrics)

        // Close an open stack if the dock moved or its folder was removed.
        if p.shown != lastShownFrame {
            lastShownFrame = p.shown
            stacks.close()
        }
        stacks.closeIfRemoved(from: store.items)

        if store.autoHide && isHidden {
            panel.setFrame(p.hidden, display: false)
            panel.alphaValue = 0
            panel.orderOut(nil)
        } else {
            isHidden = false
            panel.setFrame(p.shown, display: true)
            panel.alphaValue = 1
            panel.orderFrontRegardless()
        }
    }

    // MARK: - Clicks

    private func activate(_ item: DockItem, anchor: NSRect) {
        if store.opensAsStack(item), let p = placement() {
            ui.pointer = nil
            // Leave room for the magnified icon so the stack doesn't cover it.
            stacks.toggle(item, anchor: anchor, edge: store.edge,
                          clearance: p.metrics.padding + p.metrics.growth + 10,
                          visibleFrame: p.visibleFrame)
        } else {
            stacks.close()
            store.open(item)
        }
    }

    // MARK: - Mouse tracking

    private func handleMouse(_ event: NSEvent) {
        let mouse = NSEvent.mouseLocation
        updatePointer(mouse, allowMagnify: event.type == .mouseMoved)
        if store.autoHide, isHidden, isAtRevealEdge(mouse) { show() }
    }

    private func updatePointer(_ mouse: CGPoint, allowMagnify: Bool) {
        guard let p = placement() else { return }
        let frame = panel.frame
        if allowMagnify, !isHidden, hotRect(frame, p.metrics).contains(mouse) {
            ui.pointer = CGPoint(x: mouse.x - frame.minX, y: frame.maxY - mouse.y)
        } else if ui.pointer != nil {
            ui.pointer = nil
        }
    }

    private func tick() {
        let mouse = NSEvent.mouseLocation
        guard let p = placement() else { return }

        if ui.pointer != nil, !hotRect(panel.frame, p.metrics).contains(mouse) {
            ui.pointer = nil
        }

        guard store.autoHide else {
            if isHidden { show() }
            return
        }
        if isHidden {
            if isAtRevealEdge(mouse) { show() }
            return
        }
        let near = hotRect(p.shown, p.metrics).insetBy(dx: -12, dy: -12).contains(mouse)
        if near || ui.dropIndex != nil || ui.stackOpen || ui.draggingID != nil || NSEvent.pressedMouseButtons != 0 {
            lastNearDock = Date()
        } else if Date().timeIntervalSince(lastNearDock) > 0.6 {
            hide()
        }
    }

    private func isAtRevealEdge(_ mouse: CGPoint) -> Bool {
        guard let p = placement() else { return false }
        let vf = p.visibleFrame
        let f = p.shown
        let t: CGFloat = 4
        switch store.edge {
        case .bottom: return abs(mouse.y - vf.minY) <= t && mouse.x >= f.minX && mouse.x <= f.maxX
        case .top: return abs(mouse.y - vf.maxY) <= t && mouse.x >= f.minX && mouse.x <= f.maxX
        case .left: return abs(mouse.x - vf.minX) <= t && mouse.y >= f.minY && mouse.y <= f.maxY
        case .right: return abs(mouse.x - vf.maxX) <= t && mouse.y >= f.minY && mouse.y <= f.maxY
        }
    }

    // MARK: - Auto-hide

    private func show() {
        guard isHidden, let p = placement() else { return }
        isHidden = false
        lastNearDock = Date()
        panel.setFrame(p.hidden, display: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(p.shown, display: true)
            panel.animator().alphaValue = 1
        }
    }

    private func hide() {
        guard !isHidden, let p = placement() else { return }
        isHidden = true
        ui.pointer = nil
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().setFrame(p.hidden, display: true)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isHidden else { return }
                self.panel.orderOut(nil)
            }
        })
    }
}
