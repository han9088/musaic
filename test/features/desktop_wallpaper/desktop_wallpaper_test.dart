import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/app/bottom_sheet_host.dart';
import 'package:musaic/features/canvas/album_canvas_viewport.dart';
import 'package:musaic/features/canvas/album_grid_snapshot.dart';
import 'package:musaic/features/canvas/selected_album.dart';
import 'package:musaic/features/coverflow/album_coverflow.dart';
import 'package:musaic/features/desktop_shortcuts/desktop_shortcuts_settings.dart';
import 'package:musaic/features/desktop_wallpaper/desktop_wallpaper.dart';
import 'package:musaic/features/music/playback/album_playback.dart';
import 'package:musaic/features/music/playback/now_playing_capsule.dart';
import 'package:musaic/features/settings/settings_sheet.dart';
import 'package:musaic/l10n/generated/app_localizations.dart';
import 'package:musaic/pages/home/home_page.dart';
import 'package:musaic/pages/home/home_sheet.dart';
import 'package:musaic/services/mock_album_cache.dart';
import 'package:musaic/ui/dialogs/app_alert_dialog.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class _AlbumCache extends MockAlbumCache {
  @override
  Future<List<Map<String, dynamic>>> load() async => [
    {
      'asset': 'assets/albums/02_rooms_without_echo.jpg',
      'title': 'Album',
      'artist': 'Artist',
    },
  ];
}

void main() {
  testWidgets('Cover Flow plays the keyboard target while it is still moving', (
    tester,
  ) async {
    final keys = StreamController<WallpaperKey>.broadcast(sync: true);
    final playback = AlbumPlayback();
    addTearDown(keys.close);
    addTearDown(playback.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AlbumCoverFlow(
          wallpaperKeys: keys.stream,
          playback: playback,
          albums: const [
            {'asset': 'local:first', 'title': 'First', 'artist': 'A'},
            {'asset': 'local:second', 'title': 'Second', 'artist': 'B'},
            {'asset': 'local:third', 'title': 'Third', 'artist': 'C'},
          ],
        ),
      ),
    );
    keys.add(WallpaperKey.right); // Anchor the visible center.
    keys.add(WallpaperKey.right);
    keys.add(WallpaperKey.right);
    keys.add(WallpaperKey.play);
    expect(playback.title, 'Third');
    keys.add(WallpaperKey.play);
    expect(playback.playing, isFalse);
    keys.add(WallpaperKey.down);
    keys.add(WallpaperKey.play);
    expect(playback.title, 'First');
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'wallpaper mode closes keyboard settings, keeps the canvas, and restores controls',
    (tester) async {
      final preferences = SharedPreferencesAsyncPlatform.instance;
      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();
      addTearDown(() => SharedPreferencesAsyncPlatform.instance = preferences);
      const channel = MethodChannel('com.deskbtm.musaic/desktop_wallpaper');
      final messenger = tester.binding.defaultBinaryMessenger;
      var settingsOpens = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'openInputMonitoringSettings') {
          settingsOpens++;
          return true;
        }
        expect(
          call.method,
          anyOf('setCloseToBackground', 'setWallpaperControls'),
        );
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final reducedMotion = ValueNotifier(true);
      addTearDown(reducedMotion.dispose);
      Future<Object?> platformCall(
        String method, [
        Object? argument,
        String? noticeAction,
      ]) async {
        Object? response;
        final handled = messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(MethodCall(method, argument)),
          (data) => response = channel.codec.decodeEnvelope(data!),
        );
        if (noticeAction != null) {
          await tester.pumpAndSettle();
          expect(find.byType(AppAlertDialog), findsOneWidget);
          expect(
            tester.widget<HomeSheet>(find.byType(HomeSheet)).enabled,
            isTrue,
          );
          await tester.tap(find.text(noticeAction));
        }
        if (reducedMotion.value) {
          await tester.pumpAndSettle();
        } else {
          await tester.pump();
        }
        await handled;
        return response;
      }

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => ValueListenableBuilder(
            valueListenable: reducedMotion,
            child: child,
            builder: (context, reduced, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
              child: child!,
            ),
          ),
          home: AppBottomSheetHost(child: HomePage(albumCache: _AlbumCache())),
        ),
      );
      await tester.pump();
      final canvas = find.byType(AlbumCanvasViewport);
      final canvasState = tester.state(canvas);

      if (defaultTargetPlatform == TargetPlatform.macOS) {
        expect(await platformCall('prepare', true, '打开输入监控设置'), isFalse);
        expect(settingsOpens, 1);
        expect(await platformCall('prepare', true, '直接设为壁纸'), isTrue);
      } else {
        expect(await platformCall('prepare'), isTrue);
      }
      expect(tester.widget<HomeSheet>(find.byType(HomeSheet)).enabled, isFalse);
      expect(tester.state(canvas), same(canvasState));

      final viewport = tester.widget<AlbumCanvasViewport>(canvas);
      final size = tester.getSize(canvas);
      final initialTransform = viewport.transform.value.clone();
      final snapshot = AlbumGridSnapshot.capture(size, initialTransform);
      final center = snapshot.cells[snapshot.focus];
      final origin = (center.row, center.column);
      // A stale selection (including the playing cover) can be far offscreen.
      viewport.playback
        ..bind(null, null)
        ..toggle('outside-the-viewport', 'Other album');
      viewport.layout.selectedAlbum = (origin.$1 + 100, origin.$2 - 100);
      await platformCall('wallpaperKey', 'right');
      expect(viewport.layout.selectedAlbum, origin);
      expect(viewport.playback.title, 'Other album');
      expect(find.byKey(ValueKey(('selected-cover', origin))), findsOneWidget);
      await platformCall('wallpaperKey', 'right');
      final right = (origin.$1, origin.$2 + 1);
      expect(viewport.layout.selectedAlbum, right);
      expect(viewport.transform.value, initialTransform);
      expect(find.byKey(ValueKey(('selected-cover', right))), findsOneWidget);
      expect(find.byKey(ValueKey(('selected-cover', origin))), findsNothing);
      reducedMotion.value = false;
      await tester.pump();
      Finder cover(AlbumGridCell cell) =>
          find.byKey(ValueKey(('selected-cover', cell)));
      double scale(AlbumGridCell cell) =>
          tester.widget<SelectedAlbum>(cover(cell)).liftScale.value;
      await platformCall('wallpaperKey', 'down');
      final down = (right.$1 + 1, right.$2);
      await tester.pump(const Duration(milliseconds: 60));
      expect(viewport.layout.selectedAlbum, down);
      expect(scale(right), inExclusiveRange(1, albumGridLiftScale));
      expect(scale(down), inExclusiveRange(1, albumGridLiftScale));
      final slide = tester.widget<SlideTransition>(
        find
            .ancestor(of: cover(down), matching: find.byType(SlideTransition))
            .first,
      );
      expect(slide.position.value.dy, greaterThan(0));
      // Reverse before either cover settles, then slide down once more.
      await platformCall('wallpaperKey', 'up');
      await tester.pump(const Duration(milliseconds: 40));
      await platformCall('wallpaperKey', 'down');
      await tester.pump(const Duration(milliseconds: 240));
      await tester.pump();
      expect(cover(right), findsNothing);
      expect(scale(down), closeTo(albumGridLiftScale, .001));
      reducedMotion.value = true;
      await tester.pump();
      // Play the keyboard selection instead of toggling the previous album.
      await platformCall('wallpaperKey', 'play');
      expect(viewport.playback.title, 'Album');
      expect(viewport.playback.playing, isTrue);
      await platformCall('wallpaperKey', 'play');
      expect(viewport.playback.playing, isFalse);
      var target = down;
      for (final (key, dr, dc) in [
        ('left', 0, -1),
        ('up', -1, 0),
        ('right', 0, 1),
        ('down', 1, 0),
      ]) {
        final before = viewport.transform.value.clone();
        for (var i = 0; i < 12; i++) {
          target = (target.$1 + dr, target.$2 + dc);
          await platformCall('wallpaperKey', key);
          expect(viewport.layout.selectedAlbum, target);
        }
        final bounds = Offset.zero & size;
        expect(
          AlbumGridSnapshot.isFullyVisible(target, bounds, before),
          isFalse,
        );
        expect(
          AlbumGridSnapshot.isFullyVisible(
            target,
            bounds,
            viewport.transform.value,
          ),
          isTrue,
        );
        expect(cover(target), findsOneWidget);
      }
      reducedMotion.value = false;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final beforeBurst = viewport.transform.value.clone();
      for (var i = 0; i < 16; i++) {
        await platformCall('wallpaperKey', 'right');
      }
      await platformCall('wallpaperKey', 'left');
      target = (target.$1, target.$2 + 15);
      expect(viewport.layout.selectedAlbum, target);
      await platformCall('wallpaperKey', 'play');
      expect(viewport.layout.selectedAlbum, target);
      await tester.pump(const Duration(milliseconds: 80));
      final intermediate = viewport.transform.value.clone();
      expect(intermediate, isNot(beforeBurst));
      await tester.pump(const Duration(milliseconds: 400));
      expect(viewport.transform.value, isNot(intermediate));
      expect(
        AlbumGridSnapshot.isFullyVisible(
          target,
          Offset.zero & size,
          viewport.transform.value,
        ),
        isTrue,
      );
      reducedMotion.value = true;
      await tester.pump();
      await platformCall('didRestore');
      await platformCall('wallpaperKey', 'left');
      expect(viewport.layout.selectedAlbum, isNull);
      expect(tester.widget<HomeSheet>(find.byType(HomeSheet)).enabled, isTrue);
      expect(tester.state(canvas), same(canvasState));

      await tester.drag(find.byType(NowPlayingCapsule), const Offset(0, -135));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsSheet), findsOneWidget);
      final shortcuts = find.widgetWithText(ListTile, '键盘快捷键');
      await tester.ensureVisible(shortcuts);
      await tester.tap(shortcuts);
      await tester.pumpAndSettle();
      expect(find.byType(DesktopShortcutsSettings), findsOneWidget);

      expect(await platformCall('prepare'), isTrue);
      expect(find.byType(DesktopShortcutsSettings), findsNothing);
      expect(find.byType(SettingsSheet), findsNothing);
      expect(tester.state(canvas), same(canvasState));
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );
}
