import AppKit
import SwiftUI

/// Transparent AppKit view laid over each dock icon. It handles clicks, the
/// right-click menu and dragging. Dragging is done in AppKit, not SwiftUI,
/// because only an AppKit drag source learns where the drag ended, which is
/// how "drag off the dock to remove" works.
struct DockItemInteraction: NSViewRepresentable {
    let item: DockItem
    let store: DockStore
    let ui: DockUIState

    func makeNSView(context: Context) -> DockItemNSView {
        let view = DockItemNSView()
        configure(view)
        return view
    }

    func updateNSView(_ view: DockItemNSView, context: Context) {
        configure(view)
    }

    private func configure(_ view: DockItemNSView) {
        let item = self.item, store = self.store, ui = self.ui
        view.dragURL = item.url
        view.dragIcon = item.icon
        view.onClick = { anchor in store.activate(item, anchor: anchor) }
        view.makeMenu = { DockItemMenu.make(for: item, store: store) }
        view.isAwayFromDock = { point in
            !ui.dockScreenRect.insetBy(dx: -24, dy: -24).contains(point)
        }
        view.onRemove = { store.remove(item) }
        view.onDragChanged = { dragging in
            ui.draggingID = dragging ? item.id : nil
        }
    }
}

@MainActor
final class DockItemNSView: NSView, NSDraggingSource {
    var dragURL: URL?
    var dragIcon: NSImage?
    var onClick: ((NSRect) -> Void)?
    var makeMenu: (() -> NSMenu)?
    var isAwayFromDock: ((NSPoint) -> Bool)?
    var onRemove: (() -> Void)?
    var onDragChanged: ((Bool) -> Void)?

    private var mouseDownPoint: NSPoint?
    private var isDragging = false
    private var showingRemove = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var screenRect: NSRect {
        guard let window else { return .zero }
        return window.convertToScreen(convert(bounds, to: nil))
    }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            showMenu(for: event)
            return
        }
        mouseDownPoint = event.locationInWindow
        isDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = mouseDownPoint, !isDragging, let url = dragURL else { return }
        let p = event.locationInWindow
        guard hypot(p.x - start.x, p.y - start.y) > 4 else { return }

        isDragging = true
        let side = min(bounds.width, bounds.height)
        let frame = NSRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
        let draggingItem = NSDraggingItem(pasteboardWriter: url as NSURL)
        draggingItem.setDraggingFrame(frame, contents: dragIcon)

        let session = beginDraggingSession(with: [draggingItem], event: event, source: self)
        session.animatesToStartingPositionsOnCancelOrFail = false
        onDragChanged?(true)
    }

    override func mouseUp(with event: NSEvent) {
        defer { mouseDownPoint = nil }
        guard mouseDownPoint != nil, !isDragging else { return }
        onClick?(screenRect)
    }

    override func rightMouseDown(with event: NSEvent) {
        showMenu(for: event)
    }

    private func showMenu(for event: NSEvent) {
        guard let menu = makeMenu?() else { return }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    // MARK: - NSDraggingSource

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        // Inside the app, the dock accepts the drop to reorder. Outside it, nothing
        // may accept it (so Finder never copies the app); letting go there removes it.
        context == .withinApplication ? [.copy, .move, .generic] : []
    }

    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        let away = isAwayFromDock?(screenPoint) ?? false
        guard away != showingRemove, let icon = dragIcon else { return }
        showingRemove = away
        let side = min(bounds.width, bounds.height)
        let image = away ? Self.removalImage(icon: icon, side: side) : icon
        session.enumerateDraggingItems(options: [], for: nil, classes: [NSURL.self], searchOptions: [:]) { item, _, _ in
            let old = item.draggingFrame
            let size = away ? image.size : NSSize(width: side, height: side)
            let frame = NSRect(x: old.midX - size.width / 2, y: old.midY - size.height / 2,
                               width: size.width, height: size.height)
            item.imageComponentsProvider = nil
            item.setDraggingFrame(frame, contents: image)
        }
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        isDragging = false
        mouseDownPoint = nil
        showingRemove = false
        if operation == [], isAwayFromDock?(screenPoint) == true {
            NSAnimationEffect.poof.show(centeredAt: screenPoint, size: NSSize(width: 48, height: 48))
            onRemove?()
        }
        onDragChanged?(false)
    }

    /// The icon, faded, with a "Remove" pill under it, like the macOS Dock shows.
    static func removalImage(icon: NSImage, side: CGFloat) -> NSImage {
        let pillHeight: CGFloat = 22
        let width = max(side, 84)
        let size = NSSize(width: width, height: side + pillHeight + 4)
        return NSImage(size: size, flipped: false) { _ in
            icon.draw(in: NSRect(x: (width - side) / 2, y: pillHeight + 4, width: side, height: side),
                      from: .zero, operation: .sourceOver, fraction: 0.6)
            let text = "Remove" as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
                .foregroundColor: NSColor.white,
            ]
            let textSize = text.size(withAttributes: attributes)
            let pill = NSRect(x: (width - textSize.width) / 2 - 9, y: 0,
                              width: textSize.width + 18, height: pillHeight)
            NSColor.black.withAlphaComponent(0.7).setFill()
            NSBezierPath(roundedRect: pill, xRadius: pillHeight / 2, yRadius: pillHeight / 2).fill()
            text.draw(at: NSPoint(x: pill.minX + 9, y: (pillHeight - textSize.height) / 2),
                      withAttributes: attributes)
            return true
        }
    }
}

/// The right-click menu for a dock icon.
@MainActor
enum DockItemMenu {
    static func make(for item: DockItem, store: DockStore) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(ActionMenuItem("Open") { store.open(item) })

        if item.isFolder {
            menu.addItem(.separator())
            let asStack = store.opensAsStack(item)
            menu.addItem(ActionMenuItem("Open as Stack", checked: asStack) {
                store.setOpensAsStack(item, true)
            })
            menu.addItem(ActionMenuItem("Open in Finder", checked: !asStack) {
                store.setOpensAsStack(item, false)
            })
        }
        if store.isRunning(item) {
            menu.addItem(.separator())
            menu.addItem(ActionMenuItem("Quit") { store.quit(item) })
        }
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Show in Finder") { store.reveal(item) })
        menu.addItem(ActionMenuItem("Remove from Dock") { store.remove(item) })
        return menu
    }
}
