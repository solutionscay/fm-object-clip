import CoreGraphics

/// The width math of the list on the history page. Widths are whole points. Each result is clamped after it is
/// rounded, so the list, the divider and the minimum detail pane never need more than the width of the window.
enum ListWidth {
    /// The default and minimum width of the list.
    static let minimum: CGFloat = 340
    /// The maximum width of the list.
    static let maximum: CGFloat = 600
    /// The detail pane keeps at least this width. The list gets narrower before the detail pane does.
    static let minDetail: CGFloat = 400
    /// The width of the divider between the list and the detail pane.
    static let divider: CGFloat = 1

    /// The largest list width for a window of this width: the list, the divider and the minimum detail pane fit.
    /// Rounded down, so a fractional window width cannot push the detail pane past the edge.
    static func limit(in total: CGFloat) -> CGFloat {
        Swift.max(minimum, Swift.min(maximum, (total - minDetail - divider).rounded(.down)))
    }

    /// Rounds a width to whole points, then clamps it to the minimum and to the limit.
    static func clamp(_ width: CGFloat, limit: CGFloat) -> CGFloat {
        Swift.min(Swift.max(width.rounded(), minimum), limit)
    }

    /// The width on screen for a stored (or live) width in a window of this width.
    static func shown(_ width: CGFloat, in total: CGFloat) -> CGFloat {
        clamp(width, limit: limit(in: total))
    }

    /// The live width during a drag: the width at the start of the drag plus the horizontal translation.
    static func dragged(from start: CGFloat, by translation: CGFloat, limit: CGFloat) -> CGFloat {
        clamp(start + translation, limit: limit)
    }

    /// The width to store when a drag ends, or nil if the drag did not change the width on screen. A drag that moves
    /// only vertically, or that stays at a clamped edge, keeps the stored width.
    static func committed(from start: CGFloat, to end: CGFloat?) -> CGFloat? {
        guard let end, end != start else { return nil }
        return end
    }
}
