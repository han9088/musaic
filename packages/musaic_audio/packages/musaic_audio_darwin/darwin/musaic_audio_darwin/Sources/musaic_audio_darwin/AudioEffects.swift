import AVFoundation
#if os(iOS)
import Flutter
#else
import FlutterMacOS
#endif

/// A handle owns its engine and voices so stopping the shutter cannot stop a wheel tick.
@MainActor
private final class Sample {
    let engine = AVAudioEngine()
    let buffer: AVAudioPCMBuffer
    let voices: [AVAudioPlayerNode]
    var next = 0
    var idle: DispatchWorkItem?

    init(buffer: AVAudioPCMBuffer, count: Int) {
        self.buffer = buffer
        voices = (0..<count).map { _ in AVAudioPlayerNode() }
        for voice in voices {
            engine.attach(voice)
            engine.connect(voice, to: engine.mainMixerNode, format: buffer.format)
        }
        engine.prepare()
    }

    func trigger(_ volume: Double) -> EffectStart {
        if !engine.isRunning {
            for voice in voices { voice.stop() }
            do { try engine.start() } catch { return .dropped }
        }
        let voice = voices[next]
        next = (next + 1) % voices.count
        voice.stop()
        voice.volume = Float(volume)
        voice.scheduleBuffer(buffer)
        voice.play()
        idle?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.stop() }
        idle = work
        let duration = Double(buffer.frameLength) / buffer.format.sampleRate
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.5, duration + 0.05), execute: work)
        return .accepted
    }

    func stop() {
        idle?.cancel()
        idle = nil
        for voice in voices { voice.stop() }
        engine.pause()
    }
}

@MainActor
final class AudioEffects: AudioEffectHostApi {
    private weak var registrar: FlutterPluginRegistrar?
    private let decoder = DispatchQueue(label: "com.deskbtm.musaic.audio.effect.decode.swift")
    private var samples: [String: Sample] = [:]
    private var loading: [String: UUID] = [:]

    init(registrar: FlutterPluginRegistrar) { self.registrar = registrar }

    func load(id: String, asset: String, maxVoices: Int64, encoded: FlutterStandardTypedData?) async throws {
        if samples[id] != nil { return }
        guard (1...32).contains(maxVoices), let key = registrar?.lookupKey(forAsset: asset) else {
            throw PigeonError(code: "audio-effect", message: "Invalid sample or voice count", details: nil)
        }
        #if os(macOS)
        let url = Bundle.main.bundleURL.appendingPathComponent(key)
        #else
        guard let url = Bundle.main.url(forResource: key, withExtension: nil) else {
            throw PigeonError(code: "audio-effect", message: "Audio asset not found", details: asset)
        }
        #endif
        let token = UUID()
        loading[id] = token
        defer { if loading[id] == token { loading[id] = nil } }
        let buffer: AVAudioPCMBuffer = try await withCheckedThrowingContinuation { continuation in
            decoder.async {
                do {
                    let file = try AVAudioFile(forReading: url)
                    guard file.length > 0, let frames = UInt32(exactly: file.length),
                          let pcm = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames) else {
                        throw PigeonError(code: "audio-effect", message: "Invalid audio sample", details: asset)
                    }
                    try file.read(into: pcm)
                    continuation.resume(returning: pcm)
                } catch {
                    continuation.resume(throwing: PigeonError(code: "audio-effect", message: error.localizedDescription, details: asset))
                }
            }
        }
        guard loading[id] == token else {
            throw PigeonError(code: "audio-effect", message: "Load cancelled", details: nil)
        }
        samples[id] = Sample(buffer: buffer, count: Int(maxVoices))
    }

    func trigger(id: String, volume: Double) async throws -> EffectStart {
        samples[id]?.trigger(volume) ?? .needsLoad
    }
    func stop(id: String) async throws { samples[id]?.stop() }
    func dispose(id: String) async throws {
        loading[id] = nil
        samples.removeValue(forKey: id)?.stop()
    }
    func close() {
        loading.removeAll()
        for sample in samples.values { sample.stop() }
        samples.removeAll()
    }
}
