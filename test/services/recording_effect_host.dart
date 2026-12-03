import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musaic_audio_platform_interface/audio_effect_platform.dart';

/// Exercise the generated Dart codec, including enum replies and owner IDs.
class RecordingEffectHost {
  final calls = <String>[];
  final owners = <String>[];
  final assets = <String>[];
  final volumes = <double>[];
  final voiceLimits = <int>[];
  Future<void> Function()? onLoad;
  Future<EffectStart> Function()? onTrigger;

  void install() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final method in ['load', 'trigger', 'stop', 'dispose']) {
      final channel = BasicMessageChannel<Object?>(
        'dev.flutter.pigeon.musaic_audio.AudioEffectHostApi.$method',
        AudioEffectHostApi.pigeonChannelCodec,
      );
      messenger.setMockDecodedMessageHandler<Object?>(channel, (message) async {
        final args = message! as List<Object?>;
        calls.add(method);
        owners.add(args.first! as String);
        switch (method) {
          case 'load':
            assets.add(args[1]! as String);
            voiceLimits.add(args[2]! as int);
            await onLoad?.call();
          case 'trigger':
            volumes.add(args[1]! as double);
            return [await onTrigger?.call() ?? EffectStart.accepted];
        }
        return <Object?>[null];
      });
      addTearDown(
        () => messenger.setMockDecodedMessageHandler<Object?>(channel, null),
      );
    }
  }
}
