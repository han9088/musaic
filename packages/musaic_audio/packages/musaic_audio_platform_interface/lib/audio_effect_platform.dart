import 'src/audio_effect_messages.g.dart';

export 'src/audio_effect_messages.g.dart' show AudioEffectHostApi, EffectStart;

/// Native platforms use Pigeon. The web plugin installs its in-process backend.
class AudioEffectPlatform {
  static AudioEffectHostApi instance = AudioEffectHostApi();
}
