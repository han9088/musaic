# musaic_audio_android

Musaic's Android implementation of `musaic_audio`. The public Dart player API uses
a Java Media3 ExoPlayer for each player instance. Pigeon carries playback commands,
state, ICY metadata, errors, audio session effects and cache operations. Bundled
short effects use Android SoundPool through the shared effect contract.

Musaic selects this implementation with a direct dependency on this package.
Flutter registers [MusaicAudioAndroid](lib/musaic_audio_android.dart) as its Dart entry point.
The original Android backend remains in the sibling `musaic_audio/android` directory.

## Generate the bindings

From `packages/musaic_audio/pigeons`, run:

```sh
dart run pigeon --input android_player.dart
dart run pigeon --input audio_effect.dart
```

## Run on a physical phone

From the Musaic app root, with Flutter, adb, Python 3 and ffmpeg on PATH:

```sh
python3 scripts/test_android_audio.py -d <adb-device-serial>
```

The suite installs Musaic with its performance-test application ID. It serves
MP3, ICY, HLS and DASH fixtures over an adb reverse connection, and uses the
app's configured Audius source for a separate live gapless transition. Cache
clearing in the suite applies to the test installation.

With scrcpy installed and an Android 13+ phone, add `--capture-gapless` to
measure the track boundary in the phone's digital playback output. The suite
queues two 48 kHz PCM tones, identifies both frequencies in the recording and
checks for a near-silent interval of 1 ms or longer where they meet. The Audius
test independently checks the app's playback clock and buffering on live streams.
