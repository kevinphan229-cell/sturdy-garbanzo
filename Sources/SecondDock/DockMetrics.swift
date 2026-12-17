import CoreGraphics
import Foundation

/// All dock geometry in one place, shared by the SwiftUI view and the window controller.
///
/// "Along" is the axis the icons are laid out on; "across" is the axis pointing away
/// from the screen edge. Panel coordinates use a top-left origin (SwiftUI style).
struct DockMetrics {
    let edge: DockEdge
    let count: Int
    let iconSize: CGFloat
    let magnification: CGFloat

    var spacing: CGFloat { 8 }
    var padding: CGFloat { 10 }
    var edgeGap: CGFloat { 6 }

    @MainActor
    init(store: DockStore, available: CGFloat) {
        self.init(edge: store.edge,
                  count: store.items.count,
                  preferredIconSize: store.iconSize,
                  magnification: store.magnification,
                  available: available)
    }

    init(edge: DockEdge, count: Int, preferredIconSize: CGFloat, magnification: CGFloat, available: CGFloat) {
        self.edge = edge
        self.count = count
        self.magnification = max(1, magnification)
        // Shrink icons when there are too many to fit along the screen edge.
        let n = CGFloat(max(count, 1))
        let fixed = Self.alongMargin(edge) + (n - 1) * 8 + 2 * 10
        let fit = (available - fixed) / (n + 3 * (self.magnification - 1))
        self.iconSize = max(16, min(preferredIconSize, fit.rounded(.down)))
    }

    private static func alongMargin(_ edge: DockEdge) -> CGFloat {
        // Horizontal docks get extra room so hover labels on the end icons are not clipped.
        edge.isHorizontal ? 96 : 16
    }

    // MARK: - Sizes

    var slots: Int { max(count, 1) }
    var baseLength: CGFloat {
        CGFloat(slots) * iconSize + CGFloat(slots - 1) * spacing + 2 * padding
    }
    var thickness: CGFloat { iconSize + 2 * padding }
    var growth: CGFloat { iconSize * (magnification - 1) }
    var labelRoom: CGFloat { edge.isHorizontal ? 34 : 180 }

    /// The part of the panel where the mouse counts as "on the dock".
    var hotAcross: CGFloat { edgeGap + thickness + growth + 10 }
    var panelAlong: CGFloat { baseLength + 3 * growth + Self.alongMargin(edge) }
    var panelAcross: CGFloat { hotAcross + labelRoom }
    var panelSize: CGSize {
        edge.isHorizontal
            ? CGSize(width: panelAlong, height: panelAcross)
            : CGSize(width: panelAcross, height: panelAlong)
    }
    var cornerRadius: CGFloat { min(18, thickness * 0.3) }

    // MARK: - Magnification

    /// Icon center along the axis when nothing is magnified, in panel coordinates.
    func baseCenter(_ i: Int) -> CGFloat {
        (panelAlong - baseLength) / 2 + padding + CGFloat(i) * (iconSize + spacing) + iconSize / 2
    }

    func scales(pointerAlong: CGFloat?) -> [CGFloat] {
        (0..<count).map { i in
            guard let p = pointerAlong, magnification > 1 else { return 1 }
            let radius = iconSize * 2.5
            let d = abs(p - baseCenter(i))
            guard d < radius else { return 1 }
            let weight = (1 + cos(.pi * d / radius)) / 2
            return 1 + (magnification - 1) * weight
        }
    }

    /// Real icon centers along the axis for the given scales, in panel coordinates.
    func centers(scales: [CGFloat]) -> [CGFloat] {
        let total = scales.reduce(0) { $0 + iconSize * $1 }
        let barLength = 2 * padding + total + CGFloat(max(count - 1, 0)) * spacing
        var cursor = (panelAlong - barLength) / 2 + padding
        return scales.map { s in
            let size = iconSize * s
            defer { cursor += size + spacing }
            return cursor + size / 2
        }
    }

    /// Distance of a panel-coordinate point from the screen edge.
    func across(of point: CGPoint) -> CGFloat {
        switch edge {
        case .bottom: return panelSize.height - point.y
        case .top: return point.y
        case .left: return point.x
        case .right: return panelSize.width - point.x
        }
    }

    func along(of point: CGPoint) -> CGFloat {
        edge.isHorizontal ? point.x : point.y
    }

    func hoveredIndex(pointer: CGPoint, scales: [CGFloat], centers: [CGFloat]) -> Int? {
        guard across(of: pointer) <= hotAcross else { return nil }
        let a = along(of: pointer)
        return centers.indices.first { i in
            abs(a - centers[i]) <= (iconSize * scales[i] + spacing) / 2
        }
    }

    // MARK: - Drag and drop

    /// Where a drop at `barAlong` (in the bar's own coordinates) should insert.
    func insertionIndex(barAlong: CGFloat) -> Int {
        let raw = Int(((barAlong - padding - iconSize / 2) / (iconSize + spacing)).rounded(.down)) + 1
        return min(max(raw, 0), count)
    }

    /// Position of the insertion marker in the bar's own coordinates.
    func markerPosition(_ index: Int) -> CGFloat {
        padding + CGFloat(index) * (iconSize + spacing) - spacing / 2
    }
}
