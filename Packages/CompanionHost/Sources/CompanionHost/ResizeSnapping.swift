import BridgeProtocol
import CoreGraphics

/// Resizing a widget by its corner handle, like a Home Screen widget
/// (design S08Resize, S08ResizeL): the card follows the finger, and the
/// size it lands on is the offered size whose frame is nearest the corner.
///
/// On iPhone (2 columns) medium and large are equally wide, so height
/// decides between them: pulling down makes medium large, pushing up and in
/// returns to small. On iPad (4 columns) large is the full row, so width
/// decides. Pure functions, so the snapping can be tested without a view.
public enum ResizeSnapping {
    /// How far a nearer size must be before the card changes to it, so the
    /// layout doesn't flicker between two sizes at the halfway point.
    public static let hysteresis: CGFloat = 16

    /// The grid a card sits in.
    public struct Grid: Sendable, Equatable {
        public var columns: Int
        /// The whole grid's width.
        public var width: CGFloat
        public var spacing: CGFloat
        /// The usual height of small and medium cards.
        public var rowHeight: CGFloat
        /// The usual height of large cards.
        public var largeHeight: CGFloat

        public init(columns: Int, width: CGFloat, spacing: CGFloat, rowHeight: CGFloat, largeHeight: CGFloat) {
            self.columns = max(columns, 1)
            self.width = width
            self.spacing = spacing
            self.rowHeight = rowHeight
            self.largeHeight = largeHeight
        }

        public var columnWidth: CGFloat {
            max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
        }

        /// Columns a card of `size` takes: small 1, medium 2, large the whole row.
        public func span(of size: WidgetSize) -> Int {
            switch size {
            case .small: 1
            case .medium: min(2, columns)
            case .large: columns
            }
        }

        public func width(of size: WidgetSize) -> CGFloat {
            let span = CGFloat(span(of: size))
            return span * columnWidth + (span - 1) * spacing
        }

        public func height(of size: WidgetSize) -> CGFloat {
            size == .large ? largeHeight : rowHeight
        }

        public func frame(of size: WidgetSize) -> CGSize {
            CGSize(width: width(of: size), height: height(of: size))
        }
    }

    /// The size a card lands on after its handle moved by `translation`.
    ///
    /// - Parameters:
    ///   - start: the size when the drag began; `startFrame` is its frame then
    ///     (a card taller than usual keeps that extra height at every size).
    ///   - current: the size shown now (defaults to `start`); a different
    ///     size must be `hysteresis` nearer to replace it.
    ///   - offered: the sizes the widget offers, small to large.
    public static func size(for translation: CGSize, from start: WidgetSize, startFrame: CGSize,
                            current: WidgetSize? = nil, offered: [WidgetSize], in grid: Grid) -> WidgetSize {
        let current = current ?? start
        guard !offered.isEmpty else { return current }
        let corner = CGSize(width: startFrame.width + translation.width, height: startFrame.height + translation.height)
        let extra = startFrame.height - grid.height(of: start)
        func distance(_ size: WidgetSize) -> CGFloat {
            let target = grid.frame(of: size)
            return hypot(target.width - corner.width, target.height + extra - corner.height)
        }
        // Ties go to the smaller size: offered sizes run small to large.
        let best = offered.reduce(offered[0]) { distance($1) < distance($0) ? $1 : $0 }
        guard offered.contains(current) else { return best }
        return best != current && distance(best) < distance(current) - hysteresis ? best : current
    }

    /// The card's frame while it follows the finger: free between the
    /// smallest and largest offered frames, and resisting past them.
    public static func liveFrame(for translation: CGSize, startFrame: CGSize, start: WidgetSize,
                                 offered: [WidgetSize], in grid: Grid) -> CGSize {
        let sizes = offered.isEmpty ? [start] : offered
        let extra = startFrame.height - grid.height(of: start)
        let widths = sizes.map { grid.width(of: $0) }
        let heights = sizes.map { grid.height(of: $0) + extra }
        let width = soft(startFrame.width + translation.width, widths.min() ?? 0, widths.max() ?? 0)
        let height = soft(startFrame.height + translation.height, heights.min() ?? 0, heights.max() ?? 0)
        return CGSize(width: min(grid.width, max(0, width)), height: max(0, height))
    }

    /// The next (+1) or previous (-1) offered size, for the VoiceOver
    /// adjustable action and Shift + arrow keys; nil past either end.
    public static func step(from size: WidgetSize, by offset: Int, offered: [WidgetSize]) -> WidgetSize? {
        let ordered = WidgetSize.allCases.filter { offered.contains($0) }
        guard !ordered.isEmpty else { return nil }
        let index = ordered.firstIndex(of: size) ?? ordered.firstIndex { rank($0) >= rank(size) } ?? ordered.count - 1
        let target = index + offset
        return ordered.indices.contains(target) && ordered[target] != size ? ordered[target] : nil
    }

    private static func rank(_ size: WidgetSize) -> Int { WidgetSize.allCases.firstIndex(of: size) ?? 1 }

    /// Follows `value` between `low` and `high`; past them it moves a fifth
    /// as far (and at most 26 pt past the top), like a rubber band.
    static func soft(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        if value < low { return low - (low - value) * 0.2 }
        if value > high { return high + min(26, (value - high) * 0.2) }
        return value
    }
}
