import AVFoundation

/// Each queued occurrence has a distinct AVPlayerItem, including the extra
/// occurrence used to cross a repeat boundary without stopping playback.
final class IndexedPlayerItem: AVPlayerItem {
    private(set) var source: UriAudioSource

    init(source: UriAudioSource, control: LoadControl) {
        self.source = source
        super.init(asset: source.asset, automaticallyLoadedAssetKeys: ["duration"])
        audioTimePitchAlgorithm = .timeDomain
        apply(control)
        if let clip = source.clip {
            forwardPlaybackEndTime = clip.end ?? .invalid
            if clip.start > .zero {
                seek(to: clip.start, toleranceBefore: .zero, toleranceAfter: .zero, completionHandler: nil)
            }
        }
    }

    func reuseForClipChange(to next: UriAudioSource) -> Bool {
        guard status == .readyToPlay, next.reuseAssetForClipChange(from: source) else { return false }
        source = next
        forwardPlaybackEndTime = next.clip?.end ?? .invalid
        return true
    }

    func apply(_ control: LoadControl) {
        if let micros = control.forwardBufferUs { preferredForwardBufferDuration = Double(micros) / 1_000_000 }
        canUseNetworkResourcesForLiveStreamingWhilePaused = control.networkWhilePaused
        preferredPeakBitRate = control.peakBitRate ?? 0
    }

    var origin: CMTime { source.clip?.start ?? seekableTimeRanges.last?.timeRangeValue.start ?? .zero }

    var durationUs: Int64? {
        let loadedDuration: CMTime
        if duration.isNumeric {
            loadedDuration = duration
        } else if asset.statusOfValue(forKey: "duration", error: nil) == .loaded {
            loadedDuration = asset.duration
        } else {
            loadedDuration = .invalid
        }
        if let clip = source.clip { return ((clip.end ?? loadedDuration) - clip.start).microseconds }
        if let window = seekableTimeRanges.last?.timeRangeValue.duration.microseconds, window > 0 {
            return window
        }
        return loadedDuration.microseconds
    }

    var positionUs: Int64 { (currentTime() - origin).microseconds ?? 0 }

    var bufferedUs: Int64 {
        let end = loadedTimeRanges.last?.timeRangeValue.end ?? currentTime()
        let buffered = (end - origin).microseconds ?? 0
        return durationUs.map { min($0, buffered) } ?? buffered
    }
}
