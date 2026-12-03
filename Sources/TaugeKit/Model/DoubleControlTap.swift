import Foundation

/// Detects a standalone double tap of the Control modifier.
///
/// Terminal users hold Control constantly for chords such as Ctrl+C or
/// Ctrl+Arrow. The detector therefore only accepts two clean press/release
/// cycles: no other modifier held, no key pressed during the press, and no
/// key pressed between the two taps. A chord invalidates the candidate instead
/// of firing the palette mid-shortcut.
///
/// Pure timing logic, kept free of AppKit so the edge cases are covered by
/// TaugeChecks without a window server.
public struct DoubleControlTapDetector: Sendable {
    /// Maximum time between the first Control release and the second release.
    public var interval: TimeInterval

    private var controlDown = false
    private var pressIsClean = false
    private var lastReleaseAt: TimeInterval?

    public init(interval: TimeInterval = 0.4) {
        self.interval = interval
    }

    /// Feeds a flags-changed event. Returns true only on the release of the
    /// second consecutive clean tap.
    ///
    /// - Parameters:
    ///   - controlDown: Whether Control is down after the event.
    ///   - otherModifiers: Whether Command, Option or Shift is also held.
    ///   - time: Event timestamp in seconds (NSEvent.timestamp).
    public mutating func handleFlagsChange(controlDown: Bool,
                                           otherModifiers: Bool,
                                           at time: TimeInterval) -> Bool {
        if controlDown {
            if self.controlDown {
                // Another modifier joined a held Control; this is a chord.
                if otherModifiers {
                    pressIsClean = false
                    lastReleaseAt = nil
                }
                return false
            }
            self.controlDown = true
            pressIsClean = !otherModifiers
            if let lastReleaseAt, time - lastReleaseAt > interval {
                self.lastReleaseAt = nil
            }
            return false
        }

        // A modifier change while Control is not down also breaks the pair
        // (for example Shift between two Control taps).
        guard self.controlDown else {
            lastReleaseAt = nil
            return false
        }

        self.controlDown = false
        let clean = pressIsClean && !otherModifiers
        pressIsClean = false
        guard clean else {
            lastReleaseAt = nil
            return false
        }

        guard let lastReleaseAt else {
            self.lastReleaseAt = time
            return false
        }
        if time - lastReleaseAt <= interval {
            self.lastReleaseAt = nil
            return true
        }
        self.lastReleaseAt = time
        return false
    }

    /// Any real key press cancels a prospective double tap. While Control is
    /// held it also marks the press as a chord.
    public mutating func handleKeyDown(controlDown: Bool, at time: TimeInterval) {
        lastReleaseAt = nil
        if controlDown {
            pressIsClean = false
        }
    }

    public mutating func reset() {
        controlDown = false
        pressIsClean = false
        lastReleaseAt = nil
    }
}
