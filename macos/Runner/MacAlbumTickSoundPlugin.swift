import AVFoundation
import FlutterMacOS

final class MacAlbumTickSoundPlugin: NSObject, FlutterPlugin {
  private let assetURL: URL
  private var players: [Int: MacAlbumTickPlayer] = [:]
  private var nextID = 0

  private init(assetURL: URL) {
    self.assetURL = assetURL
  }

  static func register(with registrar: FlutterPluginRegistrar) {
    let key = registrar.lookupKey(forAsset: "assets/sounds/ios_wheel_tick.m4a")
    let plugin = MacAlbumTickSoundPlugin(assetURL: Bundle.main.bundleURL.appendingPathComponent(key))
    let channel = FlutterMethodChannel(
      name: "com.deskbtm.musaic.album_tick_sound", binaryMessenger: registrar.messenger)
    registrar.addMethodCallDelegate(plugin, channel: channel)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "prepare":
      do {
        let player = try MacAlbumTickPlayer(assetURL: assetURL)
        nextID += 1
        players[nextID] = player
        result(nextID)
      } catch {
        result(FlutterError(code: "TICK_PREPARE_FAILED", message: error.localizedDescription, details: nil))
      }
    case "play":
      guard let arguments = call.arguments as? [String: Any],
            let id = arguments["id"] as? Int, let player = players[id],
            let volume = arguments["volume"] as? Double, volume.isFinite else {
        result(FlutterError(code: "TICK_INVALID_REQUEST", message: "Invalid album tick request", details: nil))
        return
      }
      do {
        try player.play(volume: Float(min(max(volume, 0), 1)))
        result(true)
      } catch {
        result(FlutterError(code: "TICK_PLAY_FAILED", message: error.localizedDescription, details: nil))
      }
    case "stop", "dispose":
      if let id = call.arguments as? Int {
        let player = call.method == "dispose" ? players.removeValue(forKey: id) : players[id]
        player?.stop()
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }
}

private final class MacAlbumTickPlayer {
  private let engine = AVAudioEngine()
  private let voices = (0..<3).map { _ in AVAudioPlayerNode() }
  private let sample: AVAudioPCMBuffer
  private var nextVoice = 0
  private var idleTimer: Timer?

  init(assetURL: URL) throws {
    let file = try AVAudioFile(forReading: assetURL)
    guard let buffer = AVAudioPCMBuffer(
      pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
      throw CocoaError(.fileReadCorruptFile)
    }
    try file.read(into: buffer)
    sample = buffer
    for voice in voices {
      engine.attach(voice)
      engine.connect(voice, to: engine.mainMixerNode, format: sample.format)
    }
    engine.prepare()
  }

  func play(volume: Float) throws {
    if !engine.isRunning {
      voices.forEach { $0.stop() }
      try engine.start()
    }
    // Separate voices let the 65 ms sample overlap the next tick at the 40 ms input cadence.
    let voice = voices[nextVoice]
    nextVoice = (nextVoice + 1) % voices.count
    // Reset this voice's timeline before scheduling the new tick.
    voice.stop()
    voice.volume = volume
    voice.scheduleBuffer(sample, at: nil)
    voice.play()

    if let idleTimer {
      idleTimer.fireDate = Date(timeIntervalSinceNow: 0.5)
    } else {
      idleTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
        self?.stop()
      }
    }
  }

  func stop() {
    idleTimer?.invalidate()
    idleTimer = nil
    voices.forEach { $0.stop() }
    engine.pause()
  }
}
