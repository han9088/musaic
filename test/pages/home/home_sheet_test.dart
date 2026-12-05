import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_email_sender_method_channel/flutter_email_sender_method_channel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/app/bottom_sheet_host.dart';
import 'package:musaic/features/artwork/presentation/album_color_family.dart';
import 'package:musaic/features/artwork/presentation/xerox_palette.dart';
import 'package:musaic/features/artwork/presentation/xerox_palette_picker.dart';
import 'package:musaic/features/canvas/curved_wall/curved_wall_controller.dart';
import 'package:musaic/features/cover_floor_lyrics/cover_floor_lyrics_feature.dart';
import 'package:musaic/features/music/playback/album_playback.dart';
import 'package:musaic/features/music/playback/now_playing_capsule.dart';
import 'package:musaic/features/music/playback/screensaver/screensaver_view.dart';
import 'package:musaic/features/onboarding/gesture_guide_spotlight.dart';
import 'package:musaic/features/settings/developer_options_unlock.dart';
import 'package:musaic/features/settings/legal_document_view.dart';
import 'package:musaic/features/settings/settings_sheet.dart';
import 'package:musaic/l10n/generated/app_localizations.dart';
import 'package:musaic/pages/home/home_sheet.dart';
import 'package:musaic/pages/settings/settings_page.dart';
import 'package:musaic/services/app_icon_service.dart';
import 'package:musaic/services/app_updates.dart';
import 'package:musaic/services/diagnostics/diagnostic_log.dart';
import 'package:musaic/services/music/music_source_controller.dart';
import 'package:musaic/storage/settings/album_movement_speed_preference.dart';
import 'package:musaic/storage/settings/app_language_preference.dart';
import 'package:musaic/storage/settings/cover_floor_lyrics_preference.dart';
import 'package:musaic/storage/settings/manual_rotation_preference.dart';
import 'package:musaic/storage/settings/pocket_protection_preference.dart';
import 'package:musaic/storage/settings/screensaver_delay_preference.dart';
import 'package:musaic/storage/settings/usage_guide_preference.dart';
import 'package:musaic/ui/bottom_sheet/bottom_sheet.dart';
import 'package:musaic/ui/dialogs/app_alert_dialog.dart';
import 'package:musaic/ui/theme/app_colors.dart';
import 'package:musaic/ui/thinking_orbs/thinking_orb.dart';
import 'package:musaic/ui/widgets/app_navigation_back_button.dart';
import 'package:musaic/ui/widgets/app_selection_dot.dart';
import 'package:musaic/ui/widgets/horizontal_selection_wheel.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:signals_flutter/signals_flutter.dart';
import 'package:talker_flutter/talker_flutter.dart';

import '../../services/recording_effect_host.dart';

void main() {
  final capsule = find.byType(NowPlayingCapsule);
  Finder dotIn(Finder item) =>
      find.descendant(of: item, matching: find.byType(AppSelectionDot));

  CurvedWallController floorFor(Size viewport) {
    final transform = TransformationController();
    final wall = CurvedWallController(transform)
      ..configure(viewport, null)
      ..setAvailability(available: true, visible: true);
    addTearDown(transform.dispose);
    addTearDown(wall.dispose);
    return wall;
  }

  void expectDotAligned(WidgetTester tester, Finder item, Finder title) {
    final dot = dotIn(item);
    expect(dot, findsOneWidget);
    expect(
      tester.getCenter(dot).dy,
      closeTo(tester.getCenter(title).dy + 1, 0.01),
    );
  }

  setUp(() async {
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
    await UsageGuidePreference.markIntroSeen(UsageGuideIntro.playback);
  });

  testWidgets('first-use guide demonstrates two pulls on the playback bar', (
    tester,
  ) async {
    await UsageGuidePreference.resetIntros();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final playback = AlbumPlayback();
    addTearDown(playback.dispose);
    final app = MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: AppBottomSheetHost(
        child: HomeSheet(playback: playback, child: const SizedBox.expand()),
      ),
    );
    await tester.pumpWidget(app);
    final center = tester.getCenter(capsule);
    final touch = find.byKey(const ValueKey('playback-intro-touch'));
    final spotlight = find.byType(GestureGuideSpotlight);

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1700));
    expect(spotlight, findsNothing);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 680));
    expect(spotlight, findsOneWidget);
    expect(touch, findsNothing);
    expect(tester.getCenter(capsule), center);

    await tester.pump(const Duration(milliseconds: 650));
    expect(find.text('Previous track'), findsOneWidget);
    expect(tester.getCenter(touch).dx, lessThan(center.dx));
    expect(tester.getCenter(capsule).dx, lessThan(center.dx));

    await tester.pump(const Duration(milliseconds: 1900));
    expect(find.text('Fast-forward'), findsOneWidget);
    expect(tester.getCenter(touch).dx, greaterThan(center.dx));
    expect(tester.getCenter(capsule).dx, greaterThan(center.dx));
    expect(playback.currentTrack, isNull);

    await tester.tapAt(tester.getCenter(capsule));
    await tester.pump();
    expect(find.text('Fast-forward'), findsOneWidget);
    expect(touch, findsOneWidget);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 1250));
    await tester.pumpAndSettle();
    expect(touch, findsNothing);
    expect(spotlight, findsNothing);
    expect(tester.getCenter(capsule), center);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(app);
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(spotlight, findsNothing);
    expect(touch, findsNothing);
    expect(find.text('Previous track'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('touching the canvas cannot postpone the first-use guide', (
    tester,
  ) async {
    await UsageGuidePreference.resetIntros();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final playback = AlbumPlayback();
    addTearDown(playback.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppBottomSheetHost(
          child: HomeSheet(playback: playback, child: const SizedBox.expand()),
        ),
      ),
    );

    final spotlight = find.byType(GestureGuideSpotlight);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    await tester.tapAt(const Offset(100, 100));
    await tester.pump();
    expect(spotlight, findsNothing);

    await tester.pump(const Duration(milliseconds: 899));
    expect(spotlight, findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 680));
    expect(spotlight, findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'first-use guide holds the settings spotlight, closes Cover Floor, then swipes up',
    (tester) async {
      await UsageGuidePreference.resetIntros();
      const viewport = Size(402, 874);
      final floor = floorFor(viewport);
      tester.view.physicalSize = viewport;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final playback = AlbumPlayback();
      addTearDown(playback.dispose);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AppBottomSheetHost(
            child: HomeSheet(
              playback: playback,
              curvedWall: floor,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );

      final host = DeskBottomSheet.of(tester.element(find.byType(HomeSheet)));
      final spotlight = find.byType(GestureGuideSpotlight);
      final settingsCaption = find.text('Swipe Up for Settings');
      final touch = find.byKey(const ValueKey('playback-intro-touch'));
      GestureGuideSpotlight mask() => tester.widget(spotlight);
      final sheetTop = viewport.height * .62;
      void expectSettledMask() {
        expect(mask().opacity.value, 1);
        expect(mask().expansion!.progress.value, 1);
        expect(mask().expansion!.shape(viewport).top, closeTo(sheetTop, 1));
      }

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1800));
      await tester.pump(const Duration(milliseconds: 680));
      final playbackCaption = find.text('Playback Controls');
      expect(tester.getCenter(playbackCaption), viewport.center(Offset.zero));
      final capsuleCenter = tester.getCenter(capsule);
      await tester.pump(const Duration(milliseconds: 3860));
      expect(mask().expansion!.progress.value, inExclusiveRange(0, 1));
      expect(touch, findsNothing);
      expect(floor.active.value, isFalse);
      await tester.pump(const Duration(milliseconds: 510));
      expectSettledMask();
      expect(find.text('Pull Down for Cover Floor'), findsOneWidget);
      final press = tester.getCenter(touch);
      expect(tester.getRect(capsule).contains(press), isTrue);
      expect(mask().foreground, isNotNull);
      expect(floor.progress, 0);
      await tester.pump(const Duration(milliseconds: 500));
      final moving = tester.getCenter(touch);
      expect(moving.dy, greaterThan(press.dy + 16));
      expect(moving.dx, closeTo(press.dx, 1));
      expect(floor.progress, inExclusiveRange(0, 1));
      expect(host.isPresented, isFalse);
      await tester.pump(const Duration(milliseconds: 390));
      expect(tester.getCenter(touch).dy, greaterThan(moving.dy + 8));
      expect(tester.getRect(touch).bottom, lessThan(viewport.height));
      await tester.pump(const Duration(milliseconds: 510));
      expect(floor.progress, 1);
      expectSettledMask();
      expect(touch, findsNothing);
      await tester.pump(const Duration(milliseconds: 650));
      expect(floor.progress, 1);
      expect(settingsCaption, findsNothing);
      await tester.pump(const Duration(milliseconds: 380));
      expect(floor.progress, inExclusiveRange(0, 1));
      expectSettledMask();
      expect(touch, findsNothing);
      await tester.pump(const Duration(milliseconds: 425));
      expect(floor.active.value, isFalse);
      expect(floor.progress, 0);
      expect(settingsCaption, findsNothing);
      await tester.pump(const Duration(milliseconds: 145));
      expect(tester.getCenter(settingsCaption), viewport.center(Offset.zero));
      expectSettledMask();
      expect(host.isPresented, isFalse);

      await tester.pump(const Duration(milliseconds: 330));
      expect(mask().expansion!.progress.value, 1);
      expect(tester.getCenter(touch).dy, lessThan(capsuleCenter.dy - 20));
      expect(host.isPresented, isFalse);

      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(host.presentedSheetCount, 1);
      expect(
        tester.getTopLeft(find.byType(BottomSheetHandle)).dy,
        closeTo(sheetTop, 1),
      );
      expect(floor.active.value, isFalse);
      expectSettledMask();

      await tester.pump(const Duration(milliseconds: 1250));
      await tester.pump(const Duration(milliseconds: 80));
      expect(host.isPresented, isTrue);
      expect(mask().focus.value, closeTo(1, 0.00001));
      expect(mask().expansion!.progress.value, 1);
      for (var i = 0; i < 60 && host.isPresented; i++) {
        expect(mask().focus.value, closeTo(1, 0.00001));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(host.isPresented, isFalse);
      await tester.pump(const Duration(milliseconds: 340));
      expect(mask().focus.value, inExclusiveRange(0, 1));
      expect(mask().expansion!.progress.value, 1);
      await tester.pumpAndSettle();
      expect(spotlight, findsNothing);
      expect(settingsCaption, findsNothing);
      expect(floor.canPull, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'backgrounding during the floor preview releases the canvas and preserves the unseen intro',
    (tester) async {
      await UsageGuidePreference.resetIntros();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final floor = floorFor(const Size(402, 874));
      final original = floor.transform.value.clone();
      final playback = AlbumPlayback();
      addTearDown(playback.dispose);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AppBottomSheetHost(
            child: HomeSheet(
              playback: playback,
              curvedWall: floor,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1800));
      await tester.pump(const Duration(milliseconds: 7080));
      expect(floor.progress, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(floor.canPull, isTrue);
      expect(floor.transform.value, original);
      await tester.pump(const Duration(seconds: 4));
      expect(find.byType(GestureGuideSpotlight), findsNothing);
      expect(
        DeskBottomSheet.of(tester.element(find.byType(HomeSheet))).isPresented,
        isFalse,
      );
      expect(
        await UsageGuidePreference.shouldPlayIntro(UsageGuideIntro.playback),
        isTrue,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    },
  );

  testWidgets('first-use playback guide locks input until it finishes', (
    tester,
  ) async {
    await UsageGuidePreference.resetIntros();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final playback = AlbumPlayback();
    addTearDown(playback.dispose);
    var taps = 0;
    var keys = 0;
    var scrolls = 0;
    const outside = Offset(40, 90);
    final spotlight = find.byType(GestureGuideSpotlight);
    final settingsCaption = find.text('Swipe Up for Settings');
    final floor = floorFor(const Size(402, 874));

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppBottomSheetHost(
          child: HomeSheet(
            playback: playback,
            curvedWall: floor,
            child: Focus(
              autofocus: true,
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent) keys++;
                return KeyEventResult.handled;
              },
              child: Listener(
                onPointerSignal: (_) => scrolls++,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => taps++,
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final host = DeskBottomSheet.of(tester.element(find.byType(HomeSheet)));

    Future<void> tryBack() async {
      final route = ModalRoute.of(tester.element(capsule))!;
      expect(route.popDisposition, RoutePopDisposition.doNotPop);
      await tester.binding.handlePopRoute();
      await tester.pump();
    }

    Future<void> tryInput() async {
      await tester.tapAt(outside);
      await tester.sendEventToBinding(
        const PointerScrollEvent(position: outside, scrollDelta: Offset(0, 30)),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
    }

    await tester.pump();
    await tryInput();
    expect([taps, scrolls, keys], [0, 0, 0]);
    await tester.pump(const Duration(milliseconds: 1800));
    await tester.pump(const Duration(milliseconds: 680));
    expect(spotlight, findsOneWidget);
    await tester.tapAt(tester.getCenter(capsule));
    await tryBack();
    await tryInput();
    expect(spotlight, findsOneWidget);
    expect([taps, scrolls, keys], [0, 0, 0]);
    expect(
      await UsageGuidePreference.shouldPlayIntro(UsageGuideIntro.playback),
      isTrue,
    );

    await tester.pump(const Duration(milliseconds: 6400));
    expect(floor.progress, 1);
    await tryInput();
    expect(floor.active.value, isTrue);
    expect([taps, scrolls, keys], [0, 0, 0]);
    await tester.pump(const Duration(milliseconds: 1640));
    expect(floor.active.value, isFalse);
    await tester.pumpAndSettle();
    expect(settingsCaption, findsOneWidget);
    expect(host.isPresented, isTrue);
    final handle = tester.getCenter(find.byType(BottomSheetHandle));
    await tester.tapAt(handle.translate(0, 45));
    await tester.dragFrom(handle, const Offset(0, 130));
    await tryBack();
    await tryInput();
    await tester.pump(const Duration(milliseconds: 450));
    expect(host.isPresented, isTrue);
    expect(spotlight, findsOneWidget);

    await tester.pump(const Duration(milliseconds: 900));
    await tester.pumpAndSettle();
    expect(host.isPresented, isFalse);
    expect(spotlight, findsNothing);
    expect(floor.canPull, isTrue);
    expect(
      await UsageGuidePreference.shouldPlayIntro(UsageGuideIntro.playback),
      isFalse,
    );
    await tryInput();
    expect([taps, scrolls, keys], [1, 1, 1]);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.all());

  testWidgets(
    'five quick About icon taps unlock options and reset both demos',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      for (final intro in UsageGuideIntro.values) {
        await UsageGuidePreference.markIntroSeen(intro);
      }
      final wizard = UsageGuidePreference();
      await wizard.hide();
      wizard.dispose();
      final playback = AlbumPlayback();
      addTearDown(playback.dispose);
      final app = MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppBottomSheetHost(
          child: HomeSheet(playback: playback, child: const SizedBox.expand()),
        ),
      );
      Future<DeskBottomSheet> openSettings() async {
        await tester.drag(capsule, const Offset(0, -150));
        await tester.pumpAndSettle();
        final sheet = DeskBottomSheet.of(
          tester.element(find.byType(HomeSheet)),
        );
        sheet.topSheetController!.expand();
        await tester.pumpAndSettle();
        return sheet;
      }

      await tester.pumpWidget(app);
      await tester.pump();
      final sheet = await openSettings();
      final options = find.widgetWithText(ListTile, 'Developer options');
      expect(options, findsNothing);
      await tester.tap(find.widgetWithText(ListTile, 'About Musaic'));
      await tester.pumpAndSettle();

      final logo = find.byType(DeveloperOptionsUnlock);
      for (var tap = 0; tap < 4; tap++) {
        await tester.tap(logo);
      }
      await tester.pump(const Duration(seconds: 1));
      for (var tap = 0; tap < 4; tap++) {
        await tester.tap(logo);
      }
      await tester.pump();
      expect(find.text('Reset demos'), findsNothing);
      await tester.tap(logo);
      await tester.pumpAndSettle();
      expect(find.text('Developer options'), findsOneWidget);
      final demoSwitch = find.widgetWithText(
        SwitchListTile,
        'Screensaver demo',
      );
      expect(tester.widget<SwitchListTile>(demoSwitch).value, isFalse);
      await tester.tap(demoSwitch);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.byType(ScreensaverView), findsOneWidget);
      expect(find.textContaining(RegExp(r'^\d+:\d{2}$')), findsOneWidget);
      expect(playback.playing, isFalse);
      await tester.tapAt(const Offset(100, 100));
      await tester.pumpAndSettle();
      expect(find.byType(ScreensaverView), findsNothing);
      expect(tester.widget<SwitchListTile>(demoSwitch).value, isFalse);

      await tester.tap(find.widgetWithText(ListTile, 'Reset demos'));
      await tester.pumpAndSettle();
      expect(
        find.text('Demos reset. Return home to see them again.'),
        findsNothing,
      );
      expect(
        await UsageGuidePreference.shouldPlayIntro(UsageGuideIntro.camera),
        isTrue,
      );

      diagnosticLog.record(
        DiagnosticEvent.frameworkError,
        error: StateError('private'),
      );
      await tester.tap(find.widgetWithText(ListTile, 'Talker DevTool'));
      await tester.pumpAndSettle();
      final viewer = tester.widget<TalkerScreen>(find.byType(TalkerScreen));
      expect(viewer.talker, same(diagnosticLog.talker));
      expect(find.textContaining('frameworkError error=state'), findsOneWidget);
      await tester.tap(find.byTooltip('Back').hitTestable());
      await tester.pumpAndSettle();
      expect(find.byType(TalkerScreen), findsNothing);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(options, findsOneWidget);
      expect(find.text('Wizard'), findsNothing);
      sheet.dismiss();
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(100, 100));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(GestureGuideSpotlight), findsOneWidget);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 1250));
      await tester.pumpAndSettle();
      expect(find.byType(GestureGuideSpotlight), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(app);
      await tester.pump();
      await openSettings();
      expect(options, findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('Pro opens the annual subscription page without a fixed price', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        locale: Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppBottomSheetHost(
          child: HomeSheet(icons: _Icons(), child: SizedBox.expand()),
        ),
      ),
    );
    await tester.drag(capsule, const Offset(0, -140));
    await tester.pumpAndSettle();

    final entry = find.widgetWithText(ListTile, 'Musaic Pro');
    await tester.tap(entry);
    await tester.pumpAndSettle();
    final page = find.byType(SettingsPage);
    expect(tester.widget<SettingsPage>(page).title, 'Musaic Pro');
    expect(find.text('Annual subscription'), findsOneWidget);
    expect(find.text('Price unavailable'), findsOneWidget);
    final restore = find.widgetWithText(TextButton, 'Restore purchases');
    expect(tester.widget<TextButton>(restore).onPressed, isNull);

    Navigator.of(tester.element(page)).pop();
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(entry.hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Music groups floor lyrics and the Cover Flow switcher independently',
    (tester) async {
      if (!CoverFloorLyricsFeature.available) {
        await SharedPreferencesAsync().setBool(
          'settings.cover_floor_lyrics',
          true,
        );
      }
      final feature = CoverFloorLyricsFeature.create();
      final rotation = ManualRotationPreference();
      addTearDown(() => feature?.dispose());
      addTearDown(rotation.dispose);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: AppBottomSheetHost(
            child: HomeSheet(
              coverFloorSettings: feature?.settings,
              manualRotation: rotation,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );
      await tester.drag(capsule, const Offset(0, -140));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, '音乐'));
      await tester.pumpAndSettle();
      final toggle = find.widgetWithText(SwitchListTile, '开启歌词');
      final flowToggle = find.widgetWithText(SwitchListTile, '显示布局切换按钮');
      if (!CoverFloorLyricsFeature.available) {
        expect(feature, isNull);
        expect(find.text('Cover Floor'), findsNothing);
        expect(toggle, findsNothing);
        expect(flowToggle, findsOneWidget);
        return;
      }
      double top(Finder finder) => tester.getTopLeft(finder).dy;
      expect(top(find.text('Cover Floor')), lessThan(top(toggle)));
      expect(top(toggle), lessThan(top(find.text('Cover Flow'))));
      expect(top(find.text('Cover Flow')), lessThan(top(flowToggle)));
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
      expect(rotation.enabled.value, isTrue);
      final restored = CoverFloorLyricsPreference();
      addTearDown(restored.dispose);
      await restored.restore();
      expect(restored.enabled.value, isTrue);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await restored.restore();
      expect(restored.enabled.value, isFalse);
    },
  );

  testWidgets(
    'Music settings fine-tune and restore album wall movement speed',
    (tester) async {
      final preference = AlbumMovementSpeedPreference();
      addTearDown(preference.dispose);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.binding.setSurfaceSize(const Size(320, 680));
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: AppBottomSheetHost(
            child: HomeSheet(
              albumMovementSpeed: preference,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );
      await tester.drag(capsule, const Offset(0, -140));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, '音乐'));
      await tester.pumpAndSettle();

      final title = find.text('专辑墙移动速度');
      final wheel = find.descendant(
        of: find.widgetWithText(ListTile, '专辑墙移动速度'),
        matching: find.byType(HorizontalSelectionWheel),
      );
      expect(find.text('专辑'), findsOneWidget);
      expect(find.text('1.0'), findsOneWidget);
      expect(preference.rate, 1);
      for (final width in [320.0, 390.0, 900.0]) {
        await tester.binding.setSurfaceSize(Size(width, 680));
        await tester.pumpAndSettle();
        expect(
          tester.getRect(title).right,
          lessThan(tester.getRect(wheel).left),
        );
        expect(tester.takeException(), isNull);
      }

      Future<void> advanceOneStep() => tester.sendEventToBinding(
        PointerScrollEvent(
          kind: PointerDeviceKind.mouse,
          position: tester.getCenter(wheel),
          scrollDelta: const Offset(0, 20),
        ),
      );

      await advanceOneStep();
      await tester.pumpAndSettle();
      expect(find.text('1.1'), findsOneWidget);
      expect(preference.rate, 1.1);

      await tester.fling(wheel, const Offset(-160, 0), 800);
      await tester.pumpAndSettle();
      expect(find.text('2.0'), findsOneWidget);
      expect(preference.rate, 2);

      await tester.fling(wheel, const Offset(300, 0), 800);
      await tester.pumpAndSettle();
      expect(find.text('0.5'), findsOneWidget);
      expect(preference.rate, 0.5);

      final restored = AlbumMovementSpeedPreference();
      addTearDown(restored.dispose);
      await restored.restore();
      expect(restored.rate, 0.5);

      await advanceOneStep();
      await tester.pumpAndSettle();
      expect(find.text('0.9'), findsOneWidget);
      expect(preference.rate, 0.9);

      await SharedPreferencesAsync().setInt(
        'settings.album_movement_speed',
        107,
      );
      await restored.restore();
      expect(restored.rate, 1.1);
    },
  );

  testWidgets('Music settings embed a compact wheel that snaps and restores', (
    tester,
  ) async {
    final ticks = RecordingEffectHost()..install();

    final preference = ScreensaverDelayPreference();
    addTearDown(preference.dispose);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.binding.setSurfaceSize(const Size(320, 680));
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppBottomSheetHost(
          child: HomeSheet(
            screensaverDelay: preference,
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    await tester.drag(capsule, const Offset(0, -140));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, '音乐'));
    await tester.pumpAndSettle();

    final wheel = find.byType(HorizontalSelectionWheel);
    final section = find.text('息屏显示');
    final toggle = find.widgetWithText(SwitchListTile, '开启息屏显示');
    final title = find.text('息屏显示时间');
    final row = find.widgetWithText(ListTile, '息屏显示时间');
    expect(
      tester.getTopLeft(section).dy,
      lessThan(tester.getTopLeft(toggle).dy),
    );
    expect(tester.getTopLeft(toggle).dy, lessThan(tester.getTopLeft(row).dy));
    expect(find.descendant(of: row, matching: wheel), findsOneWidget);
    expect(find.byType(SettingsPage), findsOneWidget);
    expect(find.text('秒'), findsOneWidget);
    expect(preference.seconds.value, 30);

    void expectCentered(int seconds) {
      final option = find.descendant(
        of: wheel,
        matching: find.text('$seconds'),
      );
      expect(
        tester.getCenter(option).dx,
        closeTo(tester.getCenter(wheel).dx, 0.01),
      );
      expect(
        tester
            .widget<Opacity>(
              find.ancestor(of: option, matching: find.byType(Opacity)).first,
            )
            .opacity,
        closeTo(1, 0.001),
      );
    }

    final titleHeight = tester.getSize(title).height;
    for (final width in [320.0, 390.0, 900.0]) {
      await tester.binding.setSurfaceSize(Size(width, 680));
      await tester.pumpAndSettle();
      expect(tester.getRect(title).right, lessThan(tester.getRect(wheel).left));
      expect(tester.getSize(wheel).width, lessThan(148));
      expect(tester.getSize(title).height, titleHeight);
      expect(tester.takeException(), isNull);
      expectCentered(30);
    }

    ticks.volumes.clear();
    await tester.tap(find.descendant(of: wheel, matching: find.text('40')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(ticks.volumes, hasLength(1));
    expect(preference.seconds.value, 30);
    await tester.pumpAndSettle();
    expect(ticks.volumes, hasLength(1));
    expect(preference.seconds.value, 40);
    expectCentered(40);

    final center = tester.getCenter(wheel);
    Future<void> scrollWheel(double dy) => tester.sendEventToBinding(
      PointerScrollEvent(
        kind: PointerDeviceKind.mouse,
        position: center,
        scrollDelta: Offset(0, dy),
      ),
    );
    await scrollWheel(20);
    await scrollWheel(-20);
    await tester.pumpAndSettle();
    expectCentered(40);

    await scrollWheel(20);
    await tester.pumpAndSettle();
    expect(preference.seconds.value, 60);
    expectCentered(60);

    await tester.fling(wheel, const Offset(-120, 0), 800);
    await tester.pumpAndSettle();
    expect(preference.seconds.value, 90);
    expectCentered(90);

    await tester.drag(
      wheel,
      const Offset(300, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(preference.seconds.value, 10);
    expectCentered(10);
    expect(find.byType(SettingsPage), findsOneWidget);
    expect(tester.takeException(), isNull);

    final restarted = ScreensaverDelayPreference();
    addTearDown(restarted.dispose);
    await restarted.restore();
    expect(restarted.seconds.value, 10);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets(
    'mobile language is last in Appearance & display',
    (tester) async {
      final preference = AppLanguagePreference(AppLanguage.system);
      addTearDown(preference.dispose);
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const bottomInset = 34.0;
      tester.view.padding = FakeViewPadding(
        bottom: bottomInset * tester.view.devicePixelRatio,
      );
      addTearDown(tester.view.resetPadding);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AppBottomSheetHost(
            child: HomeSheet(
              icons: const _Icons(),
              language: preference,
              onClearCache: (_) async {},
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );
      await tester.drag(capsule, const Offset(0, -140));
      await tester.pumpAndSettle();
      final sheet = DeskBottomSheet.of(tester.element(find.byType(HomeSheet)));
      sheet.topSheetController!.expand();
      await tester.pumpAndSettle();

      final language = find.widgetWithText(ListTile, 'Language');
      expect(find.text('Appearance & display'), findsOneWidget);
      expect(language.hitTestable(), findsOneWidget);
      final appIcon = find.widgetWithText(ListTile, 'App icon');
      final system = find.text('System');
      final cacheManagement = find.widgetWithText(ListTile, 'Cache management');
      final clearCache = find.widgetWithText(FilledButton, 'Clear all caches');
      expect(clearCache, findsNothing);
      expect(
        tester.getTopLeft(language).dy,
        greaterThan(tester.getTopLeft(appIcon).dy),
      );
      expect(
        tester.getTopLeft(language).dy,
        lessThan(tester.getTopLeft(system).dy),
      );
      expect(
        tester.getTopLeft(system).dy,
        lessThan(tester.getTopLeft(cacheManagement).dy),
      );
      await tester.tap(appIcon);
      await tester.pumpAndSettle();
      final page = find.byType(SettingsPage);
      expect(tester.widget<SettingsPage>(page).title, 'App icon');
      expect(find.descendant(of: page, matching: language), findsNothing);
      expect(find.descendant(of: page, matching: clearCache), findsNothing);
      expect(
        find.descendant(of: page, matching: find.text('App icon')),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(cacheManagement);
      await tester.tap(cacheManagement);
      await tester.pumpAndSettle();
      expect(tester.widget<SettingsPage>(page).title, 'Cache management');
      expect(find.descendant(of: page, matching: clearCache), findsOneWidget);
      final buttonRect = tester.getRect(clearCache);
      final pageRect = tester.getRect(page);
      expect(buttonRect.height, greaterThanOrEqualTo(56));
      expect(buttonRect.width, greaterThan(pageRect.width * 0.8));
      expect(
        pageRect.bottom - buttonRect.bottom,
        closeTo(bottomInset + 24, 0.5),
      );
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'System opens the Other page with a persistent pocket protection switch',
    (tester) async {
      const sensorChannel = MethodChannel('proximity_sensor_enable');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(sensorChannel, (_) async => true);
      addTearDown(
        () => messenger.setMockMethodCallHandler(sensorChannel, null),
      );
      final preference = PocketProtectionPreference();
      addTearDown(preference.dispose);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AppBottomSheetHost(
            child: HomeSheet(
              pocketProtection: preference,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      );
      await tester.drag(capsule, const Offset(0, -140));
      await tester.pumpAndSettle();
      final sheet = DeskBottomSheet.of(tester.element(find.byType(HomeSheet)));
      sheet.topSheetController!.expand();
      await tester.pumpAndSettle();

      final other = find.widgetWithText(ListTile, 'Other');
      final toggle = find.widgetWithText(
        SwitchListTile,
        'Pocket touch protection',
      );
      await tester.ensureVisible(other);
      expect(find.text('System'), findsOneWidget);
      expect(
        tester.getTopLeft(other).dy,
        greaterThan(tester.getTopLeft(find.text('System')).dy),
      );
      expect(toggle, findsNothing);
      await tester.tap(other);
      await tester.pumpAndSettle();
      expect(
        tester.widget<SettingsPage>(find.byType(SettingsPage)).title,
        'Other',
      );
      expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(toggle).value, isTrue);

      final restored = PocketProtectionPreference();
      addTearDown(restored.dispose);
      await restored.restore();
      expect(restored.enabled.value, isTrue);

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(toggle, findsNothing);
      expect(other, findsOneWidget);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'language changes update the open mobile settings sheet',
    (tester) async {
      tester.binding.platformDispatcher.localesTestValue = [const Locale('en')];
      addTearDown(tester.binding.platformDispatcher.clearLocalesTestValue);
      addTearDown(tester.view.resetViewInsets);
      final preference = AppLanguagePreference(AppLanguage.system);
      addTearDown(preference.dispose);

      await tester.pumpWidget(
        SignalBuilder(
          builder: (_) => MaterialApp(
            locale: preference.selected.value.locale,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: AppBottomSheetHost(
              child: HomeSheet(
                icons: const _Icons(),
                language: preference,
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      );
      await tester.drag(capsule, const Offset(0, -140));
      await tester.pumpAndSettle();
      final sheet = DeskBottomSheet.of(tester.element(find.byType(HomeSheet)));
      sheet.topSheetController!.expand();
      await tester.pumpAndSettle();
      expect(find.text('Appearance & display'), findsOneWidget);

      Future<void> selectLanguage(
        String label,
        String query,
        String choice,
        String emptyLabel,
      ) async {
        final trigger = find.widgetWithText(ListTile, label);
        await tester.tap(trigger.hitTestable());
        await tester.pumpAndSettle();
        final menu = find.byType(AppDialogSurface);
        expect(
          tester.getBottomLeft(menu).dy,
          lessThan(tester.getTopLeft(trigger).dy),
        );
        final search = find.descendant(
          of: menu,
          matching: find.byType(TextField),
        );
        final options = find.descendant(
          of: menu,
          matching: find.byType(ListTile),
        );
        expect(options, findsNWidgets(3));
        final marker = find.descendant(
          of: menu,
          matching: find.byType(AppSelectionDot),
        );
        expect(marker, findsOneWidget);
        final selected = find.ancestor(of: marker, matching: options);
        expect(tester.widget<ListTile>(selected).selected, isTrue);
        expectDotAligned(
          tester,
          selected,
          find.descendant(of: selected, matching: find.byType(Text)),
        );
        await tester.enterText(search, 'missing language');
        await tester.pumpAndSettle();
        expect(find.text(emptyLabel), findsOneWidget);
        expect(options, findsNothing);
        await tester.enterText(search, query);
        final devicePixelRatio = tester.view.devicePixelRatio;
        tester.view.viewInsets = FakeViewPadding(
          bottom: 420 * devicePixelRatio,
        );
        await tester.pumpAndSettle();
        expect(options, findsOneWidget);
        expect(marker, findsNothing);
        expect(
          find.descendant(of: menu, matching: find.text(choice)),
          findsOneWidget,
        );
        expect(
          tester.getBottomLeft(menu).dy,
          lessThan(tester.view.physicalSize.height / devicePixelRatio - 420),
        );
        await tester.tap(options);
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        expect(menu, findsNothing);
      }

      await selectLanguage(
        'Language',
        '  CHINESE  ',
        '简体中文',
        'No languages found',
      );
      expect(find.text('外观与显示'), findsOneWidget);
      expect(find.widgetWithText(ListTile, '语言设置'), findsOneWidget);
      expect(preference.selected.value, AppLanguage.simplifiedChinese);

      await selectLanguage('语言设置', '英文', 'English', '未找到匹配的语言');
      expect(find.text('Appearance & display'), findsOneWidget);
      expect(preference.selected.value, AppLanguage.english);

      await selectLanguage(
        'Language',
        '跟随系统',
        'System default',
        'No languages found',
      );
      expect(
        tester.widget<MaterialApp>(find.byType(MaterialApp)).locale,
        isNull,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets('Only the guide dismissal button permanently hides its entry', (
    tester,
  ) async {
    const bottomInset = 34.0;
    tester.view.padding = FakeViewPadding(
      bottom: bottomInset * tester.view.devicePixelRatio,
    );
    addTearDown(tester.view.resetPadding);
    const app = MaterialApp(
      locale: Locale('zh'),
      localizationsDelegates: [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: AppBottomSheetHost(
        child: HomeSheet(icons: _Icons(), child: SizedBox.expand()),
      ),
    );
    await tester.pumpWidget(app);
    await tester.drag(capsule, const Offset(0, -140));
    await tester.pumpAndSettle();

    final guide = find.widgetWithText(ListTile, '使用说明');
    expect(
      tester.getTopLeft(guide).dy,
      greaterThan(tester.getBottomLeft(find.text('关于与帮助')).dy),
    );
    await tester.ensureVisible(guide);
    await tester.pumpAndSettle();
    Future<void> openGuide() async {
      await tester.tap(guide);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
    }

    await openGuide();

    final page = find.byType(SettingsPage);
    expect(tester.widget<SettingsPage>(page).title, '使用说明');
    expect(find.text('浏览专辑'), findsOneWidget);
    expect(find.text('相机背景'), findsOneWidget);
    await tester.tap(find.byIcon(PhosphorIcons.caretDownBold).hitTestable());
    await tester.pumpAndSettle();

    expect(page, findsNothing);
    expect(guide, findsOneWidget);

    await openGuide();
    final dismiss = find.widgetWithText(FilledButton, '关闭并不再显示');
    expect(dismiss.hitTestable(), findsOneWidget);
    final dismissBounds = tester.getRect(dismiss);
    expect(
      tester.getRect(page).bottom - dismissBounds.bottom,
      closeTo(bottomInset + 24, 0.5),
    );
    final heading = find.text('浏览专辑');
    final headingTop = tester.getTopLeft(heading).dy;
    final scrollView = find.descendant(
      of: page,
      matching: find.byType(CustomScrollView),
    );
    expect(tester.getRect(scrollView).bottom, tester.getRect(page).bottom);
    await tester.drag(scrollView, const Offset(0, -180));
    await tester.pump();
    expect(tester.getTopLeft(heading).dy, lessThan(headingTop));
    expect(tester.getRect(dismiss), dismissBounds);
    final scrollable = tester.state<ScrollableState>(
      find.descendant(of: scrollView, matching: find.byType(Scrollable)),
    );
    scrollable.position.jumpTo(scrollable.position.maxScrollExtent);
    await tester.pump();
    final l10n = AppLocalizations.of(tester.element(page));
    expect(
      tester.getBottomLeft(find.text(l10n.usageGuideCamera)).dy,
      lessThan(dismissBounds.top),
    );
    expect(tester.getSize(dismiss).height, greaterThanOrEqualTo(56));
    await tester.tap(dismiss);
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(guide, findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(app);
    await tester.drag(capsule, const Offset(0, -140));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, '问题诊断'), findsOneWidget);
    expect(guide, findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('Support ends settings and shares the public Musaic link', (
    tester,
  ) async {
    const channel = MethodChannel('dev.fluttercommunity.plus/share');
    final messages = tester.binding.defaultBinaryMessenger;
    MethodCall? shareCall;
    messages.setMockMethodCallHandler(channel, (call) async {
      shareCall = call;
      return '';
    });
    addTearDown(() => messages.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(
      const MaterialApp(
        locale: Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppBottomSheetHost(
          child: HomeSheet(icons: _Icons(), child: SizedBox.expand()),
        ),
      ),
    );
    await tester.drag(capsule, const Offset(0, -140));
    await tester.pumpAndSettle();
    final sheet = DeskBottomSheet.of(tester.element(find.byType(HomeSheet)));
    sheet.topSheetController!.expand();
    await tester.pumpAndSettle();

    final l10n = AppLocalizations.of(
      tester.element(find.byType(SettingsSheet)),
    );
    final about = find.widgetWithText(ListTile, l10n.settingsAbout);
    final support = find.text(l10n.settingsSupport);
    final rate = find.widgetWithText(ListTile, l10n.settingsRateApp);
    final share = find.widgetWithText(ListTile, l10n.settingsShareApp);
    expect(tester.getTopLeft(support).dx - tester.getTopLeft(about).dx, 28);
    expect(
      tester.getTopLeft(support).dy,
      greaterThan(tester.getBottomLeft(about).dy),
    );
    expect(
      tester.getTopLeft(share).dy,
      greaterThan(tester.getTopLeft(rate).dy),
    );
    await tester.ensureVisible(share);
    await tester.pumpAndSettle();
    await tester.tap(share);
    await tester.pumpAndSettle();

    expect(shareCall?.method, 'share');
    expect(
      shareCall?.arguments,
      containsPair('uri', 'https://musaic.deskbtm.com'),
    );
    expect(shareCall?.arguments, containsPair('originWidth', greaterThan(0)));
    expect(find.byType(SettingsPage), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('Troubleshooting exports a log and attaches it to feedback', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const bottomInset = 34.0;
    tester.view.padding = FakeViewPadding(
      bottom: bottomInset * tester.view.devicePixelRatio,
    );
    addTearDown(tester.view.resetPadding);
    MethodChannelFlutterEmailSender.registerWith();
    const device = MethodChannel('dev.fluttercommunity.plus/device_info');
    const email = MethodChannel('flutter_email_sender');
    final messenger = tester.binding.defaultBinaryMessenger;
    final originalPicker = FilePickerPlatform.instance;
    final picker = _DiagnosticFilePicker();
    FilePickerPlatform.instance = picker;
    addTearDown(() {
      FilePickerPlatform.instance = originalPicker;
      messenger.setMockMethodCallHandler(device, null);
      messenger.setMockMethodCallHandler(email, null);
    });
    messenger.setMockMethodCallHandler(
      device,
      (_) async => <String, Object>{
        'name': 'Private phone name',
        'systemName': 'iOS',
        'systemVersion': '26.1',
        'model': 'iPhone',
        'modelName': 'iPhone 17 Pro',
        'localizedModel': 'iPhone',
        'identifierForVendor': 'private-device-id',
        'freeDiskSize': 1,
        'totalDiskSize': 1,
        'isPhysicalDevice': true,
        'physicalRamSize': 1,
        'availableRamSize': 1,
        'isiOSAppOnMac': false,
        'isiOSAppOnVision': false,
        'utsname': {
          'sysname': 'Darwin',
          'nodename': 'private-host',
          'release': '',
          'version': '',
          'machine': 'iPhone18,1',
        },
      },
    );
    final drafts = <Map<Object?, Object?>>[];
    messenger.setMockMethodCallHandler(email, (call) async {
      if (call.method == 'getCapabilities') return {'canSend': true};
      expect(call.method, 'send');
      drafts.add(call.arguments as Map<Object?, Object?>);
      return 'cancelled';
    });
    PackageInfo.setMockInitialValues(
      appName: 'Musaic',
      packageName: 'com.deskbtm.musaic',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    diagnosticLog.record(DiagnosticEvent.cameraAccessDenied);
    diagnosticLog.record(
      DiagnosticEvent.directorySourceFailed,
      operation: DiagnosticOperation.addDirectory,
      error: PlatformException(
        code: 'pickerFailed',
        message: 'Cannot open /private-music',
      ),
    );
    await tester.pumpWidget(
      const MaterialApp(
        locale: Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppBottomSheetHost(
          child: HomeSheet(icons: _Icons(), child: SizedBox.expand()),
        ),
      ),
    );
    await tester.drag(capsule, const Offset(0, -150));
    await tester.pumpAndSettle();
    final sheet = DeskBottomSheet.of(tester.element(find.byType(HomeSheet)));
    sheet.topSheetController!.expand();
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Troubleshooting'));
    await tester.pumpAndSettle();
    final page = find.byType(SettingsPage);
    expect(page, findsOneWidget);
    final l10n = AppLocalizations.of(tester.element(page));
    expect(find.text(l10n.diagnosticsReportIntro), findsOneWidget);

    final mail = find.widgetWithText(FilledButton, l10n.diagnosticsEmail);
    final export = find.widgetWithText(ListTile, l10n.diagnosticsExport);
    final field = find.byType(TextField);
    final button = tester.widget<FilledButton>(mail);
    expect(
      button.style!.backgroundColor!.resolve({}),
      AppColors.settingsAccent,
    );
    expect(button.style!.shape!.resolve({}), isA<StadiumBorder>());
    final mailRect = tester.getRect(mail);
    final pageRect = tester.getRect(page);
    expect(mailRect.height, greaterThanOrEqualTo(56));
    expect(mailRect.width, greaterThan(pageRect.width * 0.8));
    expect(pageRect.bottom - mailRect.bottom, closeTo(bottomInset + 24, 0.5));
    final scrollView = find.descendant(
      of: page,
      matching: find.byType(CustomScrollView),
    );
    expect(tester.getRect(scrollView).bottom, pageRect.bottom - bottomInset);
    final reportContents = find.widgetWithText(
      ListTile,
      l10n.diagnosticsReportContents,
    );
    await tester.ensureVisible(reportContents);
    await tester.tap(reportContents);
    await tester.pumpAndSettle();
    expect(find.text(l10n.diagnosticsPrivacy), findsOneWidget);
    final dialog = tester.element(find.text(l10n.diagnosticsPrivacy));
    await tester.tap(
      find.text(MaterialLocalizations.of(dialog).closeButtonLabel),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(mail);
    await tester.tap(mail);
    await tester.pumpAndSettle();
    final details = l10n.diagnosticsEmailDetails(
      'iPhone 17 Pro',
      'iOS 26.1',
      '1.0.0 (1)',
    );
    expect(drafts.single['body'], details);

    const description = 'Camera stopped after returning to Cover Flow.';
    await tester.ensureVisible(field);
    await tester.enterText(field, description);
    await tester.ensureVisible(mail);
    await tester.tap(mail);
    await tester.pumpAndSettle();
    expect(drafts.last['subject'], 'Musaic feedback');
    expect(drafts.last['body'], '$description\n\n$details');
    final attachments = drafts.last['attachments']! as List<Object?>;
    final attachment = attachments.single! as Map<Object?, Object?>;
    expect(
      attachment['file_name'],
      matches(r'^musaic-diagnostics-\d{14}\.txt$'),
    );
    final report = utf8.decode(attachment['data']! as Uint8List);
    expect(report, contains('Device model: iPhone 17 Pro'));
    expect(report, contains('System: iOS 26.1'));
    expect(report, contains('Musaic version: 1.0.0 (1)'));
    expect(report, contains('cameraAccessDenied'));
    expect(
      report,
      contains(
        'operation=addDirectory error=platform platformCode=pickerFailed',
      ),
    );
    expect(report, isNot(contains(description)));
    expect(report, isNot(contains('private-')));
    expect(report, isNot(contains('Private phone name')));

    await tester.ensureVisible(export);
    await tester.tap(export);
    await tester.pumpAndSettle();
    expect(picker.fileName, endsWith('.txt'));
    expect(picker.content, contains('cameraAccessDenied'));
    expect(picker.content, contains('platformCode=pickerFailed'));
    expect(picker.content, isNot(contains('/private-music')));
    expect(picker.content, isNot(contains(description)));
    expect(find.text(l10n.diagnosticsExported), findsOneWidget);
    await tester.tap(find.byIcon(PhosphorIcons.caretDownBold).hitTestable());
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a background update waits for the idle home screen', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    PackageInfo.setMockInitialValues(
      appName: 'Musaic',
      packageName: 'com.deskbtm.musaic',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    final pending = Completer<MusaicAppUpdate?>();
    var checks = 0;
    var idle = false;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: const [
          ...AppLocalizations.localizationsDelegates,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppBottomSheetHost(
          child: HomeSheet(
            icons: const _Icons(),
            isHomeIdleForUpdate: () => idle,
            checkForUpdate: (_) {
              checks++;
              return pending.future;
            },
            child: const ColoredBox(color: Colors.black),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(checks, 1);

    await tester.drag(capsule, const Offset(0, -150));
    await tester.pumpAndSettle();
    final sheet = DeskBottomSheet.of(tester.element(find.byType(HomeSheet)));
    sheet.topSheetController!.expand();
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, '关于 Musaic'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, '版本'));
    await tester.pump();
    expect(checks, 1);
    idle = true;
    pending.complete((version: '1.2.1', available: true));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));

    final dialog = find.byType(AppAlertDialog);
    expect(find.widgetWithText(SettingsPage, '关于 Musaic'), findsOneWidget);
    expect(dialog, findsNothing);
    await tester.tap(find.byType(AppNavigationBackButton));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(sheet.isPresented, isTrue);
    expect(dialog, findsNothing);
    idle = false;
    sheet.dismiss();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(dialog, findsNothing);

    idle = true;
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(sheet.isPresented, isFalse);
    expect(find.byType(SettingsPage), findsNothing);
    expect(find.widgetWithText(AppAlertDialog, '发现更新'), findsOneWidget);
    expect(
      find.descendant(of: dialog, matching: find.text('v1.2.1')),
      findsOneWidget,
    );
    final view = find.widgetWithText(TextButton, '查看');
    expect(tester.widget<TextButton>(view).onPressed, isNull);
    await tester.tap(find.widgetWithText(TextButton, '忽略更新'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    expect(dialog, findsNothing);
    expect(checks, 1);
  });

  testWidgets('ignored updates stay hidden after relaunch by version', (
    tester,
  ) async {
    PackageInfo.setMockInitialValues(
      appName: 'Musaic',
      packageName: 'com.deskbtm.musaic',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    Future<void> launch(String latest) async {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AppBottomSheetHost(
            child: HomeSheet(
              icons: const _Icons(),
              isHomeIdleForUpdate: () => true,
              checkForUpdate: (_) async => (version: latest, available: true),
              child: const ColoredBox(color: Colors.black),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
    }

    final prompt = find.byType(AppAlertDialog);
    final ignore = find.widgetWithText(TextButton, 'Ignore update');
    await launch('1.2.1');
    expect(find.widgetWithText(AppAlertDialog, 'v1.2.1'), findsOneWidget);
    await tester.tap(ignore);
    await tester.pumpAndSettle();
    expect(prompt, findsNothing);

    await launch('1.2.1');
    expect(prompt, findsNothing);

    await launch('1.2.2');
    expect(find.widgetWithText(AppAlertDialog, 'v1.2.2'), findsOneWidget);
    await tester.tap(ignore);
    await tester.pumpAndSettle();

    await launch('1.2.1');
    expect(prompt, findsNothing);
  });

  testWidgets('About opens its detail pages and uses the settings routes', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final wizard = UsageGuidePreference();
    await wizard.hide();
    wizard.dispose();
    PackageInfo.setMockInitialValues(
      appName: 'Musaic',
      packageName: 'com.deskbtm.musaic',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
    late Future<MusaicAppUpdate?> Function() checkRelease;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppBottomSheetHost(
          child: HomeSheet(
            icons: const _Icons(),
            checkForUpdate: (_) => checkRelease(),
            child: const ColoredBox(color: Colors.black),
          ),
        ),
      ),
    );
    await tester.drag(capsule, const Offset(0, -150));
    await tester.pumpAndSettle();
    final sheet = DeskBottomSheet.of(tester.element(find.byType(HomeSheet)));
    sheet.topSheetController!.expand();
    await tester.pumpAndSettle();
    expect(find.text('About & help'), findsOneWidget);
    final aboutEntry = find.widgetWithText(ListTile, 'About Musaic');
    final entryArrow = tester.widget<Icon>(
      find.descendant(
        of: aboutEntry,
        matching: find.byIcon(PhosphorIcons.caretUp),
      ),
    );
    expect(entryArrow.size, 12);
    expect(find.byType(SettingsPage), findsNothing);

    await tester.tap(aboutEntry);
    await tester.pumpAndSettle();
    final about = find.byWidgetPredicate(
      (widget) => widget is SettingsPage && widget.title == 'About Musaic',
    );
    expect(about, findsOneWidget);
    final copyright = find.text('© ${DateTime.now().year} deskbtm');
    expect(tester.widget<Text>(copyright).style?.color, Colors.white38);
    expect(tester.getCenter(copyright).dx, tester.getCenter(about).dx);
    expect(
      tester.getBottomRight(about).dy - tester.getBottomRight(copyright).dy,
      24,
    );
    expect(
      find.byIcon(PhosphorIcons.caretDownBold).hitTestable(),
      findsOneWidget,
    );
    final back = find.descendant(
      of: about,
      matching: find.byType(AppNavigationBackButton),
    );
    final circle = find.descendant(
      of: back,
      matching: find.byType(DecoratedBox),
    );
    expect(tester.getSize(circle), const Size.square(22));
    expect(
      tester.widget<DecoratedBox>(circle).decoration,
      const BoxDecoration(
        color: AppColors.settingsAccent,
        shape: BoxShape.circle,
      ),
    );
    expect(tester.getSize(back).width, greaterThanOrEqualTo(44));
    final aboutRows = tester.widgetList<ListTile>(
      find.descendant(of: about, matching: find.byType(ListTile)),
    );
    expect(aboutRows.map((row) => row.leading), everyElement(isNull));
    final versionLabel = find.text('Version');
    final versionValue = find.text('1.0.0 (1)');
    expect(tester.getTopLeft(versionLabel).dx, 28);
    expect(tester.getTopLeft(circle).dx, tester.getTopLeft(versionLabel).dx);
    expect(
      tester.getSize(about).width - tester.getTopRight(versionValue).dx,
      28,
    );
    expect(
      tester.getTopLeft(versionValue).dx,
      greaterThan(tester.getTopRight(versionLabel).dx),
    );
    final detailArrows = tester.widgetList<Icon>(
      find.descendant(
        of: about,
        matching: find.byIcon(PhosphorIcons.caretLeft),
      ),
    );
    expect(detailArrows.map((icon) => icon.size), [12, 12, 12]);

    for (final (status, version, message) in [
      (404, '', 'There are no public releases yet.'),
      (200, '1.0.0+1', 'You’re up to date.'),
      (503, '', 'Couldn’t check for updates. Try again later.'),
    ]) {
      final pending = status == 404 ? Completer<MusaicAppUpdate?>() : null;
      checkRelease = () async {
        if (pending != null) return pending.future;
        if (status != 200) throw StateError('Release check failed');
        return (version: version, available: false);
      };
      await tester.tap(find.widgetWithText(ListTile, 'Version'));
      final loader = find.byType(ThinkingOrb);
      if (pending != null) {
        await tester.pump();
        final orb = tester.widget<ThinkingOrb>(loader);
        expect(orb.state, ThinkingOrbState.working);
        expect(orb.size, ThinkingOrbSize.inline);
        expect(
          tester.getTopLeft(loader).dx,
          greaterThan(tester.getTopRight(versionValue).dx),
        );
        pending.complete(null);
      }
      await tester.pumpAndSettle();
      expect(loader, findsNothing);
      expect(find.text(message), findsOneWidget);
      expect(find.byType(AppAlertDialog), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    }

    for (final (item, path) in [
      ('Privacy policy', '/privacy-policy.html'),
      ('Terms of Service', '/terms-of-service.html'),
      ('What’s New', null),
    ]) {
      final detail = find.byWidgetPredicate(
        (widget) => widget is SettingsPage && widget.title == item,
      );
      final width = tester.getSize(about).width;
      await tester.tap(find.widgetWithText(ListTile, item));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 140));
      expect(tester.getTopLeft(about).dx, inExclusiveRange(-width, 0));
      expect(tester.getTopLeft(detail).dx, inExclusiveRange(0, width));
      expect(
        tester.getTopLeft(detail).dx - tester.getTopLeft(about).dx,
        closeTo(width, 0.01),
      );
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(detail), Offset.zero);
      if (path == null) {
        final body = tester.getRect(
          find.descendant(of: detail, matching: find.byType(SelectableText)),
        );
        expect(body.left, 28);
        expect(width - body.right, 28);
      } else {
        final document = find.descendant(
          of: detail,
          matching: find.byType(LegalDocumentView),
        );
        expect(
          tester.widget<LegalDocumentView>(document).url,
          Uri.https('indiebase-musaic.deskbtm.workers.dev', path, {
            'lang': 'en',
          }),
        );
        expect(tester.getSize(document).height, greaterThan(700));
        final outerScroll = find.descendant(
          of: detail,
          matching: find.byType(Scrollable),
        );
        final position = tester.state<ScrollableState>(outerScroll).position;
        expect(position.maxScrollExtent, 0);
        expect(position.physics.shouldAcceptUserOffset(position), isFalse);
      }
      expect(
        find.byIcon(PhosphorIcons.caretLeftBold).hitTestable(),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Back').hitTestable());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 140));
      expect(tester.getTopLeft(about).dx, inExclusiveRange(-width, 0));
      expect(tester.getTopLeft(detail).dx, inExclusiveRange(0, width));
      await tester.pumpAndSettle();
      expect(detail, findsNothing);
      expect(tester.getTopLeft(about), Offset.zero);
    }

    await tester.tap(find.widgetWithText(ListTile, 'What’s New'));
    await tester.pumpAndSettle();
    final detail = find.byWidgetPredicate(
      (widget) => widget is SettingsPage && widget.title == 'What’s New',
    );
    final width = tester.getSize(detail).width;

    Future<TestGesture> swipeBack(double distance) async {
      final gesture = await tester.startGesture(const Offset(150, 220));
      await gesture.moveBy(Offset(distance, 0));
      await tester.pump();
      expect(tester.getTopLeft(detail).dx, closeTo(distance, 2));
      expect(tester.getTopLeft(about).dx, closeTo(distance - width, 2));
      expect(tester.getTopLeft(detail).dy, 0);
      return gesture;
    }

    final shortSwipe = await swipeBack(width * 0.15);
    await shortSwipe.moveBy(Offset(-width * 0.05, 0));
    await tester.pump();
    expect(tester.getTopLeft(detail).dx, closeTo(width * 0.10, 2));
    await shortSwipe.up();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(detail), Offset.zero);

    final canceledSwipe = await swipeBack(width * 0.30);
    await canceledSwipe.cancel();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(detail), Offset.zero);

    final completedSwipe = await swipeBack(width * 0.30);
    await completedSwipe.up();
    await tester.pumpAndSettle();
    expect(detail, findsNothing);
    expect(tester.getTopLeft(about), Offset.zero);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'handle fades after idle, wakes on touch, stays hidden in CoverFlow',
    (tester) async {
      Widget app(bool enabled) => MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppBottomSheetHost(
          child: HomeSheet(
            enabled: enabled,
            icons: const _Icons(),
            child: const ColoredBox(color: Colors.black),
          ),
        ),
      );
      final opacity = find.descendant(
        of: capsule,
        matching: find.byType(Opacity),
      );
      final backdrop = find.descendant(
        of: capsule,
        matching: find.byType(BackdropFilter),
      );
      DecorationImage? noise() {
        final surface =
            tester.widget<BackdropFilter>(backdrop).child! as DecoratedBox;
        return (surface.decoration as ShapeDecoration).image;
      }

      await tester.pumpWidget(app(true));
      expect(tester.widget<Opacity>(opacity).opacity, 1);
      expect(noise()?.image, const AssetImage(appDialogNoiseAsset));
      final noiseOpacity = noise()!.opacity;
      expect(noiseOpacity, 0.08);
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.widget<Opacity>(opacity).opacity, 1);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.widget<Opacity>(opacity).opacity, closeTo(0.5, 0.01));
      expect(noise()?.opacity, closeTo(noiseOpacity / 2, 0.001));
      expect(tester.widget<BackdropFilter>(backdrop).enabled, isTrue);
      expect(find.ancestor(of: backdrop, matching: opacity), findsNothing);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.widget<Opacity>(opacity).opacity, 0);
      expect(noise(), isNull);
      expect(tester.widget<BackdropFilter>(backdrop).enabled, isFalse);
      await tester.tapAt(const Offset(100, 100));
      await tester.pumpAndSettle();
      expect(tester.widget<Opacity>(opacity).opacity, 1);
      await tester.pumpWidget(app(false));
      await tester.tapAt(const Offset(100, 100));
      await tester.pump();
      expect(capsule, findsNothing);
      await tester.pumpWidget(app(true));
      expect(tester.widget<Opacity>(opacity).opacity, 0);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.widget<Opacity>(opacity).opacity, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('capsule controls playback without extending its hit area', (
    tester,
  ) async {
    await UsageGuidePreference.markIntroSeen(UsageGuideIntro.playback);
    final playback = AlbumPlayback();
    addTearDown(playback.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppBottomSheetHost(
          child: HomeSheet(
            playback: playback,
            icons: const _Icons(),
            child: const ColoredBox(color: Colors.black),
          ),
        ),
      ),
    );
    final sheet = DeskBottomSheet.of(tester.element(find.byType(HomeSheet)));
    expect(find.text('Not playing'), findsOneWidget);
    playback.toggle('demo', 'Demo', artist: 'Demo artist');
    await tester.pump();
    expect(find.text('Demo'), findsOneWidget);
    expect(find.text('Demo artist'), findsOneWidget);
    final rect = tester.getRect(capsule);
    await tester.tapAt(rect.topLeft + const Offset(1, 1));
    await tester.tapAt(rect.bottomCenter + const Offset(0, 1));
    expect(sheet.isPresented, isFalse);
    await tester.tap(find.byTooltip('Pause'));
    await tester.pump();
    expect(playback.playing, isFalse);
    expect(sheet.isPresented, isFalse);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Play').hitTestable(), findsNothing);
    await tester.tapAt(const Offset(100, 100));
    await tester.pumpAndSettle();
    final playButton = find.byTooltip('Play').hitTestable();
    expect(playButton, findsOneWidget);
    await tester.tap(playButton);
    await tester.pump();
    expect(playback.playing, isTrue);
    await tester.tap(find.text('Demo'));
    await tester.pumpAndSettle();
    expect(sheet.isPresented, isFalse);

    final labels = find.descendant(of: capsule, matching: find.byType(Text));
    for (final artist in [
      null,
      '  ',
      ' UnKnOwN ',
      '<unknown>',
      'Unknown Artist',
    ]) {
      playback.toggle('song', 'Song', artist: artist);
      await tester.pump();
      expect(find.text('Song'), findsOneWidget);
      expect(labels, findsOneWidget);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('capsule shows drag feedback without a provider track', (
    tester,
  ) async {
    final playback = AlbumPlayback();
    addTearDown(playback.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppBottomSheetHost(
          child: HomeSheet(playback: playback, child: const SizedBox.expand()),
        ),
      ),
    );
    await tester.pump();

    for (final (dx, skip, seek) in [
      (56.0, PhosphorIcons.skipForwardFill, PhosphorIcons.fastForwardFill),
      (-56.0, PhosphorIcons.skipBackFill, PhosphorIcons.rewindFill),
    ]) {
      if (dx < 0) {
        playback.toggle('demo', 'Demo');
        await tester.pump();
      }
      final idleIcon = playback.playing
          ? PhosphorIcons.pauseFill
          : PhosphorIcons.playFill;
      final pull = await tester.startGesture(tester.getCenter(capsule));
      await pull.moveBy(Offset(dx, 0));
      await tester.pump();
      expect(find.widgetWithIcon(IconButton, skip), findsOneWidget);
      expect(find.byIcon(idleIcon), findsNothing);
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.widgetWithIcon(IconButton, seek), findsOneWidget);
      await pull.up();
      await tester.pumpAndSettle();
      expect(find.byIcon(seek), findsNothing);
      expect(find.widgetWithIcon(IconButton, idleIcon), findsOneWidget);
    }
  });

  testWidgets('Xerox flips its wordmark and fades in the paper colors', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final xeroxEnabled = ValueNotifier(false);
    addTearDown(xeroxEnabled.dispose);
    final modeChanges = <({bool enabled, bool homeCurrent, int sheets})>[];
    final togglePositions = <double>[];
    late final ModalRoute<dynamic> homeRoute;
    late final DeskBottomSheet sheet;
    late final ValueNotifier<double> sheetPosition;
    final palette = ValueNotifier(XeroxPalette.original);
    addTearDown(palette.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppBottomSheetHost(
          child: HomeSheet(
            icons: const _Icons(),
            xeroxEnabled: xeroxEnabled,
            xeroxPalettePicker: XeroxPalettePicker(
              selection: palette,
              onChanged: (value) => palette.value = value,
            ),
            onXeroxChanged: (enabled) {
              if (sheet.isPresented) togglePositions.add(sheetPosition.value);
              modeChanges.add((
                enabled: enabled,
                homeCurrent: homeRoute.isCurrent,
                sheets: sheet.presentedSheetCount,
              ));
              xeroxEnabled.value = enabled;
            },
            child: const ColoredBox(color: Colors.black),
          ),
        ),
      ),
    );

    final home = tester.element(find.byType(HomeSheet));
    homeRoute = ModalRoute.of(home)!;
    sheet = DeskBottomSheet.of(home);
    final size = tester.getSize(find.byType(HomeSheet));
    final gesture = await tester.startGesture(tester.getCenter(capsule));
    await gesture.moveBy(const Offset(0, -25));
    await gesture.moveBy(const Offset(0, -50));
    await gesture.moveBy(const Offset(0, -75));
    await gesture.up();
    await tester.pumpAndSettle();

    sheetPosition = BottomSheetContent.of(
      tester.element(find.byType(SettingsSheet)),
    ).animatedPosition;
    final firstDetentTop = sheetPosition.value;
    sheet.topSheetController!.expand();
    await tester.pumpAndSettle();
    final originalTop = sheetPosition.value;
    final originalContentTop = tester.getTopLeft(find.byType(SettingsSheet)).dy;

    final toggle = find.byKey(const ValueKey('xerox-toggle'));
    expect(toggle, findsOneWidget);
    final wordmark = find.descendant(of: toggle, matching: find.byType(Image));
    expect(tester.widget<Image>(wordmark).semanticLabel, 'Xerox');
    expect(tester.widget<Image>(wordmark).color, Colors.white);
    expect(tester.getSize(wordmark).height, 22);
    expect(tester.getCenter(wordmark).dy, tester.getCenter(toggle).dy);
    final toggleTheme = Theme.of(tester.element(toggle));
    expect(toggleTheme.splashFactory, NoSplash.splashFactory);
    expect(toggleTheme.highlightColor, Colors.transparent);
    expect(
      tester.getSize(toggle).height,
      tester.getSize(find.widgetWithText(ListTile, 'Musaic Pro')).height - 4,
    );
    final appearance = find.text('Appearance & display');
    final appIcon = find.widgetWithText(ListTile, 'App icon');
    expect(
      tester.getTopLeft(toggle).dy,
      lessThan(tester.getTopLeft(appearance).dy),
    );
    final feedback = Theme.of(tester.element(appIcon));
    expect(feedback.splashFactory, InkRipple.splashFactory);
    expect(feedback.splashColor, Colors.white.withValues(alpha: 0.10));
    expect(feedback.highlightColor, Colors.white.withValues(alpha: 0.10));
    await tester.tap(appIcon);
    expect(sheetPosition.value, originalTop);
    await tester.pump();
    expect(
      tester.getTopLeft(find.byType(SettingsSheet)).dy,
      originalContentTop,
    );
    await tester.pump();

    final page = find.byType(SettingsPage);
    final pageDistance = size.height - originalTop;
    expect(tester.getTopLeft(page), Offset(0, size.height));
    await tester.pump(const Duration(milliseconds: 120));
    expect(sheetPosition.value, inExclusiveRange(-pageDistance, originalTop));
    expect(
      tester.getTopLeft(page).dy - sheetPosition.value,
      closeTo(pageDistance, 0.1),
    );
    await tester.pumpAndSettle();
    expect(sheetPosition.value, closeTo(-pageDistance, 0.1));
    expect(tester.getRect(page), Offset.zero & size);

    expect(find.descendant(of: page, matching: toggle), findsNothing);
    expect(
      find.descendant(of: page, matching: find.text('App icon')),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(sheetPosition.value, inExclusiveRange(-pageDistance, originalTop));
    expect(
      tester.getTopLeft(page).dy - sheetPosition.value,
      closeTo(pageDistance, 0.1),
    );
    await tester.pumpAndSettle();
    expect(sheetPosition.value, originalTop);
    expect(page, findsNothing);
    expect(sheet.isPresented, isTrue);

    expect(tester.widget<ListTile>(toggle).selected, isFalse);
    final picker = find.byType(XeroxPalettePicker);
    final pickerFade = find
        .ancestor(of: picker, matching: find.byType(FadeTransition))
        .first;
    expect(picker, findsNothing);
    final sheetId = sheet.topSheetId;

    Future<void> toggleFromExpanded(bool enabled) async {
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      final previousCount = modeChanges.length;
      final wordmarkLeft = tester.getTopLeft(wordmark).dx;
      final wordmarkRight = tester.getTopRight(wordmark).dx;
      final rowSize = tester.getSize(toggle);
      final previousColor = enabled ? Colors.white : AppColors.settingsAccent;
      final nextColor = enabled ? AppColors.settingsAccent : Colors.white;
      await tester.tap(toggle);
      await tester.pump();
      expect(tester.widget<Image>(wordmark).color, previousColor);
      expect(tester.widget<ListTile>(toggle).selected, enabled);
      expect(dotIn(toggle), findsNothing);
      expect(xeroxEnabled.value, !enabled);
      await tester.pump(const Duration(milliseconds: 120));
      expect(
        sheetPosition.value,
        inExclusiveRange(originalTop, firstDetentTop),
      );
      expect(modeChanges, hasLength(previousCount));
      expect(tester.getTopLeft(wordmark).dx, closeTo(wordmarkLeft, 0.01));
      expect(tester.getTopRight(wordmark).dx, lessThan(wordmarkRight));
      expect(tester.getSize(toggle), rowSize);
      expect(tester.widget<Image>(wordmark).color, previousColor);
      await tester.pump(const Duration(milliseconds: 160));
      expect(tester.getTopRight(wordmark).dx, lessThan(wordmarkRight));
      expect(tester.widget<Image>(wordmark).color, nextColor);
      if (enabled) {
        for (var frame = 0; frame < 40 && !xeroxEnabled.value; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pump();
        expect(tester.widget<FadeTransition>(pickerFade).opacity.value, 0);
        await tester.pump(const Duration(milliseconds: 100));
        expect(
          tester.widget<FadeTransition>(pickerFade).opacity.value,
          inExclusiveRange(0, 1),
        );
      }
      await tester.pumpAndSettle();
      if (enabled) {
        expect(tester.widget<FadeTransition>(pickerFade).opacity.value, 1);
      } else {
        expect(picker, findsNothing);
      }
      expect(tester.getTopRight(wordmark).dx, closeTo(wordmarkRight, 0.01));
      expect(modeChanges, hasLength(previousCount + 1));
      expect(modeChanges.last, (
        enabled: enabled,
        homeCurrent: true,
        sheets: 1,
      ));
      expect(togglePositions.last, closeTo(firstDetentTop, 0.1));
      expect(xeroxEnabled.value, enabled);
      expect(sheet.topSheetId, sheetId);
    }

    await toggleFromExpanded(true);
    sheet.topSheetController!.expand();
    await tester.pumpAndSettle();

    Future<void> reopenSettings() async {
      await tester.drag(capsule, const Offset(0, -140));
      await tester.pumpAndSettle();
      sheet.topSheetController!.expand();
      await tester.pumpAndSettle();
    }

    expect(tester.widget<ListTile>(toggle).selected, isTrue);
    expect(tester.widget<Image>(wordmark).color, AppColors.settingsAccent);
    expect(dotIn(toggle), findsNothing);
    final raisedSwatch = find.descendant(
      of: picker,
      matching: find.byKey(const ValueKey('palette-raised-swatch')),
    );
    for (final preset in XeroxPalette.values) {
      final swatch = find.byKey(ValueKey(preset));
      await tester.ensureVisible(swatch);
      final start = tester.getCenter(raisedSwatch);
      final destination = tester.getCenter(swatch);
      await tester.tap(swatch);
      await tester.pump();
      expect(palette.value, preset);
      expect(tester.widget<Semantics>(swatch).properties.selected, isTrue);
      if (start != destination) {
        await tester.pump(const Duration(milliseconds: 80));
        final moving = tester.getCenter(raisedSwatch);
        expect(
          (moving - destination).distance,
          lessThan((start - destination).distance),
        );
        expect(moving, isNot(destination));
      }
      await tester.pump(const Duration(milliseconds: 160));
      expect(tester.getCenter(raisedSwatch), destination);
    }
    await toggleFromExpanded(false);
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pump();
    expect(xeroxEnabled.value, isTrue);
    expect(togglePositions.last, closeTo(firstDetentTop, 0.1));
    final switchOff = tester.widget<ListTile>(toggle).onTap!;
    sheet.present(const SizedBox.expand());
    await tester.pumpAndSettle();
    expect(sheet.presentedSheetCount, 2);
    switchOff();
    await tester.pump();
    expect(modeChanges, hasLength(3));
    await tester.pumpAndSettle();
    expect(modeChanges, [
      (enabled: true, homeCurrent: true, sheets: 1),
      (enabled: false, homeCurrent: true, sheets: 1),
      (enabled: true, homeCurrent: true, sheets: 1),
      (enabled: false, homeCurrent: true, sheets: 0),
    ]);
    expect(xeroxEnabled.value, isFalse);
    expect(page, findsNothing);
    expect(sheet.isPresented, isFalse);

    await reopenSettings();
    expect(tester.widget<ListTile>(toggle).selected, isFalse);
    expect(picker, findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'settings requires a deliberate pull starting at the top to return',
    (tester) async {
      const viewport = Size(320, 360);
      await tester.binding.setSurfaceSize(viewport);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AppBottomSheetHost(
            child: HomeSheet(icons: _Icons(), child: SizedBox.expand()),
          ),
        ),
      );
      final sheet = DeskBottomSheet.of(tester.element(find.byType(HomeSheet)));
      await tester.drag(capsule, const Offset(0, -140));
      await tester.pumpAndSettle();
      sheet.topSheetController!.expand();
      await tester.pumpAndSettle();
      final sheetPosition = BottomSheetContent.of(
        tester.element(find.byType(SettingsSheet)),
      ).animatedPosition;
      final originalTop = sheetPosition.value;
      final appIcon = find.widgetWithText(ListTile, 'App icon');
      await tester.ensureVisible(appIcon);
      await tester.tap(appIcon);
      await tester.pumpAndSettle();
      final coveredSheetTop = sheetPosition.value;

      final page = find.byType(SettingsPage);
      final scrollable = find.descendant(
        of: page,
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(scrollable).position;
      final initialScroll = position.maxScrollExtent.clamp(0.0, 80.0);
      expect(initialScroll, greaterThan(30));
      position.jumpTo(initialScroll);
      await tester.pump();
      final pull = await tester.startGesture(const Offset(160, 160));
      await pull.moveBy(const Offset(0, 25));
      await pull.moveBy(const Offset(0, 30));
      await tester.pump();
      expect(position.pixels, inExclusiveRange(0, initialScroll));
      expect(tester.getTopLeft(page).dy, 0);

      await pull.moveBy(Offset(0, position.pixels + 100));
      await tester.pump();
      expect(position.pixels, 0);
      expect(tester.getTopLeft(page).dy, 0);
      expect(sheetPosition.value, coveredSheetTop);
      await pull.up();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(page).dy, 0);

      for (var attempt = 0; attempt < 2; attempt++) {
        final shortPull = await tester.startGesture(const Offset(160, 160));
        await shortPull.moveBy(const Offset(0, 25));
        await shortPull.moveBy(const Offset(0, 12));
        await tester.pump();
        expect(tester.getTopLeft(page).dy, 0);
        expect(sheetPosition.value, coveredSheetTop);
        await shortPull.up();
        await tester.pumpAndSettle();
      }

      Future<TestGesture> pullPastThreshold() async {
        final gesture = await tester.startGesture(const Offset(160, 160));
        await gesture.moveBy(const Offset(0, 25));
        await gesture.moveBy(const Offset(0, 15));
        await tester.pump();
        expect(tester.getTopLeft(page).dy, 0);
        await gesture.moveBy(const Offset(0, 130));
        await tester.pump();
        expect(tester.getTopLeft(page).dy, inInclusiveRange(103, 132));
        expect(
          tester.getTopLeft(page).dy - sheetPosition.value,
          closeTo(viewport.height - originalTop, 0.01),
        );
        return gesture;
      }

      final reversed = await pullPastThreshold();
      final pullDistance = tester.getTopLeft(page).dy;
      await reversed.moveBy(const Offset(0, -100));
      await tester.pump();
      expect(position.pixels, 0);
      expect(tester.getTopLeft(page).dy, closeTo(pullDistance - 100, 2));
      await reversed.up();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(page).dy, 0);

      final interrupted = await pullPastThreshold();
      await interrupted.cancel();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(page).dy, 0);

      final commit = await pullPastThreshold();
      await commit.up();
      await tester.pumpAndSettle();
      expect(page, findsNothing);
      expect(sheetPosition.value, originalTop);
      expect(appIcon, findsOneWidget);
      expect(sheet.isPresented, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  testWidgets('source picker fades out in place over the empty canvas', (
    tester,
  ) async {
    addTearDown(tester.pump);
    final sources = MusicSourceController()..catalog.value = const [];
    addTearDown(sources.dispose);
    const canvasKey = ValueKey('source-switch-canvas');
    var sourceSelectionStarted = false;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppBottomSheetHost(
          child: HomeSheet(
            icons: const _Icons(),
            sources: sources,
            fadeSourcePickerOnSelection: true,
            onSourceSelection: (select) async {
              sourceSelectionStarted = true;
              await select();
            },
            child: const SizedBox.expand(key: canvasKey),
          ),
        ),
      ),
    );
    await tester.drag(capsule, const Offset(0, -140));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Music source'));
    await tester.tap(find.text('Music source'));
    await tester.pumpAndSettle();
    final page = find.byType(SettingsPage);
    final home = find.byKey(canvasKey);
    final mock = find.byKey(const ValueKey('music-source-mock'));
    await tester.ensureVisible(mock);
    await tester.tap(mock);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 210));
    expect(tester.getTopLeft(page), Offset.zero);
    expect(tester.getTopLeft(home), Offset.zero);
    final fade = find.ancestor(of: page, matching: find.byType(FadeTransition));
    expect(
      tester.widget<FadeTransition>(fade).opacity.value,
      inExclusiveRange(0, 1),
    );
    expect(sourceSelectionStarted, isFalse);
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    await tester.pump(const Duration(milliseconds: 350));
    expect(sourceSelectionStarted, isTrue);
  });

  testWidgets('settings open directly and keep the demo last in Music source', (
    tester,
  ) async {
    // Drain font notifications queued while the test tree is torn down.
    addTearDown(tester.pump);
    await tester.binding.setSurfaceSize(const Size(360, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final sources = MusicSourceController();
    final colors = AlbumColorFamilyIndex()
      ..register({
        'asset': 'assets/albums/02_rooms_without_echo.jpg',
        'title': 'Album',
      }, Colors.red);
    final colorEnabled = ValueNotifier(false);
    final selectedFamily = ValueNotifier<AlbumColorFamily?>(null);
    const homeKey = ValueKey('source-switch-home');
    var sourceSelectionStarted = false;
    addTearDown(sources.dispose);
    addTearDown(colors.dispose);
    addTearDown(colorEnabled.dispose);
    addTearDown(selectedFamily.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppBottomSheetHost(
          child: HomeSheet(
            icons: const _Icons(),
            sources: sources,
            colorIndex: colors,
            colorOrganizeEnabled: colorEnabled,
            selectedColorFamily: selectedFamily,
            onColorOrganizeChanged: (enabled) => colorEnabled.value = enabled,
            onColorFamilySelected: (family) => selectedFamily.value = family,
            onSourceSelection: (select) async {
              final context = tester.element(find.byType(HomeSheet));
              expect(DeskBottomSheet.of(context).isPresented, isFalse);
              expect(find.byType(SettingsPage), findsNothing);
              sourceSelectionStarted = true;
              await select();
            },
            child: const SizedBox.expand(key: homeKey),
          ),
        ),
      ),
    );

    await tester.drag(capsule, const Offset(0, -140));
    await tester.pumpAndSettle();
    final appleMusic = find.byKey(const ValueKey('music-source-apple-music'));
    final mock = find.byKey(const ValueKey('music-source-mock'));
    final colorToggle = find.byKey(
      const ValueKey('album-color-organize-toggle'),
    );
    expect(mock, findsNothing);
    expect(colorToggle, findsNothing);
    expect(appleMusic, findsNothing);
    expect(find.text('Local music'), findsNothing);
    expect(find.byType(TabBar), findsNothing);

    final music = find.widgetWithText(ListTile, 'Music');
    await tester.ensureVisible(music);
    await tester.tap(music);
    await tester.pumpAndSettle();
    expect(
      tester.widget<SettingsPage>(find.byType(SettingsPage)).title,
      'Music',
    );
    expect(find.text('Albums'), findsOneWidget);
    expect(find.text('Organize albums by color'), findsOneWidget);
    expect(tester.widget<SwitchListTile>(colorToggle).secondary, isNull);
    await tester.tap(colorToggle);
    await tester.pumpAndSettle();
    expect(colorEnabled.value, isTrue);
    final family = colors.availableFamilies.single;
    await tester.tap(find.byKey(ValueKey<AlbumColorFamily?>(family)));
    await tester.pumpAndSettle();
    expect(selectedFamily.value, family);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(colorToggle, findsNothing);

    await tester.ensureVisible(find.text('Music source'));
    final sourceIconSize = tester.getSize(find.byIcon(PhosphorIcons.rss));
    await tester.tap(find.text('Music source'));
    await tester.pumpAndSettle();
    final page = find.byType(SettingsPage);
    final local = find.byKey(const ValueKey('music-source-local'));
    final audius = find.byKey(const ValueKey('music-source-audius'));
    expect(
      tester.getSize(find.descendant(of: audius, matching: find.byType(Image))),
      sourceIconSize,
    );
    expect(find.text('Demo collection'), findsOneWidget);
    final demoTitle = find.descendant(
      of: find.descendant(of: mock, matching: find.byType(Text)),
      matching: find.byType(RichText),
    );
    expect(tester.widget<RichText>(demoTitle).text.style?.fontSize, 16);
    expectDotAligned(
      tester,
      mock,
      find.descendant(of: mock, matching: find.byType(Text)),
    );
    final demoHeading = find.descendant(of: page, matching: find.text('Demo'));
    final demoIcon = find.descendant(
      of: mock,
      matching: find.byIcon(PhosphorIcons.headphones),
    );
    expect(demoIcon, findsOneWidget);
    expect(tester.getSize(demoIcon), sourceIconSize);
    expect(tester.widget<Text>(demoHeading).style?.fontSize, 13);
    expect(tester.getTopLeft(mock).dx, tester.getTopLeft(page).dx);
    expect(tester.getTopLeft(demoHeading).dx, tester.getTopLeft(demoIcon).dx);
    expect(
      tester.getTopLeft(demoHeading).dy,
      greaterThan(tester.getBottomLeft(local).dy),
    );
    expect(find.text('On this device'), findsOneWidget);
    expect(find.text('Local music'), findsOneWidget);
    expect(find.text('Apple Music'), findsOneWidget);
    final localTitle = find.descendant(
      of: find.text('Local music'),
      matching: find.byType(RichText),
    );
    expect(tester.widget<RichText>(localTitle).text.style?.fontSize, 16);
    final appleMusicTile = tester.widget<ListTile>(appleMusic);
    expect(appleMusicTile.enabled, isTrue);
    expect(appleMusicTile.onTap, isNotNull);
    final appleMusicIcon = tester.widget<Icon>(
      find.descendant(
        of: appleMusic,
        matching: find.byIcon(PhosphorIcons.appleLogoFill),
      ),
    );
    expect(appleMusicIcon.color, Colors.white);
    await tester.tap(appleMusic);
    await tester.pumpAndSettle();
    expect(page, findsOneWidget);
    expect(sources.catalog.value, isNull);
    expect(sources.provider, isNull);

    sources.localSelected.value = true;
    sources.catalog.value = const [];
    await tester.pumpAndSettle();
    expectDotAligned(
      tester,
      find.byKey(const ValueKey('music-source-local')),
      find.text('Local music'),
    );
    sources.localSelected.value = false;
    sources.catalog.value = null;
    await tester.pumpAndSettle();

    final lowerPull = await tester.startGesture(const Offset(180, 650));
    await lowerPull.moveBy(const Offset(0, 24));
    await tester.pump();
    expect(tester.getTopLeft(page).dy, 0);
    await lowerPull.moveBy(const Offset(0, 255));
    await tester.pump();
    expect(tester.getTopLeft(page).dy, inInclusiveRange(213, 241));
    await lowerPull.up();
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    await tester.tap(find.text('Music source'));
    await tester.pumpAndSettle();

    final headerPull = await tester.startGesture(const Offset(180, 28));
    await headerPull.moveBy(const Offset(0, 24));
    await tester.pump();
    expect(tester.getTopLeft(page).dy, 0);
    await headerPull.moveBy(const Offset(0, 60));
    await tester.pump();
    expect(tester.getTopLeft(page).dy, inInclusiveRange(18, 46));
    await headerPull.up();
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(page).dy, 0);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(page, findsNothing);
    expect(find.byType(TabBar), findsNothing);
    expect(find.text('Music source'), findsOneWidget);
    await tester.tap(find.text('Music source'));
    await tester.pumpAndSettle();
    sources.localSelected.value = true;
    sources.catalog.value = const [];
    await tester.pumpAndSettle();
    expect(tester.widget<ListTile>(mock).selected, isFalse);
    await tester.ensureVisible(mock);
    await tester.tap(mock);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 210));
    final home = find.byKey(homeKey);
    expect(tester.getTopLeft(page).dy, lessThan(0));
    expect(tester.getTopLeft(home).dy, greaterThan(0));
    expect(
      tester.getBottomLeft(page).dy,
      closeTo(tester.getTopLeft(home).dy, 1),
    );
    expect(find.byType(SettingsSheet), findsNothing);
    expect(sourceSelectionStarted, isFalse);
    await tester.pumpAndSettle(const Duration(milliseconds: 10));
    expect(tester.getTopLeft(home).dy, 0);
    expect(sourceSelectionStarted, isFalse);
    await tester.pump(const Duration(milliseconds: 300));
    expect(sourceSelectionStarted, isFalse);
    await tester.pump(const Duration(milliseconds: 100));
    expect(sourceSelectionStarted, isTrue);
    await tester.pumpAndSettle();
    expect(sources.catalog.value, isNull);
    expect(sources.localSelected.value, isFalse);
    expect(find.byType(SettingsSheet), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'settings can be dragged closed after scrolling and expanding',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 900);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: AppBottomSheetHost(
            child: HomeSheet(icons: _Icons(), child: SizedBox.expand()),
          ),
        ),
      );

      await tester.drag(capsule, const Offset(0, -140));
      await tester.pumpAndSettle();
      final sheet = DeskBottomSheet.of(tester.element(find.byType(HomeSheet)));
      final handle = find.byType(BottomSheetHandle);
      final settings = find.byType(BottomSheetScrollView);
      final scrollable = find.descendant(
        of: settings,
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(scrollable).position;
      final index = BottomSheetContent.of(tester.element(handle)).animatedIndex;
      expect(index.value, 0);

      await tester.drag(settings, const Offset(0, -80));
      await tester.pumpAndSettle();
      final scrolled = position.pixels;
      expect(scrolled, greaterThan(0));
      expect(index.value, 0);

      await tester.drag(handle, const Offset(0, -260));
      await tester.pumpAndSettle();
      expect(index.value, 1);
      expect(
        position.pixels,
        closeTo(
          scrolled.clamp(position.minScrollExtent, position.maxScrollExtent),
          0.01,
        ),
      );
      position.jumpTo(position.minScrollExtent);
      await tester.pump();

      await tester.dragFrom(
        tester.getTopLeft(settings) + const Offset(150, 32),
        const Offset(0, 260),
      );
      await tester.pumpAndSettle();
      expect(index.value, 0);
      expect(sheet.isPresented, isTrue);

      await tester.dragFrom(
        tester.getTopLeft(settings) + const Offset(150, 32),
        const Offset(0, 180),
      );
      await tester.pumpAndSettle();
      expect(sheet.isPresented, isFalse);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets('dragging the sheet to the bottom restores canvas input', (
    tester,
  ) async {
    const canvasKey = ValueKey('canvas');
    var canvasTaps = 0;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppBottomSheetHost(
          child: HomeSheet(
            icons: const _Icons(),
            child: GestureDetector(
              key: canvasKey,
              behavior: HitTestBehavior.opaque,
              onTap: () => canvasTaps++,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
    final context = tester.element(find.byType(HomeSheet));
    final sheet = DeskBottomSheet.of(context);
    final handle = find.byType(BottomSheetHandle);
    final bottom = MediaQuery.sizeOf(context).height;
    for (final (index, cancel) in [false, true].indexed) {
      await tester.drag(capsule, const Offset(0, -140));
      await tester.pumpAndSettle();
      expect(sheet.isPresented, isTrue);

      final position = BottomSheetContent.of(tester.element(handle))
          .animatedPosition;
      final handleBounds = tester.getRect(handle);
      final start = handleBounds.topCenter + const Offset(0, 2);
      final drag = await tester.startGesture(start);
      await drag.moveBy(const Offset(0, 24));
      final nearlyClosed = bottom - handleBounds.height - 49;
      await drag.moveBy(Offset(0, nearlyClosed - position.value));
      await tester.pump();
      expect(position.value, closeTo(nearlyClosed, 0.1));
      expect(tester.takeException(), isNull);
      await drag.moveTo(Offset(start.dx, bottom - 1));
      await tester.pump();
      expect(bottom - position.value, lessThan(handleBounds.height + 8));
      if (cancel) {
        await drag.cancel();
      } else {
        await drag.up();
      }
      await tester.pumpAndSettle();

      await tester.tapAt(tester.getCenter(find.byKey(canvasKey)));
      expect(canvasTaps, index + 1);
      expect(sheet.isPresented, isFalse);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets(
      'the sheet opens only after releasing a long pull on $platform',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: AppBottomSheetHost(
              child: HomeSheet(icons: _Icons(), child: SizedBox.expand()),
            ),
          ),
        );
        final context = tester.element(find.byType(HomeSheet));
        final sheet = DeskBottomSheet.of(context);
        await tester.fling(capsule, const Offset(0, -55), 1500);
        await tester.pumpAndSettle();
        expect(sheet.isPresented, isFalse);

        final origin = tester.getCenter(capsule);
        final gesture = await tester.startGesture(origin);
        await gesture.moveBy(const Offset(0, -60));
        await tester.pump();
        expect(tester.getCenter(capsule).dy, lessThan(origin.dy - 12));
        expect(sheet.isPresented, isFalse);
        await gesture.moveBy(const Offset(0, -60));
        await tester.pump();
        expect(sheet.isPresented, isFalse);
        await gesture.moveBy(const Offset(0, -20));
        await tester.pump();
        expect(sheet.isPresented, isFalse);
        await gesture.moveBy(const Offset(0, 25));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(sheet.isPresented, isFalse);

        final longPull = await tester.startGesture(origin);
        await longPull.moveBy(const Offset(0, -140));
        await tester.pumpAndSettle();
        expect(sheet.isPresented, isFalse);
        await longPull.up();
        expect(sheet.presentedSheetCount, 1);
        await tester.pumpAndSettle();
        expect(sheet.presentedSheetCount, 1);
        sheet.dismiss();
        await tester.pumpAndSettle();
        expect(sheet.isPresented, isFalse);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }
}

class _Icons extends AppIconService {
  const _Icons();

  @override
  Future<AppIconSnapshot> read() async =>
      (supported: true, current: AppIconChoice.text);
}

class _DiagnosticFilePicker extends FilePickerPlatform {
  String? fileName;
  String? content;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    ValueChanged<FilePickerStatus>? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    expect(mimeType, 'text/plain');
    this.fileName = fileName;
    content = utf8.decode(bytes);
    return Uri.file('/test/$fileName');
  }
}
