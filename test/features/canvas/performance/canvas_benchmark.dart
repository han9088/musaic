// Device benchmark. Run in profile mode with the driver in this directory.
import 'dart:async';
import 'dart:developer' show Timeline;
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/features/canvas/album_canvas_viewport.dart';
import 'package:musaic/features/canvas/canvas_drift.dart';
import 'package:musaic/features/canvas/canvas_interaction_state.dart';
import 'package:musaic/features/canvas/home_album_layout_state.dart';
import 'package:musaic/features/music/playback/album_playback.dart';
import 'package:musaic/ui/transitions/source_tile_motion.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

enum _Sample {
  cached,
  localMissing,
  mediaStore,
  onlineSlow,
  onlineRetry,
  corruptFile,
  onlineMissing,
  mixed,
}

const _asset = 'assets/albums/02_rooms_without_echo.jpg';
const _channel = MethodChannel('com.deskbtm.muasic.query');

class _ArtworkFixtures {
  _ArtworkFixtures(this.server, this.bytes);
  final HttpServer server;
  final Uint8List bytes;
  final requests = <String, int>{};
  final nativeReads = <int, int>{};
  _Sample? active;
  Completer<void> _finished = Completer();
  void finishSample() {
    active = null;
    _finished.complete();
    _finished = Completer();
  }

  static Future<_ArtworkFixtures> start() async {
    final data = await rootBundle.load(_asset);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fixtures = _ArtworkFixtures(
      server,
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
    server.listen(fixtures.serve);
    return fixtures;
  }

  Future<void> serve(HttpRequest request) async {
    final path = request.uri.pathSegments;
    final id = int.parse(path.last);
    final sample = _Sample.values.byName(path.first);
    final attempt = requests.update(
      request.uri.path,
      (n) => n + 1,
      ifAbsent: () => 1,
    );
    final response = request.response;
    try {
      if (active == sample &&
          (sample == _Sample.mixed || sample == _Sample.onlineSlow)) {
        await Future.any([
          Future<void>.delayed(Duration(milliseconds: id.isEven ? 600 : 6000)),
          _finished.future,
        ]);
      }
      if (active != sample) {
        response.statusCode = HttpStatus.gone;
      } else if (sample == _Sample.onlineMissing ||
          (sample == _Sample.onlineRetry && attempt == 1) ||
          (sample == _Sample.mixed && id % 3 != 0)) {
        response.statusCode = HttpStatus.serviceUnavailable;
      } else {
        response.headers.contentType = ContentType('image', 'jpeg');
        response.add(
          sample == _Sample.corruptFile && attempt == 1 ? [1, 2, 3] : bytes,
        );
      }
      await response.close();
    } on IOException {
      // A sample can end before a delayed transfer finishes.
    }
  }

  Future<Uint8List?> readLocal(MethodCall call) async {
    if (call.method != 'queryArtwork') throw MissingPluginException();
    final id = call.arguments['id'] as int;
    final attempt = nativeReads.update(id, (n) => n + 1, ifAbsent: () => 1);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    if (id % 3 == 0 || (id % 3 == 1 && attempt == 1)) return null;
    return bytes;
  }

  List<Map<String, dynamic>> albums(_Sample sample) {
    // One cover repeats across many cells in the recovery cases. The other
    // catalogs exceed the small-atlas limit and exercise the widget grid.
    final count = switch (sample) {
      _Sample.cached => 1,
      _Sample.onlineRetry || _Sample.corruptFile => 1,
      _ => 64,
    };
    return List.generate(
      count,
      (id) => {
        'id': '${sample.name}-$id',
        'title': 'Album $id',
        'asset': switch (sample) {
          _Sample.cached => _asset,
          _Sample.localMissing => 'local:$id',
          _Sample.mediaStore => 'media-store:$id?modified=1',
          _ => 'http://127.0.0.1:${server.port}/${sample.name}/$id',
        },
      },
    );
  }
}

Future<void> _frames(int count, void Function(int) update) {
  final done = Completer<void>();
  var index = 0;
  late final Ticker ticker;
  ticker = Ticker((_) {
    update(index++);
    if (index == count) {
      ticker.dispose();
      done.complete();
    }
  })..start();
  return done.future;
}

Map<String, Object> _summary(List<ui.FrameTiming> frames, double hz) {
  expect(frames, isNotEmpty, reason: 'Use a physical device in profile mode');
  final build = frames.map((f) => f.buildDuration.inMicroseconds).toList()
    ..sort();
  final raster = frames.map((f) => f.rasterDuration.inMicroseconds).toList()
    ..sort();
  final vsync =
      frames
          .map((f) => f.timestampInMicroseconds(ui.FramePhase.vsyncStart))
          .toList()
        ..sort();
  final budget = 1000000 / hz;
  Map<String, int> quantiles(List<int> values) => {
    for (final p in [50, 95, 99])
      'p$p': values[((values.length - 1) * p / 100).round()],
  };
  return {
    'frames': frames.length,
    'refreshHz': hz,
    'budgetUs': budget.round(),
    'uiUs': quantiles(build),
    'rasterUs': quantiles(raster),
    'overBudgetFrames': frames
        .where(
          (f) =>
              math.max(
                f.buildDuration.inMicroseconds,
                f.rasterDuration.inMicroseconds,
              ) >
              budget,
        )
        .length,
    'vsyncGapsOver1_5Budgets': [
      for (var i = 1; i < vsync.length; i++)
        if (vsync[i] - vsync[i - 1] > budget * 1.5) i,
    ].length,
  };
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized()
    ..framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  testWidgets('canvas zoom, pan and cover recovery across music sources', (
    tester,
  ) async {
    final fixtures = await _ArtworkFixtures.start();
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, fixtures.readLocal);
    final awake = await WakelockPlus.enabled;
    await WakelockPlus.enable();
    addTearDown(() async {
      messenger.setMockMethodCallHandler(_channel, null);
      fixtures.finishSample();
      await fixtures.server.close(force: true);
      if (!awake) await WakelockPlus.disable();
    });
    final output = <String, Object>{};
    binding.reportData = {
      'samples': output,
      'semanticsEnabled': SemanticsBinding.instance.semanticsEnabled,
    };
    for (final sample in _Sample.values) {
      fixtures.active = sample;
      final albums = fixtures.albums(sample);
      final transform = TransformationController();
      final interaction = CanvasInteractionState(CanvasDrift());
      final playback = AlbumPlayback();
      final layout = HomeAlbumLayoutState();
      final seen = <String>{};
      final timings = <ui.FrameTiming>[];
      void collect(List<ui.FrameTiming> batch) => timings.addAll(batch);
      SchedulerBinding.instance.addTimingsCallback(collect);
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: AlbumCanvasViewport(
              key: ValueKey(sample),
              albums: albums,
              layout: layout,
              transform: transform,
              interaction: interaction,
              playback: playback,
              xerox: false,
              interactionBlocked: false,
              onViewportSizeChanged: (_) {},
              onTileSelected: (_, _) {},
              animateSourceTile: (_, _, child) => SourceTileMotion.wrap(
                timeline: const AlwaysStoppedAnimation(0),
                frame: null,
                child: child,
              ),
              onArtworkAccent: (album, _) => seen.add(album['id'] as String),
            ),
          ),
        );
        final canvas = find.byType(AlbumCanvasViewport);
        final hz = View.of(tester.element(canvas)).display.refreshRate;
        if (sample == _Sample.cached) {
          await precacheImage(const AssetImage(_asset), tester.element(canvas));
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        final spans = <String, (int, int)>{};
        Future<void> measure(String name, Future<void> Function() run) async {
          final start = Timeline.now;
          await run();
          spans[name] = (start, Timeline.now);
        }

        await measure(
          'zoomOut',
          () => _frames(30, (i) {
            final scale = 1 - .6 * i / 29;
            transform.value = Matrix4.diagonal3Values(scale, scale, scale);
          }),
        );
        await measure(
          'panAtMinimum',
          () => _frames(300, (i) {
            final f = i + 30;
            transform.value = Matrix4.diagonal3Values(.4, .4, .4)
              ..setEntry(0, 3, -f * 8.2)
              ..setEntry(1, 3, -f * 4.1 + math.sin(f * .018) * 140);
          }),
        );
        // Exercise the same recognizers as touch input, in addition to the
        // deterministic camera trace used for frame-to-frame comparisons.
        final center = tester.getCenter(canvas);
        await measure('pinchAndDrag', () async {
          final first = await tester.startGesture(center - const Offset(38, 0));
          final second = await tester.startGesture(
            center + const Offset(38, 0),
          );
          for (var i = 1; i <= 32; i++) {
            final spread = 38.0 + i * 1.5;
            await first.moveTo(center - Offset(spread, 0));
            await second.moveTo(center + Offset(spread, 0));
            await SchedulerBinding.instance.endOfFrame;
          }
          expect(transform.value.getMaxScaleOnAxis(), greaterThan(.4));
          await first.up();
          await second.up();
          final drag = await tester.startGesture(center);
          final startX = transform.value.entry(0, 3);
          for (var i = 1; i <= 32; i++) {
            await drag.moveTo(center + Offset(-i * 2.5, i * 1.2));
            await SchedulerBinding.instance.endOfFrame;
          }
          await drag.up();
          expect(transform.value.entry(0, 3), isNot(startX));
        });
        if (sample == _Sample.onlineRetry || sample == _Sample.corruptFile) {
          final deadline = Stopwatch()..start();
          while (seen.isEmpty &&
              deadline.elapsed < const Duration(seconds: 20)) {
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(
            seen,
            isNotEmpty,
            reason: 'The mounted cover must recover without switching sources',
          );
          expect(
            fixtures.requests['/${sample.name}/0'],
            greaterThanOrEqualTo(2),
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 1100));
        final result = <String, Object>{
          for (final entry in spans.entries)
            entry.key: _summary(
              timings.where((f) {
                final t = f.timestampInMicroseconds(ui.FramePhase.vsyncStart);
                return t >= entry.value.$1 && t <= entry.value.$2;
              }).toList(),
              hz,
            ),
          'decodedAlbumAccents': seen.length,
          'httpAttempts': fixtures.requests.entries
              .where((e) => e.key.startsWith('/${sample.name}/'))
              .fold<int>(0, (n, e) => n + e.value),
          if (sample == _Sample.mediaStore)
            'nativeArtworkReads': fixtures.nativeReads.values.fold<int>(
              0,
              (a, b) => a + b,
            ),
        };
        if (sample == _Sample.mediaStore) {
          expect(fixtures.nativeReads, isNotEmpty);
        }
        if (sample == _Sample.onlineSlow ||
            sample == _Sample.mixed ||
            sample == _Sample.onlineMissing) {
          expect(result['httpAttempts'], greaterThan(0));
        }
        output[sample.name] = result;
        debugPrint('CANVAS_PERF ${sample.name} $result', wrapWidth: 1600);
      } finally {
        fixtures.finishSample();
        SchedulerBinding.instance.removeTimingsCallback(collect);
        await tester.pumpWidget(const SizedBox.shrink());
        transform.dispose();
        interaction.dispose();
        playback.dispose();
      }
    }
  }, timeout: const Timeout(Duration(minutes: 8)));
}
