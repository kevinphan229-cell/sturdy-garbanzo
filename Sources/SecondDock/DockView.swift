import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Transient UI state driven by the window controller (mouse position, drop target).
@MainActor
final class DockUIState: ObservableObject {
    /// Mouse position in panel coordinates (top-left origin), or nil when off the dock.
    @Published var pointer: CGPoint?
    @Published var dropIndex: Int?
    /// Length of the screen edge the dock sits on.
    @Published var availableLength: CGFloat = 10_000
    /// The dock item currently being dragged, shown faded in place.
    @Published var draggingID: String?
    /// The dock strip in screen coordinates; dropping an icon outside it removes the icon.
    var dockScreenRect: CGRect = .zero
    /// While a stack is open, the dock stays visible even with auto-hide on.
    var stackOpen = false
}

extension DockEdge {
    var alignment: Alignment {
        switch self {
        case .left: return .leading
        case .right: return .trailing
        case .top: return .top
        case .bottom: return .bottom
        }
    }

    var edgeSet: Edge.Set {
        switch self {
        case .left: return .leading
        case .right: return .trailing
        case .top: return .top
        case .bottom: return .bottom
        }
    }

    /// Unit vector pointing toward the screen edge (SwiftUI coordinates, y down).
    var outward: CGSize {
        switch self {
        case .left: return CGSize(width: -1, height: 0)
        case .right: return CGSize(width: 1, height: 0)
        case .top: return CGSize(width: 0, height: -1)
        case .bottom: return CGSize(width: 0, height: 1)
        }
    }
}

struct DockView: View {
    @ObservedObject var store: DockStore
    @ObservedObject var ui: DockUIState

    var body: some View {
        let m = DockMetrics(store: store, available: ui.availableLength)
        let scales = m.scales(pointerAlong: ui.pointer.map { m.along(of: $0) })
        let centers = m.centers(scales: scales)
        let hovered = ui.pointer.flatMap { m.hoveredIndex(pointer: $0, scales: scales, centers: centers) }

        ZStack {
            bar(m, scales: scales)
                .padding(m.edge.edgeSet, m.edgeGap)
                .frame(width: m.panelSize.width, height: m.panelSize.height, alignment: m.edge.alignment)

            if let i = hovered, store.items.indices.contains(i) {
                label(store.items[i].name, m: m, center: centers[i], scale: scales[i])
            }
        }
        .frame(width: m.panelSize.width, height: m.panelSize.height)
    }

    // MARK: - Bar

    @ViewBuilder
    private func bar(_ m: DockMetrics, scales: [CGFloat]) -> some View {
        let cells = ForEach(Array(store.items.enumerated()), id: \.element.id) { index, item in
            DockItemView(item: item,
                         metrics: m,
                         scale: index < scales.count ? scales[index] : 1,
                         isRunning: store.isRunning(item),
                         store: store,
                         ui: ui)
        }

        Group {
            if m.edge.isHorizontal {
                HStack(spacing: m.spacing) {
                    cells
                    if store.items.isEmpty { placeholder(m) }
                }
            } else {
                VStack(spacing: m.spacing) {
                    cells
                    if store.items.isEmpty { placeholder(m) }
                }
            }
        }
        .padding(m.padding)
        .background(VisualEffectBackground(cornerRadius: m.cornerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: m.cornerRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
        )
        .overlay(alignment: .topLeading) { dropMarker(m) }
        .animation(.easeOut(duration: 0.15), value: ui.pointer == nil)
        .onDrop(of: [.fileURL], delegate: DockDropDelegate(store: store, ui: ui, metrics: m))
    }

    private func placeholder(_ m: DockMetrics) -> some View {
        RoundedRectangle(cornerRadius: m.iconSize * 0.22, style: .continuous)
            .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
            .foregroundStyle(.secondary)
            .overlay(
                Image(systemName: "plus")
                    .font(.system(size: m.iconSize * 0.35, weight: .medium))
                    .foregroundStyle(.secondary)
            )
            .frame(width: m.iconSize, height: m.iconSize)
            .contentShape(Rectangle())
            .onTapGesture { store.presentAddPanel() }
    }

    @ViewBuilder
    private func dropMarker(_ m: DockMetrics) -> some View {
        if let index = ui.dropIndex {
            let pos = m.markerPosition(index)
            Capsule()
                .fill(Color.accentColor)
                .frame(width: m.edge.isHorizontal ? 3 : m.iconSize,
                       height: m.edge.isHorizontal ? m.iconSize : 3)
                .offset(x: m.edge.isHorizontal ? pos - 1.5 : m.padding,
                        y: m.edge.isHorizontal ? m.padding : pos - 1.5)
                .allowsHitTesting(false)
        }
    }

    // MARK: - Hover label

    @ViewBuilder
    private func label(_ text: String, m: DockMetrics, center: CGFloat, scale: CGFloat) -> some View {
        let offset = m.edgeGap + m.padding + m.iconSize * scale + 8
        let w = m.panelSize.width
        let h = m.panelSize.height
        let bubble = HoverLabel(text: text)

        switch m.edge {
        case .bottom:
            bubble.fixedSize().position(x: center, y: h - offset - 12)
        case .top:
            bubble.fixedSize().position(x: center, y: offset + 12)
        case .left:
            bubble.frame(width: w - offset, alignment: .leading)
                .position(x: offset + (w - offset) / 2, y: center)
        case .right:
            bubble.frame(width: w - offset, alignment: .trailing)
                .position(x: (w - offset) / 2, y: center)
        }
    }
}

// MARK: - Item

struct DockItemView: View {
    let item: DockItem
    let metrics: DockMetrics
    let scale: CGFloat
    let isRunning: Bool
    let store: DockStore
    let ui: DockUIState

    var body: some View {
        let m = metrics
        let size = m.iconSize * scale
        let dotOffset = m.padding / 2 + 2

        Image(nsImage: item.icon)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            // Fixed thickness across the bar: magnified icons overflow away from the screen edge.
            .frame(width: m.edge.isHorizontal ? size : m.iconSize,
                   height: m.edge.isHorizontal ? m.iconSize : size,
                   alignment: m.edge.alignment)
            .overlay(alignment: m.edge.alignment) {
                if isRunning {
                    Circle()
                        .fill(Color.primary.opacity(0.75))
                        .frame(width: 4, height: 4)
                        .offset(x: m.edge.outward.width * dotOffset,
                                y: m.edge.outward.height * dotOffset)
                }
            }
            .opacity(ui.draggingID == item.id ? 0.35 : 1)
            // Clicks, right-click menu and dragging (including drag-off-to-remove) live in AppKit.
            .overlay(DockItemInteraction(item: item, store: store, ui: ui))
    }
}

struct HoverLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(VisualEffectBackground(cornerRadius: 7))
            .allowsHitTesting(false)
    }
}

// MARK: - Background blur

struct VisualEffectBackground: NSViewRepresentable {
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        view.maskImage = Self.mask(radius: cornerRadius)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        if view.maskImage?.capInsets.top != cornerRadius {
            view.maskImage = Self.mask(radius: cornerRadius)
        }
    }

    /// A stretchable rounded-rect mask (the standard way to round an NSVisualEffectView).
    static func mask(radius: CGFloat) -> NSImage {
        let edge = 2 * radius + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

// MARK: - Drop handling

/// Accepts files from Finder (adds them) and icons dragged within the dock (reorders them).
struct DockDropDelegate: DropDelegate {
    let store: DockStore
    let ui: DockUIState
    let metrics: DockMetrics

    private func index(for info: DropInfo) -> Int {
        metrics.insertionIndex(barAlong: metrics.edge.isHorizontal ? info.location.x : info.location.y)
    }

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.fileURL])
    }

    func dropEntered(info: DropInfo) {
        let i = index(for: info)
        MainActor.assumeIsolated {
            ui.pointer = nil
            ui.dropIndex = i
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        let i = index(for: info)
        MainActor.assumeIsolated {
            if ui.dropIndex != i { ui.dropIndex = i }
        }
        return DropProposal(operation: .copy)
    }

    func dropExited(info: DropInfo) {
        MainActor.assumeIsolated { ui.dropIndex = nil }
    }

    func performDrop(info: DropInfo) -> Bool {
        let target = index(for: info)
        let providers = info.itemProviders(for: [.fileURL])
        MainActor.assumeIsolated { ui.dropIndex = nil }
        guard !providers.isEmpty else { return false }

        let collector = URLCollector(count: providers.count)
        let group = DispatchGroup()
        for (i, provider) in providers.enumerated() {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url { collector.set(url, at: i) }
                group.leave()
            }
        }
        let store = self.store
        group.notify(queue: .main) {
            MainActor.assumeIsolated { store.insert(collector.urls, at: target) }
        }
        return true
    }
}

private final class URLCollector: @unchecked Sendable {
    private var slots: [URL?]
    private let lock = NSLock()

    init(count: Int) { slots = Array(repeating: nil, count: count) }

    func set(_ url: URL, at index: Int) {
        lock.lock(); defer { lock.unlock() }
        slots[index] = url
    }

    var urls: [URL] {
        lock.lock(); defer { lock.unlock() }
        return slots.compactMap { $0 }
    }
}
