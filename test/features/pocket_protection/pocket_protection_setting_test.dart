import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:musaic/features/layout/layout_switch_setting.dart';
import 'package:musaic/features/pocket_protection/pocket_protection_setting.dart';
import 'package:musaic/l10n/generated/app_localizations.dart';
import 'package:musaic/l10n/generated/app_localizations_en.dart';
import 'package:musaic/storage/settings/manual_rotation_preference.dart';
import 'package:musaic/storage/settings/pocket_protection_preference.dart';
import 'package:musaic/ui/theme/app_theme.dart';

void main() {
  testWidgets('pocket protection descriptions match other setting switches', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final rotation = ManualRotationPreference();
    final protection = PocketProtectionPreference();
    addTearDown(rotation.dispose);
    addTearDown(protection.dispose);
    final l10n = AppLocalizationsEn();

    TextStyle? renderedStyle(String text) =>
        tester.widget<RichText>(find.text(text, findRichText: true)).text.style;

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: buildSettingsContentTheme(ThemeData(fontFamily: 'Inter')),
        home: Scaffold(
          body: Column(
            children: [
              LayoutSwitchSetting(preference: rotation),
              PocketProtectionSetting(preference: protection),
            ],
          ),
        ),
      ),
    );
    final reference = renderedStyle(l10n.settingsShowLayoutSwitchDescription);
    expect(renderedStyle(l10n.settingsPocketProtectionDescription), reference);

    await tester.pumpAndSettle();
    expect(renderedStyle(l10n.settingsPocketProtectionUnavailable), reference);
    expect(
      renderedStyle(l10n.settingsPocketProtection),
      renderedStyle(l10n.settingsShowLayoutSwitch),
    );
    final tile = find.ancestor(
      of: find.text(l10n.settingsPocketProtection),
      matching: find.byType(ListTile),
    );
    expect(tester.widget<ListTile>(tile).enabled, isTrue);
    final toggle = find.descendant(of: tile, matching: find.byType(Switch));
    expect(tester.widget<Switch>(toggle).onChanged, isNull);
  });
}
