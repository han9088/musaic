import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/features/canvas/canvas_perspective_setting.dart';
import 'package:musaic/features/settings/cache_management_settings.dart';
import 'package:musaic/features/settings/desktop_settings_window.dart';
import 'package:musaic/features/settings/legal_document_view.dart';
import 'package:musaic/l10n/generated/app_localizations.dart';
import 'package:musaic/pages/home/home_sheet.dart';
import 'package:musaic/pages/settings/settings_page.dart';
import 'package:musaic/services/app_icon_service.dart';
import 'package:musaic/services/cache_size.dart';
import 'package:musaic/services/music/music_source_controller.dart';
import 'package:musaic/storage/settings/app_language_preference.dart';
import 'package:musaic/storage/settings/canvas_perspective_preference.dart';
import 'package:musaic/ui/dialogs/app_alert_dialog.dart';
import 'package:musaic/ui/theme/app_theme.dart';
import 'package:musaic/ui/widgets/app_navigation_back_button.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:signals_flutter/signals_flutter.dart';

void main() {
  setUp(() {
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
    PackageInfo.setMockInitialValues(
      appName: 'Musaic',
      packageName: 'com.deskbtm.musaic',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  testWidgets('cache management shows and refreshes the cache size', (
    tester,
  ) async {
    var music = 27_400_000;
    var artwork = 12_000_000;
    final requests = <Set<CacheKind>>[];
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        theme: buildSettingsContentTheme(ThemeData.light()),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: CustomScrollView(
            slivers: [
              CacheManagementSettings(
                loadCacheSizes: () async => (music: music, artwork: artwork),
                onClearCache: (kinds) async {
                  requests.add(kinds);
                  if (kinds.contains(CacheKind.music)) music = 0;
                  if (kinds.contains(CacheKind.artwork)) artwork = 0;
                },
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final row = find.widgetWithText(CheckboxListTile, 'Music cache');
    final artworkRow = find.widgetWithText(CheckboxListTile, 'Image cache');
    final size = find.descendant(of: row, matching: find.text('27.4 MB'));
    expect(size, findsOneWidget);
    final text = find.descendant(of: size, matching: find.byType(RichText));
    expect(tester.widget<RichText>(text).text.style?.color, Colors.white);
    expect(find.text('39.4 MB'), findsOneWidget);
    expect(find.byType(FilledButton), findsOneWidget);

    await tester.tap(artworkRow);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Clear cache'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: row, matching: find.text('0 B')),
      findsOneWidget,
    );
    expect(find.text('12 MB'), findsNWidgets(2));
    expect(requests, [
      {CacheKind.music},
    ]);

    await tester.tap(row);
    await tester.tap(artworkRow);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Clear cache'));
    await tester.pumpAndSettle();
    expect(requests.last, {CacheKind.artwork});

    await tester.tap(row);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Clear all caches'));
    await tester.pumpAndSettle();
    expect(requests.last, {CacheKind.music, CacheKind.artwork});
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets(
    'only macOS confines the perspective sheet to the settings detail pane',
    (tester) async {
      addTearDown(tester.pump);
      final macOS = defaultTargetPlatform == TargetPlatform.macOS;
      final window = DesktopSettingsWindow();
      final preference = CanvasPerspectivePreference();
      final angle = signal(Offset.zero);
      addTearDown(window.dispose);
      addTearDown(preference.dispose);
      addTearDown(angle.dispose);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Stack(
            fit: StackFit.expand,
            children: [
              HomeSheet(
                settingsWindow: window,
                icons: const _Icons(),
                canvasPerspective: CanvasPerspectiveSetting(
                  preference: preference,
                  angle: angle,
                  onChanged: (value) => angle.value = value,
                ),
                child: const SizedBox.expand(),
              ),
              Padding(
                padding: EdgeInsets.only(top: macOS ? 34 : 0),
                child: Builder(builder: (context) => window.content!(context)),
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final sidebar = find.byKey(const ValueKey('desktop-settings-sidebar'));
      final details = find.byType(SettingsPage);
      final pad = find.byKey(const ValueKey('canvas-perspective-pad'));
      await tester.tap(find.widgetWithText(ListTile, 'Music'));
      await tester.pumpAndSettle();
      final sidebarBefore = tester.getRect(sidebar);
      final detailsBefore = tester.getRect(details);
      await tester.tap(find.text('Static perspective'));
      await tester.pumpAndSettle();
      final panel = tester.getRect(pad);
      final pushed = tester.getRect(details);
      expect(pushed.top, lessThan(detailsBefore.top));
      expect(panel.right, detailsBefore.right);
      expect(panel.bottom, closeTo(detailsBefore.bottom, 0.01));
      expect(panel.left, macOS ? detailsBefore.left : sidebarBefore.left);
      expect(panel.top - pushed.bottom, closeTo(macOS ? 10 : 16, 0.01));
      if (macOS) {
        expect(tester.getRect(sidebar), sidebarBefore);
        await tester.drag(pad, const Offset(40, 30));
        await tester.tap(find.widgetWithText(ListTile, 'App icon'));
        await tester.pumpAndSettle();
        expect(pad, findsNothing);
        expect(angle.value, isNot(Offset.zero));
        expect(tester.widget<SettingsPage>(details).title, 'App icon');
        expect(tester.getRect(details), detailsBefore);
      } else {
        expect(tester.getTopLeft(sidebar).dy, pushed.top);
      }
    },
    variant: TargetPlatformVariant({
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
    }),
  );

  testWidgets('desktop settings open directly in split navigation', (
    tester,
  ) async {
    // Drain font notifications queued while the test tree is torn down.
    addTearDown(tester.pump);
    final window = DesktopSettingsWindow();
    final sources = MusicSourceController();
    final language = AppLanguagePreference(AppLanguage.system);
    final xeroxEnabled = ValueNotifier(false);
    final cacheCleared = Completer<void>();
    var clearRequests = 0;
    addTearDown(window.dispose);
    addTearDown(sources.dispose);
    addTearDown(language.dispose);
    addTearDown(xeroxEnabled.dispose);
    Widget app(Widget home) => MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    );
    Widget root({WidgetBuilder? settings}) => Stack(
      textDirection: TextDirection.ltr,
      fit: StackFit.expand,
      children: [
        app(
          HomeSheet(
            icons: const _Icons(),
            settingsWindow: window,
            sources: sources,
            language: language,
            xeroxEnabled: xeroxEnabled,
            onClearCache: (_) {
              clearRequests++;
              return cacheCleared.future;
            },
            onXeroxChanged: (value) => xeroxEnabled.value = value,
            xeroxPalettePicker: const Text('Test Xerox palette'),
            child: const SizedBox.expand(),
          ),
        ),
        if (settings != null) app(Builder(builder: settings)),
      ],
    );

    await tester.pumpWidget(root());
    await tester.pumpWidget(root(settings: window.content!));
    await tester.pumpAndSettle();
    double? fontSize(Finder text) => tester
        .widget<RichText>(
          find.descendant(of: text, matching: find.byType(RichText)),
        )
        .text
        .style
        ?.fontSize;

    final tabs = find.byType(TabBar);
    final sidebar = find.byKey(const ValueKey('desktop-settings-sidebar'));
    final demoSource = find.byKey(const ValueKey('music-source-mock'));
    final demoLabel = find.descendant(
      of: demoSource,
      matching: find.byType(Text),
    );
    expect(tabs, findsNothing);
    expect(sidebar, findsOneWidget);
    expect(demoSource, findsNothing);

    expect(
      tester
          .widget<Scaffold>(
            find.ancestor(of: sidebar, matching: find.byType(Scaffold)),
          )
          .backgroundColor,
      Colors.black,
    );

    final appearance = find.text('Appearance & display');
    final aboutAndHelp = find.text('About & help');
    final xerox = find.byKey(const ValueKey('xerox-toggle'));
    final system = find.text('System');
    final appIcon = find.widgetWithText(ListTile, 'App icon');
    final details = find.byType(SettingsPage);
    final languageRow = find.widgetWithText(ListTile, 'Language');
    expect(tester.widget<ListTile>(appIcon).selected, isTrue);
    expect(tester.widget<SettingsPage>(details).title, 'App icon');
    expect(
      find.descendant(of: details, matching: find.text('App icon')),
      findsOneWidget,
    );
    final cacheManagement = find.widgetWithText(ListTile, 'Cache management');
    final clearCache = find.widgetWithText(FilledButton, 'Clear all caches');
    expect(clearCache, findsNothing);
    expect(
      find.descendant(of: sidebar, matching: cacheManagement),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(system).dy,
      lessThan(tester.getTopLeft(cacheManagement).dy),
    );
    await tester.tap(cacheManagement);
    await tester.pumpAndSettle();
    expect(tester.widget<SettingsPage>(details).title, 'Cache management');
    expect(find.descendant(of: details, matching: clearCache), findsOneWidget);
    await tester.tap(clearCache);
    await tester.pump();
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).enabled,
      isFalse,
    );
    expect(clearRequests, 1);
    cacheCleared.complete();
    await tester.pumpAndSettle();
    expect(find.text('Cache cleared'), findsOneWidget);
    expect(tester.widget<FilledButton>(clearCache).enabled, isTrue);
    expect(find.byType(SnackBar), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Appearance & display'), findsNothing);
    expect(find.widgetWithText(ListTile, 'About & help'), findsNothing);
    final sidebarIcon = find.descendant(
      of: appIcon,
      matching: find.byType(Icon),
    );
    final iconLeft = tester.getTopLeft(sidebarIcon).dx;
    final xeroxLabel = find.descendant(of: xerox, matching: find.byType(Image));
    expect(tester.getTopLeft(appearance).dx, iconLeft);
    expect(tester.getTopLeft(system).dx, iconLeft);
    expect(tester.getTopLeft(aboutAndHelp).dx, iconLeft);
    expect(tester.getTopLeft(xeroxLabel).dx, iconLeft);
    expect(find.descendant(of: sidebar, matching: languageRow), findsOneWidget);
    expect(find.descendant(of: details, matching: languageRow), findsNothing);
    expect(
      tester.getTopLeft(languageRow).dy,
      greaterThan(tester.getTopLeft(appIcon).dy),
    );
    expect(
      tester.getTopLeft(languageRow).dy,
      lessThan(tester.getTopLeft(system).dy),
    );
    await tester.tap(languageRow);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Chinese');
    await tester.pumpAndSettle();
    await tester.tap(find.text('简体中文'));
    await tester.pumpAndSettle();
    expect(language.selected.value, AppLanguage.simplifiedChinese);
    expect(find.descendant(of: sidebar, matching: xerox), findsOneWidget);
    expect(
      tester.getTopLeft(xerox).dy,
      lessThan(tester.getTopLeft(appearance).dy),
    );
    await tester.tap(xerox);
    await tester.pumpAndSettle();
    expect(xeroxEnabled.value, isTrue);
    expect(tester.getTopLeft(xeroxLabel).dx, iconLeft);
    expect(
      find.descendant(of: sidebar, matching: find.text('Test Xerox palette')),
      findsOneWidget,
    );
    expect(tester.widget<SettingsPage>(details).title, 'Cache management');

    final source = find.widgetWithText(ListTile, 'Music source');
    await tester.tap(source);
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);
    expect(tabs, findsNothing);
    expect(tester.widget<ListTile>(source).selected, isTrue);
    final sourceIconSize = tester.getSize(
      find.descendant(of: source, matching: find.byType(Icon)),
    );
    final audiusSource = find.byKey(const ValueKey('music-source-audius'));
    expect(
      tester.getSize(
        find.descendant(of: audiusSource, matching: find.byType(Image)),
      ),
      sourceIconSize,
    );
    expect(
      tester.getSize(
        find.descendant(of: demoSource, matching: find.byType(Icon)),
      ),
      sourceIconSize,
    );
    expect(
      fontSize(find.descendant(of: source, matching: find.byType(Text))),
      13,
    );
    expect(fontSize(find.text('Local music')), 14);
    expect(fontSize(find.text('Browse and play music from your device')), 12);
    expect(fontSize(find.text('Apple Music')), 14);
    expect(find.descendant(of: details, matching: languageRow), findsNothing);
    final localSource = find.byKey(const ValueKey('music-source-local'));
    expect(fontSize(demoLabel), 14);
    expect(
      tester.getRect(source).right,
      lessThan(tester.getRect(find.byType(SettingsPage)).left),
    );

    sources.localSelected.value = true;
    sources.catalog.value = const [];
    await tester.pumpAndSettle();
    expect(tester.widget<ListTile>(localSource).selected, isTrue);
    expect(tester.widget<ListTile>(demoSource).selected, isFalse);
    await tester.tap(demoSource);
    await tester.pumpAndSettle();
    expect(sources.catalog.value, isNull);
    expect(sources.localSelected.value, isFalse);
    expect(tester.widget<ListTile>(localSource).selected, isFalse);
    expect(tester.widget<ListTile>(demoSource).selected, isTrue);
    expect(find.byType(SettingsPage), findsOneWidget);
    expect(find.byType(HomeSheet), findsOneWidget);

    final sidebarScroll = find.descendant(
      of: sidebar,
      matching: find.byType(Scrollable),
    );
    final support = find.text('Support');
    final rate = find.widgetWithText(ListTile, 'Rate Musaic');
    final share = find.widgetWithText(ListTile, 'Share Musaic');
    final contact = find.widgetWithText(ListTile, 'Contact us');
    await tester.scrollUntilVisible(contact, 100, scrollable: sidebarScroll);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Support'), findsNothing);
    expect(tester.getTopLeft(support).dx, iconLeft);
    for (final action in [rate, share, contact]) {
      expect(find.descendant(of: sidebar, matching: action), findsOneWidget);
      expect(
        tester.getTopLeft(action).dy,
        greaterThan(tester.getTopLeft(support).dy),
      );
    }
    await tester.tap(contact);
    await tester.pumpAndSettle();
    expect(find.byType(AppAlertDialog), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Close'));
    await tester.pumpAndSettle();
    expect(tester.widget<SettingsPage>(details).title, 'Music source');

    await tester.binding.setSurfaceSize(const Size(460, 380));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpAndSettle();
    final about = find.widgetWithText(ListTile, 'About Musaic');
    await tester.scrollUntilVisible(about, 100, scrollable: sidebarScroll);
    await tester.pumpAndSettle();
    await tester.tap(about);
    await tester.pumpAndSettle();
    expect(tester.widget<ListTile>(about).selected, isTrue);
    final terms = find.widgetWithText(ListTile, 'Terms of Service');
    await tester.scrollUntilVisible(
      terms,
      100,
      scrollable: find.descendant(
        of: find.byType(SettingsPage),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(terms);
    await tester.pumpAndSettle();
    expect(
      tester.widget<SettingsPage>(find.byType(SettingsPage)).title,
      'Terms of Service',
    );
    expect(fontSize(find.text('Terms of Service')), 16);
    expect(
      tester.widget<LegalDocumentView>(find.byType(LegalDocumentView)).url.path,
      '/terms-of-service.html',
    );
    expect(tester.widget<ListTile>(about).selected, isTrue);

    await tester.tap(find.byType(AppNavigationBackButton));
    await tester.pumpAndSettle();
    expect(
      tester.widget<SettingsPage>(find.byType(SettingsPage)).title,
      'About Musaic',
    );
    expect(tester.widget<ListTile>(about).selected, isTrue);
    expect(tester.takeException(), isNull);
  });
}

class _Icons extends AppIconService {
  const _Icons();

  @override
  Future<AppIconSnapshot> read() async =>
      (supported: false, current: AppIconChoice.vinylPrimary);
}
