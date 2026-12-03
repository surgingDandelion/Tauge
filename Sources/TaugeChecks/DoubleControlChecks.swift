import Foundation
import TaugeKit

/// Covers the double-Control gesture: it must fire only for two clean taps and
/// must never fire while a Control chord is being typed.
func runDoubleControlChecks() {
    run("double control fires on two clean taps") {
        var detector = DoubleControlTapDetector(interval: 0.4)
        expect(!detector.handleFlagsChange(controlDown: true, otherModifiers: false, at: 1.00),
               "first press is only a candidate")
        expect(!detector.handleFlagsChange(controlDown: false, otherModifiers: false, at: 1.06),
               "first release starts the window")
        expect(!detector.handleFlagsChange(controlDown: true, otherModifiers: false, at: 1.22),
               "second press waits for release")
        expect(detector.handleFlagsChange(controlDown: false, otherModifiers: false, at: 1.28),
               "second clean release triggers")
    }

    run("double control ignores a slow second tap") {
        var detector = DoubleControlTapDetector(interval: 0.4)
        _ = detector.handleFlagsChange(controlDown: true, otherModifiers: false, at: 1.00)
        _ = detector.handleFlagsChange(controlDown: false, otherModifiers: false, at: 1.05)
        _ = detector.handleFlagsChange(controlDown: true, otherModifiers: false, at: 1.60)
        expect(!detector.handleFlagsChange(controlDown: false, otherModifiers: false, at: 1.65),
               "a second tap after the interval does not trigger")
    }

    run("double control ignores control chords") {
        var detector = DoubleControlTapDetector(interval: 0.4)
        _ = detector.handleFlagsChange(controlDown: true, otherModifiers: false, at: 1.00)
        detector.handleKeyDown(controlDown: true, at: 1.01)
        _ = detector.handleFlagsChange(controlDown: false, otherModifiers: false, at: 1.05)
        _ = detector.handleFlagsChange(controlDown: true, otherModifiers: false, at: 1.15)
        expect(!detector.handleFlagsChange(controlDown: false, otherModifiers: false, at: 1.20),
               "Control+C must not arm the gesture")

        var modified = DoubleControlTapDetector(interval: 0.4)
        _ = modified.handleFlagsChange(controlDown: true, otherModifiers: true, at: 1.00)
        _ = modified.handleFlagsChange(controlDown: false, otherModifiers: true, at: 1.05)
        _ = modified.handleFlagsChange(controlDown: true, otherModifiers: false, at: 1.15)
        expect(!modified.handleFlagsChange(controlDown: false, otherModifiers: false, at: 1.20),
               "Control+Shift is not a standalone tap")
    }

    run("double control resets when another key intervenes") {
        var detector = DoubleControlTapDetector(interval: 0.4)
        _ = detector.handleFlagsChange(controlDown: true, otherModifiers: false, at: 1.00)
        _ = detector.handleFlagsChange(controlDown: false, otherModifiers: false, at: 1.05)
        detector.handleKeyDown(controlDown: false, at: 1.10)
        _ = detector.handleFlagsChange(controlDown: true, otherModifiers: false, at: 1.20)
        expect(!detector.handleFlagsChange(controlDown: false, otherModifiers: false, at: 1.25),
               "typing between taps breaks the pair")
    }

    run("double control resets on an unrelated modifier tap") {
        var detector = DoubleControlTapDetector(interval: 0.4)
        _ = detector.handleFlagsChange(controlDown: true, otherModifiers: false, at: 1.00)
        _ = detector.handleFlagsChange(controlDown: false, otherModifiers: false, at: 1.05)
        _ = detector.handleFlagsChange(controlDown: false, otherModifiers: true, at: 1.10)
        _ = detector.handleFlagsChange(controlDown: false, otherModifiers: false, at: 1.12)
        _ = detector.handleFlagsChange(controlDown: true, otherModifiers: false, at: 1.20)
        expect(!detector.handleFlagsChange(controlDown: false, otherModifiers: false, at: 1.25),
               "a Shift tap between the two Controls breaks the pair")
    }
}
