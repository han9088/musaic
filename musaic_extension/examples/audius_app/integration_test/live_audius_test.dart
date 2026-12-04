import 'package:audius_example/features/audius/audius_controller.dart';
import 'package:audius_example/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'signed Audius extension searches, plays, pauses and revokes on device',
    (tester) async {
      final model = AudiusController();
      Future<void> until(bool Function() ready) async {
        final end = DateTime.now().add(const Duration(seconds: 110));
        while (!ready() && DateTime.now().isBefore(end)) {
          await tester.pump(const Duration(milliseconds: 150));
          if (model.error.isNotEmpty) fail(model.error);
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        await tester.pump();
        expect(ready(), isTrue, reason: 'Timed out waiting for Audius');
      }

      Future<void> tap(String key) async {
        final found = find.byKey(Key(key));
        await until(() => found.evaluate().isNotEmpty);
        await tester.ensureVisible(found);
        await tester.tap(found);
        await tester.pump(const Duration(milliseconds: 400));
      }

      try {
        final startup = Stopwatch()..start();
        await tester.pumpWidget(AudiusApp(controller: model));
        await until(() => model.config != null && !model.loadingExtension);
        debugPrint('Audius startupMs=${startup.elapsedMilliseconds}');
        expect(model.catalogGranted, isFalse);
        await tap('grant');
        await tap('rule-0');
        await tap('apply');
        await until(() => model.tracks.isNotEmpty && !model.loadingPage);
        expect(model.mediaGranted, isFalse);
        final before = model.tracks.length;
        await tester.scrollUntilVisible(
          find.byKey(const Key('more')),
          300,
          scrollable: find.byType(Scrollable).last,
        );
        await tap('more');
        await until(() => model.tracks.length > before);
        await tester.enterText(find.byKey(const Key('query')), 'disclosure');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await until(
          () =>
              model.query == 'disclosure' &&
              model.tracks.isNotEmpty &&
              !model.loadingPage,
        );
        final index = model.tracks.indexWhere(
          (t) =>
              t.extra['playable'] == true &&
              (t.extra['durationSeconds'] as int? ?? 10000) < 500,
        );
        expect(index, greaterThanOrEqualTo(0));
        await tap('track-$index');
        await tap('rule-1');
        await tap('rule-2');
        final playback = Stopwatch()..start();
        await tap('apply');
        await until(
          () =>
              model.player.playing &&
              model.player.position.inMilliseconds >= 800,
        );
        final pos = model.player.position;
        debugPrint(
          'Audius startMs=${playback.elapsedMilliseconds}, bytes=${model.downloadedAudioBytes}/${model.audioContentLength}, decoded ${model.current!.ref.id}: ${model.current!.title}, duration=${model.player.duration}, position=$pos',
        );
        await tap('toggle-play');
        await until(() => !model.player.playing);
        final paused = model.player.position;
        await Future<void>.delayed(const Duration(milliseconds: 500));
        expect(
          (model.player.position - paused).abs(),
          lessThan(const Duration(milliseconds: 200)),
        );
        await tap('toggle-play');
        await until(
          () =>
              model.player.position >
              paused + const Duration(milliseconds: 400),
        );
        await tester.tapAt(tester.getCenter(find.byType(Slider)));
        await tester.pump();
        await until(() => model.player.position > model.player.duration! ~/ 3);
        await tap('permissions');
        await tap('rule-2');
        await tap('apply');
        await until(() => model.current == null && !model.player.playing);
        expect(model.catalogGranted, isTrue);
        expect(model.mediaGranted, isFalse);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await model.shutdown();
        model.dispose();
      }
    },
    timeout: const Timeout(Duration(minutes: 7)),
  );
}
