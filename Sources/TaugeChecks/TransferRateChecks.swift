import Foundation
import TaugeKit

/// Covers transfer throughput reporting: rates must come from delivered bytes,
/// settle quickly instead of staying at zero, and remaining times must not read
/// "0s" while a transfer is still unfinished.
func runTransferRateChecks() {
    run("transfer rate meter samples delivered bytes over a sliding window") {
        var meter = TransferRateMeter(window: 1.0, minimumSampleInterval: 0.1)
        meter.reset(at: 0)
        expectEqual(meter.bytesPerSecond, 0, "no rate before the first sample")
        expectEqual(meter.record(1_000, at: 0.05), 0, "no sample before the interval elapses")
        expectEqual(meter.record(1_000, at: 0.1), 20_000, "first sample reports the real rate")
        expectEqual(meter.record(500, at: 0.15), 20_000, "chunks inside an interval are folded in")
        expectEqual(meter.record(500, at: 0.2), 15_000, "the next sample uses all delivered bytes")

        for index in 3...11 {
            meter.record(1_000, at: Double(index) * 0.1)
        }
        // At t=1.1 the window covers t=0.1...1.1: 10,000 bytes in one second.
        expect(abs(meter.bytesPerSecond - 10_000) < 0.001, "the window keeps the recent throughput")

        // A long quiet gap is part of the average until the window slides past it.
        meter.record(1_000, at: 3.3)
        // The last sample before the gap was at t=1.1 (12,000 bytes).
        expect(abs(meter.bytesPerSecond - 1_000.0 / 2.2) < 0.01,
               "a stalled transfer's rate drops instead of staying stuck high")
    }

    run("transfer rate meter reset forgets the previous attempt") {
        var meter = TransferRateMeter()
        meter.reset(at: 0)
        meter.record(4_000, at: 0.1)
        expectEqual(meter.bytesPerSecond, 40_000, "first attempt has a rate")
        meter.reset(at: 0)
        expectEqual(meter.bytesPerSecond, 0, "reset clears the rate")
        expectEqual(meter.record(500, at: 0.05), 0, "the first interval starts fresh")
        expectEqual(meter.record(500, at: 0.1), 10_000, "the new attempt measures only its own bytes")
    }

    run("remaining duration rounds up instead of showing zero seconds") {
        expectEqual(FileAttributeFormatter.duration(0), "0s", "zero stays zero")
        expectEqual(FileAttributeFormatter.duration(0.2), "1s", "a fraction of a second reads as one second")
        expectEqual(FileAttributeFormatter.duration(1.2), "2s", "partial seconds round up")
        expectEqual(FileAttributeFormatter.duration(59.2), "1m 0s", "carry into minutes")
        expectEqual(FileAttributeFormatter.duration(3600.1), "1h 0m", "carry into hours")
        expectEqual(FileAttributeFormatter.duration(-1), "--", "invalid durations stay invalid")
    }
}
