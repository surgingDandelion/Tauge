import Foundation

/// One command block's visible band inside the terminal viewport.
public struct CommandBlockBand: Equatable, Identifiable, Sendable {
    /// Scroll-invariant row the block starts at; also its identity.
    public let id: Int
    /// Distance from the top of the viewport to the visible part of the block.
    public let top: CGFloat
    public let height: CGFloat
    public let failed: Bool
    /// True when the block's first row is on screen, so a divider can be drawn.
    public let showsDivider: Bool

    public init(id: Int, top: CGFloat, height: CGFloat, failed: Bool, showsDivider: Bool) {
        self.id = id
        self.top = top
        self.height = height
        self.failed = failed
        self.showsDivider = showsDivider
    }
}

/// Maps command blocks (scroll-invariant buffer rows) onto viewport geometry.
///
/// Pure arithmetic so the overlay can be checked without a terminal view.
public enum CommandBlockLayout {
    /// - Parameters:
    ///   - blocks: start row, end row (inclusive) and whether the command failed.
    ///   - viewportTopRow: scroll-invariant row of the first visible row.
    ///   - lineHeight: height of one buffer row in points.
    ///   - viewHeight: height of the terminal view in points.
    /// - Returns: the bands that intersect the viewport, in block order.
    public static func bands(blocks: [(startRow: Int, endRow: Int, failed: Bool)],
                             viewportTopRow: Int,
                             lineHeight: CGFloat,
                             viewHeight: CGFloat) -> [CommandBlockBand] {
        guard lineHeight > 0, viewHeight > 0 else { return [] }
        var result: [CommandBlockBand] = []
        for block in blocks {
            let rawTop = CGFloat(block.startRow - viewportTopRow) * lineHeight
            let rawBottom = CGFloat(block.endRow + 1 - viewportTopRow) * lineHeight
            let top = max(0, rawTop)
            let bottom = min(viewHeight, rawBottom)
            guard bottom > top else { continue }
            result.append(CommandBlockBand(id: block.startRow,
                                           top: top,
                                           height: bottom - top,
                                           failed: block.failed,
                                           showsDivider: rawTop >= 0 && rawTop < viewHeight))
        }
        return result
    }
}
