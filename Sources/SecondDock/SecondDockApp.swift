import AppKit
import ServiceManagement

@main
enum SecondDockMain {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory) // no icon in the real Dock, no app menu
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var store: DockStore!
    private var controller: DockController?
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        store = DockStore()
        controller = DockController(store: store)

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let image = NSImage(systemSymbolName: "dock.rectangle", accessibilityDescription: "Second Dock") {
            image.isTemplate = true
            item.button?.image = image
        } else {
            item.button?.title = "◧"
        }
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
    }

    // Rebuilt every time it opens so check marks are current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let store = self.store!

        menu.addItem(ActionMenuItem("Add Item…", key: "n") { store.presentAddPanel() })
        menu.addItem(.separator())

        menu.addItem(submenu("Position", DockEdge.allCases.map { edge in
            ActionMenuItem(edge.title, checked: store.edge == edge) { store.edge = edge }
        }))

        var displays = [ActionMenuItem("Primary Display", checked: store.displayID == 0) { store.displayID = 0 }]
        for screen in NSScreen.screens {
            let id = screen.displayID
            displays.append(ActionMenuItem(screen.localizedName, checked: store.displayID == id) { store.displayID = id })
        }
        menu.addItem(submenu("Display", displays))

        let sizes: [(String, CGFloat)] = [("Small", 40), ("Medium", 52), ("Large", 64), ("Extra Large", 80)]
        menu.addItem(submenu("Icon Size", sizes.map { name, size in
            ActionMenuItem(name, checked: store.iconSize == size) { store.iconSize = size }
        }))

        let mags: [(String, CGFloat)] = [("Off", 1.0), ("Subtle", 1.3), ("Medium", 1.6), ("Large", 2.0)]
        menu.addItem(submenu("Magnification", mags.map { name, value in
            ActionMenuItem(name, checked: store.magnification == value) { store.magnification = value }
        }))

        menu.addItem(ActionMenuItem("Automatically Hide", checked: store.autoHide) { store.autoHide.toggle() })
        menu.addItem(.separator())

        let loginEnabled = SMAppService.mainApp.status == .enabled
        menu.addItem(ActionMenuItem("Launch at Login", checked: loginEnabled) {
            do {
                if loginEnabled {
                    try SMAppService.mainApp.unregister()
                } else {
                    try SMAppService.mainApp.register()
                }
            } catch {
                NSApp.activate(ignoringOtherApps: true)
                NSAlert(error: error).runModal()
            }
        })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Quit Second Dock", key: "q") { NSApp.terminate(nil) })
    }

    private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        for item in items { menu.addItem(item) }
        parent.submenu = menu
        return parent
    }
}

/// An NSMenuItem that runs a closure.
@MainActor
final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, key: String = "", checked: Bool = false, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
        state = checked ? .on : .off
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func fire() { handler() }
}
