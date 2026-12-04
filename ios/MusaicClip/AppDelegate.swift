import Flutter
import UIKit
import audio_session
import camera_avfoundation
import musaic_audio_darwin
import pulsar_haptics
import shared_preferences_foundation

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  func didInitializeImplicitFlutterEngine(_ bridge: FlutterImplicitEngineBridge) {
    let registry = bridge.pluginRegistry
    AudioSessionPlugin.register(with: registry.registrar(forPlugin: "AudioSessionPlugin")!)
    MusaicAudioDarwinPlugin.register(with: registry.registrar(forPlugin: "MusaicAudioDarwinPlugin")!)
    SharedPreferencesPlugin.register(with: registry.registrar(forPlugin: "SharedPreferencesPlugin")!)
    PulsarPlugin.register(with: registry.registrar(forPlugin: "PulsarPlugin")!)
    CameraPlugin.register(with: registry.registrar(forPlugin: "CameraPlugin")!)
  }
}
