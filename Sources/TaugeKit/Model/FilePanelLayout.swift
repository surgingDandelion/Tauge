import CoreGraphics

/// Width rules for the right-hand file panel.
public enum FilePanelLayout {
    public static let minimumWidth: CGFloat = 320
    public static let defaultWidth: CGFloat = 460

    /// Width after the divider moved by delta points. The divider sits to the
    /// left of the panel, so moving it right makes the panel narrower.
    public static func width(base: CGFloat, delta: CGFloat, maxWidth: CGFloat) -> CGFloat {
        let upper = max(minimumWidth, maxWidth)
        return min(max(base - delta, minimumWidth), upper)
    }
}
