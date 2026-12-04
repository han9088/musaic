import AVFoundation

extension CMTime {
    init(microseconds: Int64) { self.init(value: microseconds, timescale: 1_000_000) }

    var microseconds: Int64? {
        guard isNumeric else { return nil }
        return max(0, convertScale(1_000_000, method: .roundHalfAwayFromZero).value)
    }
}

struct ClippingAudioSource {
    let start: CMTime
    let end: CMTime?

    init(_ message: SourceMessage) throws {
        let startUs = message.startUs ?? 0
        guard startUs >= 0, message.endUs.map({ $0 >= startUs }) ?? true else {
            throw invalidSource("Invalid clipping interval")
        }
        start = CMTime(microseconds: startUs)
        end = message.endUs.map(CMTime.init(microseconds:))
    }
}
