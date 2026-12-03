import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:musaic_audio/musaic_audio.dart';

Future<void> clearMusaicAudioCaches() async {
  await Future.wait([
    AudioPlayer.clearAssetCache(),
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
      const MethodChannel('com.deskbtm.musaic.audio.methods')
          .invokeMethod<void>('clearStreamCache'),
  ]);
}
