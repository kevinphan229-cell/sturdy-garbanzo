import AppKit
import SwiftUI

// MARK: - Model

/// The contents of a folder shown as a stack, newest first. Subfolders open in place.
@MainActor
final class StackModel: ObservableObject {
    struct Entry: Identifiable {
        let url: URL
        let name: String
        let icon: NSImage
        let isFolder: Bool
        var id: String { url.path }
    }

    @Published private(set) var path: [URL]
    @Published private(set) var entries: [Entry] = []
    private let onClose: () -> Void

    init(root: URL, onClose: @escaping () -> Void) {
        self.path = [root]
        self.onClose = onClose
        reload()
    }

    var current: URL { path[path.count - 1] }
    var title: String { FileManager.default.displayName(atPath: current.path) }
    var canGoBack: Bool { path.count > 1 }

    func open(_ entry: Entry) {
        if entry.isFolder {
            path.append(entry.url)
            reload()
        } else {
            NSWorkspace.shared.open(entry.url)
            onClose()
        }
    }

    func back() {
        guard canGoBack else { return }
        path.removeLast()
        reload()
    }

    func openInFinder() {
        NSWorkspace.shared.open(current)
        onClose()
    }

    func reveal(_ entry: Entry) {
        NSWorkspace.shared.activateFileViewerSelecting([entry.url])
        onClose()
    }

    private func reload() {
        entries = Self.load(current)
    }

    static func load(_ directory: URL, limit: Int = 300) -> [Entry] {
        let keys: [URLResourceKey] = [.addedToDirectoryDateKey, .contentModificationDateKey,
                                      .isDirectoryKey, .isPackageKey, .localizedNameKey]
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []

        let dated: [(url: URL, date: Date, values: URLResourceValues?)] = urls.map { url in
            let values = try? url.resourceValues(forKeys: Set(keys))
            let date = values?.addedToDirectoryDate ?? values?.contentModificationDate ?? .distantPast
            return (url, date, values)
        }

        return dated
            .sorted { $0.date > $1.date }
            .prefix(limit)
            .map { entry in
                let values = entry.values
                return Entry(url: entry.url,
                             name: values?.localizedName ?? entry.url.lastPathComponent,
                             icon: NSWorkspace.shared.icon(forFile: entry.url.path),
                             isFolder: (values?.isDirectory ?? false) && !(values?.isPackage ?? false))
            }
    }
}

// MARK: - Layout

enum StackLayout {
    static let cellWidth: CGFloat = 84
    static let cellHeight: CGFloat = 88
    static let iconSize: CGFloat = 52
    static let spacing: CGFloat = 6
    static let inset: CGFloat = 12
    static let header: CGFloat = 44
    static let maxRows = 4

    static func columns(for count: Int) -> Int {
        min(max(Int(Double(max(count, 1)).squareRoot().rounded(.up)), 3), 6)
    }

    static func size(for count: Int) -> CGSize {
        let cols = columns(for: count)
        let rows = max(1, Int((Double(count) / Double(cols)).rounded(.up)))
        let shownRows = min(rows, maxRows)
        let width = CGFloat(cols) * cellWidth + CGFloat(cols - 1) * spacing + 2 * inset
        var grid = CGFloat(shownRows) * cellHeight + CGFloat(shownRows - 1) * spacing + 2 * inset
        if rows > maxRows { grid += cellHeight * 0.4 } // peek at the next row so it's clearly scrollable
        return CGSize(width: max(width, 300), height: header + grid)
    }
}

// MARK: - Views

struct StackView: View {
    @ObservedObject var model: StackModel
    let columns: Int

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if model.canGoBack {
                    Button { model.back() } label: {
                        Image(systemName: "chevron.left").font(.system(size: 13, weight: .semibold))
                    }
                    .buttonStyle(.borderless)
                }
                Text(model.title)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 8)
                Button("Open in Finder") { model.openInFinder() }
                    .buttonStyle(.borderless)
                    .font(.system(size: 12))
            }
            .padding(.horizontal, 14)
            .frame(height: StackLayout.header)

            Divider().opacity(0.5)

            if model.entries.isEmpty {
                Text("This folder is empty")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(StackLayout.cellWidth),
                                                                 spacing: StackLayout.spacing),
                                             count: columns),
                              spacing: StackLayout.spacing) {
                        ForEach(model.entries) { entry in
                            StackEntryView(entry: entry, model: model)
                        }
                    }
                    .padding(StackLayout.inset)
                }
            }
        }
        .background(VisualEffectBackground(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
        )
    }
}

struct StackEntryView: View {
    let entry: StackModel.Entry
    let model: StackModel
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: entry.icon)
                .resizable()
                .interpolation(.high)
                .frame(width: StackLayout.iconSize, height: StackLayout.iconSize)
            Text(entry.name)
                .font(.system(size: 11))
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .padding(4)
        .frame(width: StackLayout.cellWidth, height: StackLayout.cellHeight, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.1 : 0))
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { model.open(entry) }
        // Drag files out of the stack into other apps, or onto the dock to pin them.
        .onDrag { NSItemProvider(object: entry.url as NSURL) }
        .contextMenu {
            Button("Open") { model.open(entry) }
            Button("Show in Finder") { model.reveal(entry) }
        }
    }
}

// MARK: - Window

final class StackPanel: NSPanel {
    init() {
        super.init(contentRect: .zero,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered,
                   defer: false)
        isFloatingPanel = true
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .fullScreenAuxiliary]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isMovable = false
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Shows and hides the stack popup next to a dock icon.
@MainActor
final class StackController {
    private let ui: DockUIState
    private weak var dockPanel: NSWindow?
    private var panel: StackPanel?
    private var monitors: [Any] = []
    private(set) var openItemID: String?

    init(ui: DockUIState, dockPanel: NSWindow) {
        self.ui = ui
        self.dockPanel = dockPanel
    }

    /// Opens the stack for `item`, or closes it if it's already open.
    func toggle(_ item: DockItem, anchor: NSRect, edge: DockEdge, clearance: CGFloat, visibleFrame: NSRect) {
        if openItemID == item.id {
            close()
            return
        }
        close()

        let model = StackModel(root: item.url) { [weak self] in self?.close() }
        let count = model.entries.count
        let host = DockHostingView(rootView: StackView(model: model, columns: StackLayout.columns(for: count)))
        host.sizingOptions = []

        let size = StackLayout.size(for: count)
        let frame = Self.frame(size: size, anchor: anchor, edge: edge,
                               clearance: clearance, visibleFrame: visibleFrame)
        let panel = StackPanel()
        panel.contentView = host
        panel.setFrame(frame, display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().alphaValue = 1
        }

        self.panel = panel
        openItemID = item.id
        ui.stackOpen = true
        installMonitors()
    }

    func close() {
        removeMonitors()
        openItemID = nil
        ui.stackOpen = false
        guard let panel else { return }
        self.panel = nil
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated { panel.orderOut(nil) }
        })
    }

    func closeIfRemoved(from items: [DockItem]) {
        if let id = openItemID, !items.contains(where: { $0.id == id }) { close() }
    }

    /// A click anywhere outside the stack closes it. Clicks on the dock are left to the
    /// dock, which closes or switches the stack itself.
    private func installMonitors() {
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.close() } }
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return }
                if event.window !== self.panel && event.window !== self.dockPanel {
                    DispatchQueue.main.async { MainActor.assumeIsolated { self.close() } }
                }
            }
            return event
        }) {
            monitors.append(local)
        }
    }

    private func removeMonitors() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors.removeAll()
    }

    private static func frame(size: CGSize, anchor: NSRect, edge: DockEdge,
                              clearance: CGFloat, visibleFrame vf: NSRect) -> NSRect {
        var origin: CGPoint
        switch edge {
        case .bottom: origin = CGPoint(x: anchor.midX - size.width / 2, y: anchor.maxY + clearance)
        case .top: origin = CGPoint(x: anchor.midX - size.width / 2, y: anchor.minY - clearance - size.height)
        case .left: origin = CGPoint(x: anchor.maxX + clearance, y: anchor.midY - size.height / 2)
        case .right: origin = CGPoint(x: anchor.minX - clearance - size.width, y: anchor.midY - size.height / 2)
        }
        let margin: CGFloat = 8
        origin.x = min(max(origin.x, vf.minX + margin), vf.maxX - size.width - margin)
        origin.y = min(max(origin.y, vf.minY + margin), vf.maxY - size.height - margin)
        return NSRect(origin: origin, size: size).integral
    }
}
