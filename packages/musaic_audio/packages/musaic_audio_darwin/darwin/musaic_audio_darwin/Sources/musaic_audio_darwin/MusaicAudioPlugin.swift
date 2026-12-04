#if os(iOS)
import Flutter
#else
import FlutterMacOS
#endif

@MainActor
public final class MusaicAudioDarwinPlugin: NSObject, FlutterPlugin, @preconcurrency PlayersHost {
    private let messenger: FlutterBinaryMessenger
    private let effects: AudioEffects
    private var players: [String: AudioPlayer] = [:]

    private init(registrar: FlutterPluginRegistrar) {
        #if os(iOS)
        messenger = registrar.messenger()
        #else
        messenger = registrar.messenger
        #endif
        effects = AudioEffects(registrar: registrar)
    }

    public nonisolated static func register(with registrar: FlutterPluginRegistrar) {
        MainActor.assumeIsolated {
            let plugin = MusaicAudioDarwinPlugin(registrar: registrar)
            PlayersHostSetup.setUp(binaryMessenger: plugin.messenger, api: plugin)
            AudioEffectHostApiSetup.setUp(binaryMessenger: plugin.messenger, api: plugin.effects)
            registrar.publish(plugin)
        }
    }

    func create(id: String, control: LoadControl) throws {
        guard players[id] == nil else {
            throw PigeonError(code: "error", message: "Platform player already exists", details: id)
        }
        let events = PlayerEvents(binaryMessenger: messenger, messageChannelSuffix: id)
        let player = AudioPlayer(control: control, events: events)
        players[id] = player
        PlayerHostSetup.setUp(binaryMessenger: messenger, api: player, messageChannelSuffix: id)
    }

    func dispose(id: String) {
        guard let player = players.removeValue(forKey: id) else { return }
        PlayerHostSetup.setUp(binaryMessenger: messenger, api: nil, messageChannelSuffix: id)
        player.close()
    }

    func disposeAll() {
        for id in Array(players.keys) { dispose(id: id) }
    }

    public nonisolated func detachFromEngine(for registrar: FlutterPluginRegistrar) {
        MainActor.assumeIsolated {
            disposeAll()
            effects.close()
            PlayersHostSetup.setUp(binaryMessenger: messenger, api: nil)
            AudioEffectHostApiSetup.setUp(binaryMessenger: messenger, api: nil)
        }
    }
}
