import 'package:flutter/foundation.dart';
import 'package:musaic_audio/musaic_audio.dart';
import 'package:musaic_audio_android/musaic_audio_android.dart';

Future<void> clearMusaicAudioCaches() async {
  await Future.wait([
    AudioPlayer.clearAssetCache(),
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
      MusaicAudioAndroid.clearStreamCache(),
  ]);
}
