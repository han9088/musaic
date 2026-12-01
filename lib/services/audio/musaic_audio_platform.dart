import 'package:audioplayers/audioplayers.dart' show AudioCache;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:musaic_audio/musaic_audio.dart';

Future<void> clearMusaicAudioCaches() async {
  await Future.wait([
    AudioCache.instance.clearAll(),
    if (usesMusaicAudio) AudioPlayer.clearAssetCache(),
    if (usesMusaicAudio && defaultTargetPlatform == TargetPlatform.android)
      const MethodChannel('com.deskbtm.musaic.audio.methods')
          .invokeMethod<void>('clearStreamCache'),
  ]);
}

bool get usesMusaicAudio =>
    !kIsWeb &&
    switch (defaultTargetPlatform) {
      TargetPlatform.android ||
      TargetPlatform.iOS ||
      TargetPlatform.macOS => true,
      _ => false,
    };
