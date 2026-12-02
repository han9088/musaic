import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kProfileMode, kReleaseMode;
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/storage/settings/usage_guide_preference.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'audius/audius_benchmark.dart';
import 'audius/audius_fixture.dart';
import 'canvas/canvas_benchmark.dart';
import 'coverflow/coverflow_benchmark.dart';
import 'home/home_benchmark.dart';

void main() => registerBenchmarks(
  suite: const String.fromEnvironment('PERF_SUITE', defaultValue: 'all'),
);

void registerBenchmarks({required String suite}) {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized()
    ..framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  late final AudiusFixtureClient fixtureClient;
  if (suite == 'audius' || suite == 'all') {
    setUpAll(() {
      fixtureClient = AudiusFixtureClient()..installForArtwork();
    });
    tearDownAll(() => fixtureClient.close());
  }
  const includeLive = bool.fromEnvironment('PERF_INCLUDE_LIVE_AUDIUS');
  final suites =
      <String, Future<void> Function(WidgetTester, Map<String, Object>)>{
        'canvas': runCanvas,
        'coverflow': runCoverFlow,
        'home': runHome,
        'audius': (tester, output) => runAudius(tester, output, fixtureClient),
        if (suite == 'audiusLive' || includeLive) 'audiusLive': runLiveAudius,
      };
  if (suite != 'all' && !suites.containsKey(suite)) {
    throw ArgumentError.value(
      suite,
      'PERF_SUITE',
      'Use all, canvas, coverflow, home, audius or audiusLive',
    );
  }
  final results = <String, Object>{};
  for (final entry in suites.entries) {
    if (suite != 'all' && suite != entry.key) continue;
    testWidgets('frame timings for ${entry.key}', (tester) async {
      final view = tester.view;
      binding.reportData = {
        'suite': suite,
        'platform': defaultTargetPlatform.name,
        'buildMode': kProfileMode
            ? 'profile'
            : kReleaseMode
            ? 'release'
            : 'debug',
        'physicalWidth': view.physicalSize.width,
        'physicalHeight': view.physicalSize.height,
        'devicePixelRatio': view.devicePixelRatio,
        'semanticsEnabled': SemanticsBinding.instance.semanticsEnabled,
        'suites': results,
      };
      final preferences = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      final awake = await WakelockPlus.enabled;
      try {
        await WakelockPlus.enable();
        for (final intro in UsageGuideIntro.values) {
          await UsageGuidePreference.markIntroSeen(intro);
        }
        final samples = <String, Object>{};
        results[entry.key] = samples;
        await entry.value(tester, samples);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        SharedPreferencesAsyncPlatform.instance = preferences;
        if (!awake) await WakelockPlus.disable();
      }
    }, timeout: const Timeout(Duration(minutes: 8)));
  }
}
