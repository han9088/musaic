# musaic_audio_darwin

Swift implementation of the Musaic audio player and sampled sound effects for
iOS 13+ and macOS 10.15+. Musaic and its iOS App Clip use this plugin by default.
The app depends on both `musaic_audio` for its public Dart API and
`musaic_audio_darwin` for its Apple platform implementation.

Playback commands and events use per-player Pigeon channels. The Swift sound
effect host implements the same Pigeon contract as the other native platforms.

## Run Musaic integration tests

From the Musaic repository root, run:

```sh
ruby scripts/test_darwin_audio.rb macos
ruby scripts/test_darwin_audio.rb <ios-simulator-id>
```

The runner stages a separate copy of the Musaic platform project under
`.dart_tool/`, gives the test app a separate bundle identifier, and checks both
the native plugin selection and Dart registration. It uses the project's cached
dependencies, local queue tests, sampled sound tests, and Darwin playback
contract tests.

Pass `--run` to launch the full Musaic UI with the same Swift backend and test
bundle identifier, for example `ruby scripts/test_darwin_audio.rb --run macos`.
Pass `--audius` to include the live Audius source and measure the transition
between two public tracks in the app's playback timeline.

## Regenerate bindings

From `packages/musaic_audio/pigeons/`:

```sh
dart run pigeon --input darwin_player.dart
dart run pigeon --input audio_effect.dart
```
