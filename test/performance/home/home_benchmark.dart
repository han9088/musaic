import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/app/bottom_sheet_host.dart';
import 'package:musaic/features/canvas/album_canvas_viewport.dart';
import 'package:musaic/features/coverflow/album_coverflow.dart';
import 'package:musaic/features/layout/album_layout_transition.dart';
import 'package:musaic/features/music/playback/now_playing_capsule.dart';
import 'package:musaic/pages/home/home_page.dart';
import 'package:musaic/services/mock_album_cache.dart';
import 'package:musaic/ui/bottom_sheet/bottom_sheet.dart';

import '../frame_sample.dart';
import '../interaction.dart';

Future<void> runHome(WidgetTester tester, Map<String, Object> output) async {
  await tester.pumpWidget(
    benchmarkApp(
      AppBottomSheetHost(child: HomePage(albumCache: MockAlbumCache())),
    ),
  );
  final home = tester.element(find.byType(HomePage));
  final hz = View.of(home).display.refreshRate;
  final canvas = find.byType(AlbumCanvasViewport);
  await waitForState(
    'portrait home canvas',
    () => canvas.evaluate().isNotEmpty,
  );
  for (final scale in [1.0, AlbumCanvasViewport.minScale]) {
    final transform = tester.widget<AlbumCanvasViewport>(canvas).transform;
    transform.value = Matrix4.diagonal3Values(scale, scale, scale);
    await tester.pump();
    final frames = FrameSample(hz);
    try {
      for (var repeat = 0; repeat < 4; repeat++) {
        await measureLayoutSwitch(tester, frames, toCoverFlow: true);
        await measureLayoutSwitch(tester, frames, toCoverFlow: false);
      }
      output[scale == 1 ? 'layoutDefault' : 'layoutMinimum'] = await frames
          .results();
    } finally {
      frames.dispose();
    }
  }
  final transform = tester.widget<AlbumCanvasViewport>(canvas).transform;
  const scale = AlbumCanvasViewport.minScale;
  transform.value = Matrix4.diagonal3Values(scale, scale, scale);
  await tester.pump();
  final panFrames = FrameSample(hz);
  try {
    await measureMinimumZoomPan(tester, panFrames);
    output['minimumZoomPan'] = await panFrames.results();
  } finally {
    panFrames.dispose();
  }
  final sheet = DeskBottomSheet.of(home);
  final capsule = find.byType(NowPlayingCapsule).hitTestable();
  final settings = find.widgetWithText(ListTile, 'Music');
  await waitForState('playback capsule', () => capsule.evaluate().isNotEmpty);
  final frames = FrameSample(hz);
  try {
    await frames.measure('openSettings', () async {
      final start = tester.getCenter(capsule);
      final finger = await touch(tester, start);
      await moveFinger(finger, start, start - const Offset(0, 150), 28);
      await finger.up(timeStamp: pointerTime);
      await waitForState(
        'settings sheet content',
        () => sheet.isPresented && settings.evaluate().isNotEmpty,
      );
      final content = BottomSheetContent.of(tester.element(settings));
      final expected = MediaQuery.sizeOf(home).height * .62;
      await waitForState(
        'settings sheet at first detent',
        () => (content.animatedPosition.value - expected).abs() < 2,
      );
    });
    await frames.measure('dismissSettings', () async {
      sheet.dismiss();
      await waitForState('dismissed settings sheet', () => !sheet.isPresented);
    });
    output['settingsSheet'] = await frames.results();
  } finally {
    frames.dispose();
  }
}

Future<void> measureLayoutSwitch(
  WidgetTester tester,
  FrameSample frames, {
  required bool toCoverFlow,
}) async {
  final transition = find.byType(AlbumLayoutTransition);
  final button = find.byKey(const ValueKey('layout-switch')).hitTestable();
  final wake = find.byKey(const ValueKey('layout-switch-wake')).hitTestable();
  await waitForState(
    'layout switch',
    () => button.evaluate().isNotEmpty || wake.evaluate().isNotEmpty,
  );
  if (button.evaluate().isEmpty) {
    await tester.tap(wake);
    await waitForState(
      'visible layout switch',
      () => button.evaluate().isNotEmpty,
    );
  }
  final phase = toCoverFlow ? 'toCoverFlow' : 'toCanvas';
  await frames.measure(phase, () async {
    await tester.tap(button);
    await waitForState(
      'animated layout handoff',
      () => transition.evaluate().isNotEmpty,
    );
    final motion = tester.widget<AlbumLayoutTransition>(transition).progress;
    await waitForState(
      phase,
      () => toCoverFlow ? motion.isCompleted : motion.isDismissed,
    );
    final target = find.byType(
      toCoverFlow ? AlbumCoverFlow : AlbumCanvasViewport,
    );
    await waitForState(
      'destination after $phase',
      () => target.evaluate().isNotEmpty,
    );
  });
}

Future<void> measureMinimumZoomPan(
  WidgetTester tester,
  FrameSample frames,
) async {
  final canvas = find.byType(AlbumCanvasViewport);
  final viewport = tester.widget<AlbumCanvasViewport>(canvas);
  final transform = viewport.transform;
  expect(
    transform.value.getColumn(0).length,
    closeTo(AlbumCanvasViewport.minScale, .005),
  );
  final bounds = tester.getRect(canvas);
  final center = bounds.center;
  final distance = Offset(0, bounds.height * .19);
  final finger = await touch(tester, center);
  await frames.measure('reverseDrag', () async {
    final start = transform.value.entry(1, 3);
    await moveFinger(finger, center, center + distance, 24);
    final turn = transform.value.entry(1, 3);
    expect(turn, greaterThan(start));
    await moveFinger(finger, center + distance, center - distance * .6, 22);
    await flingTail(finger, center - distance * .6, center - distance);
    expect(transform.value.entry(1, 3), lessThan(turn));
  });
  await frames.measure('coast', () async {
    final release = transform.value.entry(1, 3);
    await finger.up(timeStamp: pointerTime);
    expect(viewport.interaction.drift.velocity.dy, lessThan(-12));
    await Future<void>.delayed(const Duration(milliseconds: 450));
    expect(transform.value.entry(1, 3), lessThan(release - 6));
  });
}
