import AVFoundation

/// AVQueuePlayer and Flutter callbacks are owned by the platform main thread.
@MainActor
final class AudioPlayer: NSObject, @preconcurrency PlayerHost, @preconcurrency AVPlayerItemMetadataOutputPushDelegate {
    private let player = AVQueuePlayer()
    private let events: PlayerEvents
    private var control: LoadControl
    private var root: AudioSource?
    private var tracks: [UriAudioSource] = []
    private var indices: [ObjectIdentifier: Int] = [:]
    private var shuffled: [Int] = []
    private var order: [Int] = []
    private var offsets: [Int: Int] = [:]
    private var index = 0
    private var repeatMode = RepeatMode.off
    private var shuffle = false
    private var playing = false
    private var speed: Float = 1
    private var state = PlaybackState.idle
    private var closed = false
    private var playerObservers: [NSKeyValueObservation] = []
    private var itemObservers: [NSKeyValueObservation] = []
    private var failureObserver: NSObjectProtocol?
    private var endObserver: NSObjectProtocol?
    private var current: IndexedPlayerItem?
    private var metadata: AVPlayerItemMetadataOutput?
    private var icyTitle: String?
    private var icyUrl: String?
    private var failure: NSError?
    private var loading: CheckedContinuation<Int64?, Error>?
    private var playback: CheckedContinuation<Void, Never>?
    private var seeking: CheckedContinuation<Void, Never>?
    private var seekSerial = 0
    private var seekTarget: CMTime?
    private var seekInFlight = false
    private var eventDelivery: Task<Void, Never>?

    init(control: LoadControl, events: PlayerEvents) {
        self.control = control
        self.events = events
        super.init()
        player.automaticallyWaitsToMinimizeStalling = control.waits
        player.allowsExternalPlayback = false
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                if let item = note.object as? IndexedPlayerItem { self?.ended(item) }
            }
        }
        playerObservers = [
            player.observe(\.currentItem) { [weak self] _, _ in
                DispatchQueue.main.async { self?.advanced() }
            },
            player.observe(\.timeControlStatus) { [weak self] _, _ in
                DispatchQueue.main.async { self?.refresh() }
            },
            player.observe(\.rate) { [weak self] _, _ in
                DispatchQueue.main.async { self?.refresh() }
            }
        ]
    }

    func load(source: SourceMessage, index: Int64, positionUs: Int64) async throws -> Int64? {
        try ensureOpen()
        let tree = try AudioSource(source)
        var sequence: [UriAudioSource] = []
        let shuffleOrder = tree.flatten(into: &sequence)
        guard sequence.isEmpty ? index == 0 : sequence.indices.contains(Int(index)) else {
            throw invalidSource("Invalid initial index")
        }
        cancelLoad()
        cancelSeek()
        player.pause()
        // setClip wraps its URI in a single-entry playlist, including when
        // clearing the bounds. Match the flattened track and keep its buffer.
        let reused = tracks.count == 1 && sequence.count == 1 &&
            current === player.currentItem && current?.reuseForClipChange(to: sequence[0]) == true
        if !reused {
            bind(nil)
            player.removeAllItems()
        }
        failure = nil
        install(tree, sequence: sequence, shuffleOrder: shuffleOrder)
        self.index = Int(index)
        state = .loading
        if !sequence.isEmpty && (reused || positionUs > 0) {
            seekTarget = CMTime(microseconds: max(0, positionUs))
        }
        send()
        guard !tracks.isEmpty else {
            state = .ready
            send()
            return 0
        }
        return try await withCheckedThrowingContinuation { continuation in
            loading = continuation
            reconcile()
            refresh()
            if playing && seekTarget == nil { player.rate = speed }
        }
    }

    private func ensureOpen() throws {
        if closed { throw PigeonError(code: "abort", message: "Player disposed", details: nil) }
    }

    private func cancelLoad() {
        loading?.resume(throwing: PigeonError(code: "abort", message: "Connection aborted", details: nil))
        loading = nil
    }

    private func cancelSeek() {
        seekSerial += 1
        seekTarget = nil
        seekInFlight = false
        seeking?.resume()
        seeking = nil
    }

    private func install(_ tree: AudioSource, sequence: [UriAudioSource], shuffleOrder: [Int]) {
        root = tree
        tracks = sequence
        indices = Dictionary(uniqueKeysWithValues: sequence.enumerated().map { (ObjectIdentifier($1), $0) })
        shuffled = shuffleOrder
        updateOrder()
    }

    private func updateOrder() {
        order = shuffle ? shuffled : Array(tracks.indices)
        offsets = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
    }

    private func replace(_ tree: AudioSource?) {
        guard let tree else { return }
        let previous = (player.currentItem as? IndexedPlayerItem)?.source
        var sequence: [UriAudioSource] = []
        let shuffleOrder = tree.flatten(into: &sequence)
        install(tree, sequence: sequence, shuffleOrder: shuffleOrder)
        let survivor = previous.flatMap { indices[ObjectIdentifier($0)] }
        if survivor == nil {
            cancelSeek()
            index = min(index, max(0, tracks.count - 1))
        } else if let survivor {
            index = survivor
        }
        if tracks.isEmpty {
            bind(nil)
            player.removeAllItems()
            state = .ready
            loading?.resume(returning: 0)
            loading = nil
        } else {
            if survivor == nil || (state == .completed && nextIndex(after: index) != nil) {
                state = .buffering
            }
            reconcile()
            refresh()
            if playing && state != .completed && seekTarget == nil { player.rate = speed }
        }
        send()
    }

    private func nextIndex(after index: Int) -> Int? {
        guard let offset = offsets[index] else { return nil }
        if repeatMode == .one { return index }
        if offset + 1 < order.count { return order[offset + 1] }
        return repeatMode == .all ? order.first : nil
    }

    /// Keep the current occurrence and the longest matching preloaded suffix.
    /// A repeated track requires a different AVPlayerItem for its next pass.
    private func reconcile() {
        guard let offset = offsets[index] else { return }
        var wanted = [tracks[index]]
        if repeatMode == .one {
            wanted.append(tracks[index])
        } else {
            var cursor = offset + 1
            while cursor < order.count {
                let next = tracks[order[cursor]]
                if next.lazy && wanted.count >= 2 { break }
                wanted.append(next)
                cursor += 1
            }
            if cursor == order.count, repeatMode == .all, let first = order.first {
                wanted.append(tracks[first])
            }
        }
        var existing = player.items().compactMap { $0 as? IndexedPlayerItem }
        if let start = existing.firstIndex(where: { $0.source === wanted[0] }) {
            for item in existing.prefix(start) { player.remove(item) }
            existing.removeFirst(start)
        }
        let matching = zip(existing, wanted).prefix { $0.source === $1 }.count
        for item in existing.dropFirst(matching) { player.remove(item) }
        for source in wanted.dropFirst(matching) {
            player.insert(IndexedPlayerItem(source: source, control: control), after: nil)
        }
        player.actionAtItemEnd = wanted.count > 1 ? .advance : .pause
        bind(player.currentItem as? IndexedPlayerItem)
    }

    private func advanced() {
        guard !closed, let item = player.currentItem as? IndexedPlayerItem, item !== current,
              let next = indices[ObjectIdentifier(item.source)] else { return }
        index = next
        cancelSeek()
        bind(item)
        if player.items().count <= 1 { reconcile() }
        refresh()
        send()
    }

    private func bind(_ item: IndexedPlayerItem?) {
        guard item !== current else { return }
        itemObservers.removeAll()
        if let failureObserver { NotificationCenter.default.removeObserver(failureObserver) }
        failureObserver = nil
        if let metadata { current?.remove(metadata) }
        metadata = nil
        icyTitle = nil
        icyUrl = nil
        current = item
        guard let item else { return }

        func observe<Value>(_ path: KeyPath<IndexedPlayerItem, Value>, buffered: Bool = false) -> NSKeyValueObservation {
            item.observe(path) { [weak self, weak item] _, _ in
                DispatchQueue.main.async {
                    guard let self, let item, self.player.currentItem === item, self.current === item else { return }
                    if buffered { self.send() } else { self.refresh() }
                }
            }
        }
        itemObservers = [observe(\.status), observe(\.isPlaybackBufferEmpty), observe(\.isPlaybackBufferFull),
                         observe(\.loadedTimeRanges, buffered: true), observe(\.seekableTimeRanges, buffered: true),
                         observe(\.duration, buffered: true)]
        failureObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main
        ) { [weak self, weak item] note in
            MainActor.assumeIsolated {
                guard let self, let item, self.player.currentItem === item else { return }
                self.fail(note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError ?? item.error as NSError?)
            }
        }
        let output = AVPlayerItemMetadataOutput(identifiers: nil)
        output.setDelegate(self, queue: .main)
        item.add(output)
        metadata = output
    }

    private func ended(_ item: IndexedPlayerItem) {
        // The system may already have removed the terminal item. Check its
        // source against this player's live queue to exclude stale notifications.
        guard !closed, state != .idle, state != .completed, seekTarget == nil,
              let finished = indices[ObjectIdentifier(item.source)], nextIndex(after: finished) == nil,
              player.currentItem === item || player.currentItem == nil
        else { return }
        index = finished
        bind(item)
        state = .completed
        send()
        finishPlay()
    }

    func metadataOutput(_ output: AVPlayerItemMetadataOutput, didOutputTimedMetadataGroups groups: [AVTimedMetadataGroup],
                        from track: AVPlayerItemTrack?) {
        guard output === metadata else { return }
        for item in groups.flatMap(\.items) {
            switch item.identifier?.rawValue {
            case "icy/StreamTitle": icyTitle = item.stringValue
            case "icy/StreamUrl": icyUrl = item.stringValue
            default: continue
            }
        }
        send()
    }

    private func refresh() {
        guard !closed, let item = current, player.currentItem === item else { return }
        if item.status == .failed { fail(item.error as NSError?); return }
        guard item.status == .readyToPlay else { return }
        // At the natural end AVQueuePlayer can pause before delivering the
        // item notification. A deliberate pause clears playing first.
        if playing, player.rate == 0, seekTarget == nil, loading == nil,
           nextIndex(after: index) == nil, let duration = item.durationUs,
           duration > 0, item.positionUs >= duration {
            ended(item)
            return
        }
        if let target = seekTarget {
            if !seekInFlight { beginSeek(item, target: target) }
            return
        }
        if state != .completed {
            let waits = playing ? player.timeControlStatus == .waitingToPlayAtSpecifiedRate : item.isPlaybackBufferEmpty
            let next: PlaybackState = waits ? .buffering : .ready
            if next != state { state = next; send() }
        }
        loading?.resume(returning: item.durationUs)
        loading = nil
    }

    private func fail(_ error: NSError?) {
        let error = error ?? NSError(domain: AVFoundationErrorDomain, code: -1)
        failure = error
        state = .idle
        loading?.resume(throwing: PigeonError(code: String(error.code), message: error.localizedDescription,
                                             details: ["index": index]))
        loading = nil
        cancelSeek()
        playing = false
        player.pause()
        finishPlay()
        send()
        bind(nil)
        player.removeAllItems()
    }

    func play() async throws {
        try ensureOpen()
        guard !playing else { return }
        playing = true
        if seekTarget == nil { player.rate = speed }
        send()
        if state != .completed {
            await withCheckedContinuation { playback = $0 }
        }
    }

    private func finishPlay() {
        playback?.resume()
        playback = nil
    }

    func pause() {
        guard playing else { return }
        playing = false
        player.pause()
        finishPlay()
        send()
    }

    func seek(index requested: Int64?, positionUs: Int64?) async throws {
        try ensureOpen()
        guard state != .idle, !tracks.isEmpty else { return }
        advanced()
        let destination = requested.map(Int.init) ?? index
        guard tracks.indices.contains(destination) else { throw invalidSource("Invalid seek index") }
        cancelSeek()
        if playing { player.pause() }
        let switched = destination != index || player.currentItem == nil
        if switched {
            index = destination
            reconcile()
            // A preloaded occurrence normally already sits at the requested
            // start. Seeking it again while the queue switches items can defer
            // completion until the following track on AVFoundation.
            if let item = current, let positionUs, positionUs >= 0,
               abs(item.positionUs - positionUs) <= 100_000 {
                state = item.status == .readyToPlay ? .ready : .buffering
                if playing { player.rate = speed }
                send()
                return
            }
        }
        state = .buffering
        seekTarget = positionUs.map(CMTime.init(microseconds:)) ?? .positiveInfinity
        send()
        await withCheckedContinuation { continuation in
            seeking = continuation
            refresh()
        }
    }

    private func beginSeek(_ item: IndexedPlayerItem, target: CMTime) {
        let serial = seekSerial
        seekInFlight = true
        let absolute = target.isPositiveInfinity ? item.seekableTimeRanges.last?.timeRangeValue.end ?? item.duration
                                                 : item.origin + target
        player.seek(to: absolute.isValid ? absolute : .positiveInfinity, toleranceBefore: .zero, toleranceAfter: .zero) {
            [weak self, weak item] _ in
            DispatchQueue.main.async {
                guard let self, serial == self.seekSerial, self.current === item else { return }
                self.seekTarget = nil
                self.seekInFlight = false
                if self.playing { self.player.rate = self.speed }
                self.seeking?.resume()
                self.seeking = nil
                self.refresh()
                self.send()
            }
        }
    }

    private func send() {
        guard !closed else { return }
        let event = PlaybackEvent(state: state, timeMs: Int64(Date().timeIntervalSince1970 * 1000),
                                  positionUs: seekTarget?.microseconds ?? current?.positionUs ?? 0,
                                  bufferedUs: current?.bufferedUs ?? 0,
                                  durationUs: current?.durationUs ?? (tracks.isEmpty && state == .ready ? 0 : nil),
                                  index: Int64(index), icyTitle: icyTitle, icyUrl: icyUrl,
                                  errorCode: failure.map { Int64($0.code) }, errorMessage: failure?.localizedDescription)
        // A delayed buffering event must never overtake completion or a new load.
        let previous = eventDelivery
        eventDelivery = Task { @MainActor [weak self] in
            await previous?.value
            guard let self, !self.closed else { return }
            try? await self.events.playbackChanged(event: event)
        }
    }

    func setVolume(volume: Double) { player.volume = Float(volume) }
    func setSpeed(speed: Double) {
        self.speed = Float(speed)
        if playing && state != .completed && seekTarget == nil { player.rate = self.speed }
        send()
    }
    func setWaits(enabled: Bool) { player.automaticallyWaitsToMinimizeStalling = enabled }
    func setExternalPlayback(enabled: Bool) { player.allowsExternalPlayback = enabled }
    func setPeakBitRate(bitRate: Double) {
        control.peakBitRate = bitRate
        player.items().forEach { $0.preferredPeakBitRate = bitRate }
    }
    func setNetworkWhilePaused(enabled: Bool) {
        control.networkWhilePaused = enabled
        player.items().forEach { $0.canUseNetworkResourcesForLiveStreamingWhilePaused = enabled }
    }
    func setRepeat(mode: RepeatMode) {
        advanced()
        repeatMode = mode
        reconcile()
    }
    func setShuffle(enabled: Bool) {
        advanced()
        shuffle = enabled
        updateOrder()
        reconcile()
    }
    func setShuffleOrder(source: SourceMessage) throws { replace(try root?.reordering(source)) }
    func insert(id: String, index: Int64, children: [SourceMessage], order: [Int64]) throws {
        replace(try root?.editing(id: id, edit: .insert(Int(index), children), order: order))
    }
    func remove(id: String, start: Int64, end: Int64, order: [Int64]) throws {
        replace(try root?.editing(id: id, edit: .remove(Int(start), Int(end)), order: order))
    }
    func move(id: String, from: Int64, to: Int64, order: [Int64]) throws {
        replace(try root?.editing(id: id, edit: .move(Int(from), Int(to)), order: order))
    }

    func close() {
        closed = true
        eventDelivery?.cancel()
        eventDelivery = nil
        cancelSeek()
        cancelLoad()
        finishPlay()
        player.pause()
        playerObservers.removeAll()
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        bind(nil)
        player.removeAllItems()
    }
}
