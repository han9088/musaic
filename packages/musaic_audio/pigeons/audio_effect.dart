import 'package:pigeon/pigeon.dart';

// Run `dart run pigeon --input audio_effect.dart` from this directory.
@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'musaic_audio',
    dartOut:
        '../packages/musaic_audio_platform_interface/lib/src/audio_effect_messages.g.dart',
    javaOut:
        '../packages/musaic_audio_android/android/src/main/java/com/deskbtm/musaic/audio/android/AudioEffectMessages.java',
    javaOptions: JavaOptions(package: 'com.deskbtm.musaic.audio.android'),
    objcHeaderOut:
        '../packages/musaic_audio/darwin/musaic_audio/Sources/musaic_audio/AudioEffectMessages.g.h',
    objcSourceOut:
        '../packages/musaic_audio/darwin/musaic_audio/Sources/musaic_audio/AudioEffectMessages.g.m',
    objcOptions: ObjcOptions(prefix: 'MSA'),
    swiftOut:
        '../packages/musaic_audio_darwin/darwin/musaic_audio_darwin/Sources/musaic_audio_darwin/AudioEffectMessages.g.swift',
    swiftOptions: SwiftOptions(includeErrorClass: false),
    gobjectHeaderOut: '../packages/musaic_audio_linux/linux/audio_effect_messages.g.h',
    gobjectSourceOut: '../packages/musaic_audio_linux/linux/audio_effect_messages.g.cc',
    gobjectOptions: GObjectOptions(
      module: 'Mse',
      headerIncludePath: 'audio_effect_messages.g.h',
    ),
    cppHeaderOut:
        '../packages/musaic_audio_windows/windows/audio_effect_messages.g.h',
    cppSourceOut:
        '../packages/musaic_audio_windows/windows/audio_effect_messages.g.cpp',
    cppOptions: CppOptions(namespace: 'musaic_audio'),
  ),
)
enum EffectStart { accepted, dropped, needsLoad }

@HostApi()
abstract class AudioEffectHostApi {
  @async
  void load(String id, String asset, int maxVoices, Uint8List? encoded);
  @async
  EffectStart trigger(String id, double volume);
  @async
  void stop(String id);
  @async
  void dispose(String id);
}
