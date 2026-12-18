import Foundation

/// Measures recent transfer throughput from bytes that have actually arrived.
///
/// A chunk acknowledgement is not a steady sample: the window can deliver
/// several chunks in a burst and then wait for the next round trip. Sampling
/// the cumulative total on a short cadence and keeping a one-second window
/// gives a readable rate from the beginning of the transfer without the spikes
/// of a single `chunk / delta` sample.
public struct TransferRateMeter: Sendable {
    private struct Sample {
        var time: TimeInterval
        var bytes: Int64
    }

    private var samples: [Sample] = []
    private var totalBytes: Int64 = 0
    private var rate: Double = 0
    private let window: TimeInterval
    private let minimumSampleInterval: TimeInterval

    /// `window` is how much recent history contributes to the rate;
    /// `minimumSampleInterval` keeps the sample list small on fast links.
    public init(window: TimeInterval = 1.0, minimumSampleInterval: TimeInterval = 0.1) {
        self.window = max(0.05, window)
        self.minimumSampleInterval = max(0, minimumSampleInterval)
    }

    /// The latest measured rate in bytes per second, or 0 before the first
    /// sample has had time to accumulate.
    public var bytesPerSecond: Double { rate }

    /// Starts a fresh measurement. `time` is a monotonic timestamp in seconds.
    public mutating func reset(at time: TimeInterval) {
        samples = [Sample(time: time, bytes: 0)]
        totalBytes = 0
        rate = 0
    }

    /// Records `bytes` that were actually transferred and returns the
    /// updated rate. Bytes arriving within the sample interval are folded into
    /// the next sample instead of producing a zero-length delta.
    @discardableResult
    public mutating func record(_ bytes: Int64, at time: TimeInterval) -> Double {
        guard bytes > 0 else { return rate }
        if samples.isEmpty { reset(at: time) }
        totalBytes += bytes
        guard let oldest = samples.first, time > oldest.time else { return rate }
        guard let last = samples.last, time - last.time >= minimumSampleInterval else {
            return rate
        }
        samples.append(Sample(time: time, bytes: totalBytes))
        let cutoff = time - window
        while samples.count > 2, samples[1].time <= cutoff {
            samples.removeFirst()
        }
        let first = samples[0]
        let elapsed = time - first.time
        if elapsed > 0 {
            rate = Double(totalBytes - first.bytes) / elapsed
        }
        return rate
    }
}
