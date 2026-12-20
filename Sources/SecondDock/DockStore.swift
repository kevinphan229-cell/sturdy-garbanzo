import AppKit
import Combine

/// The screen edge the dock is attached to.
enum DockEdge: String, CaseIterable {
    case left, right, top, bottom

    var title: String { rawValue.capitalized }
    var isHorizontal: Bool { self == .top || self == .bottom }
}

/// One pinned app, folder or file.
struct DockItem: Identifiable, Equatable {
    let url: URL
    let name: String
    let bundleID: String?
    let icon: NSImage
    /// A plain folder (not an app or other package): can open as a stack.
    let isFolder: Bool

    var id: String { url.path }
    var isApp: Bool { url.pathExtension.lowercased() == "app" }

    @MainActor
    init(url: URL) {
        self.url = url
        var display = FileManager.default.displayName(atPath: url.path)
        if display.lowercased().hasSuffix(".app") { display = String(display.dropLast(4)) }
        name = display
        bundleID = url.pathExtension.lowercased() == "app" ? Bundle(url: url)?.bundleIdentifier : nil
        icon = NSWorkspace.shared.icon(forFile: url.path)
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        isFolder = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
    }

    static func == (lhs: DockItem, rhs: DockItem) -> Bool { lhs.url == rhs.url }
}

/// Holds the dock's items and settings, persisted in UserDefaults.
@MainActor
final class DockStore: ObservableObject {
    private enum Key {
        static let items = "items"
        static let edge = "edge"
        static let iconSize = "iconSize"
        static let magnification = "magnification"
        static let autoHide = "autoHide"
        static let display = "displayID"
        static let finderFolders = "finderFolders"
    }

    private static let defaultPaths = [
        "/System/Library/CoreServices/Finder.app",
        "/Applications/Safari.app",
        "/System/Applications/Notes.app",
        "/System/Applications/Calendar.app",
        "/System/Applications/System Settings.app",
        NSHomeDirectory() + "/Downloads",
    ]

    private let defaults = UserDefaults.standard
    private var cancellables = Set<AnyCancellable>()

    @Published var items: [DockItem] {
        didSet { defaults.set(items.map(\.url.path), forKey: Key.items) }
    }
    @Published var edge: DockEdge {
        didSet { defaults.set(edge.rawValue, forKey: Key.edge) }
    }
    @Published var iconSize: CGFloat {
        didSet { defaults.set(Double(iconSize), forKey: Key.iconSize) }
    }
    @Published var magnification: CGFloat {
        didSet { defaults.set(Double(magnification), forKey: Key.magnification) }
    }
    @Published var autoHide: Bool {
        didSet { defaults.set(autoHide, forKey: Key.autoHide) }
    }
    /// 0 means "the primary display".
    @Published var displayID: UInt32 {
        didSet { defaults.set(Int(displayID), forKey: Key.display) }
    }
    /// Folders the user chose to open in Finder instead of as a stack.
    @Published var finderFolderPaths: Set<String> {
        didSet { defaults.set(Array(finderFolderPaths), forKey: Key.finderFolders) }
    }
    @Published private(set) var runningBundleIDs: Set<String> = []

    init() {
        let d = UserDefaults.standard
        if let paths = d.stringArray(forKey: Key.items) {
            items = paths.map { DockItem(url: URL(fileURLWithPath: $0)) }
        } else {
            items = Self.defaultPaths
                .filter { FileManager.default.fileExists(atPath: $0) }
                .map { DockItem(url: URL(fileURLWithPath: $0)) }
        }
        edge = DockEdge(rawValue: d.string(forKey: Key.edge) ?? "") ?? .right
        let size = d.double(forKey: Key.iconSize)
        iconSize = size > 0 ? size : 52
        let mag = d.double(forKey: Key.magnification)
        magnification = mag >= 1 ? mag : 1.6
        autoHide = d.bool(forKey: Key.autoHide)
        displayID = UInt32(truncatingIfNeeded: d.integer(forKey: Key.display))
        finderFolderPaths = Set(d.stringArray(forKey: Key.finderFolders) ?? [])

        NSWorkspace.shared.publisher(for: \.runningApplications, options: [.initial, .new])
            .map { Set($0.compactMap(\.bundleIdentifier)) }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] ids in
                MainActor.assumeIsolated { self?.runningBundleIDs = ids }
            }
            .store(in: &cancellables)
    }

    // MARK: - Queries

    func isRunning(_ item: DockItem) -> Bool {
        guard let id = item.bundleID else { return false }
        return runningBundleIDs.contains(id)
    }

    func opensAsStack(_ item: DockItem) -> Bool {
        item.isFolder && !finderFolderPaths.contains(item.id)
    }

    func setOpensAsStack(_ item: DockItem, _ asStack: Bool) {
        if asStack { finderFolderPaths.remove(item.id) } else { finderFolderPaths.insert(item.id) }
    }

    // MARK: - Actions

    /// Set by the dock controller so clicks can open stacks next to the clicked icon.
    var activationHandler: ((DockItem, NSRect) -> Void)?

    /// A click on a dock icon. `anchor` is the icon's rectangle in screen coordinates.
    func activate(_ item: DockItem, anchor: NSRect) {
        if let handler = activationHandler {
            handler(item, anchor)
        } else {
            open(item)
        }
    }

    func open(_ item: DockItem) {
        if item.isApp {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.openApplication(at: item.url, configuration: config) { _, error in
                if let error { NSLog("Second Dock: could not open app: \(error.localizedDescription)") }
            }
        } else {
            NSWorkspace.shared.open(item.url)
        }
    }

    func quit(_ item: DockItem) {
        guard let id = item.bundleID else { return }
        NSRunningApplication.runningApplications(withBundleIdentifier: id).forEach { $0.terminate() }
    }

    func reveal(_ item: DockItem) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    func remove(_ item: DockItem) {
        items.removeAll { $0 == item }
    }

    /// Inserts URLs at `index`. URLs already in the dock are moved instead of duplicated.
    func insert(_ urls: [URL], at index: Int) {
        var list = items
        var target = min(max(index, 0), list.count)
        for raw in urls {
            let url = Self.normalized(raw)
            let item: DockItem
            if let existing = list.firstIndex(where: { $0.url == url }) {
                item = list.remove(at: existing)
                if existing < target { target -= 1 }
            } else {
                item = DockItem(url: url)
            }
            list.insert(item, at: target)
            target += 1
        }
        if list != items { items = list }
    }

    func presentAddPanel() {
        let panel = NSOpenPanel()
        panel.title = "Add to Second Dock"
        panel.prompt = "Add"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK {
            insert(panel.urls, at: items.count)
        }
    }

    private static func normalized(_ url: URL) -> URL {
        let path = ((url as NSURL).filePathURL ?? url).standardizedFileURL.path
        return URL(fileURLWithPath: path)
    }
}
