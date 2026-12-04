import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

void main() {
  test(
    'tooling targets the real activity without a duplicate desktop entry',
    () {
      final manifest = XmlDocument.parse(
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
      );
      final app = manifest.rootElement.findElements('application').single;
      const android = 'http://schemas.android.com/apk/res/android';
      String? attribute(XmlElement element, String name) =>
          element.getAttribute(name, namespaceUri: android);

      bool hasNamedChild(XmlElement parent, String tag, String name) => parent
          .findElements(tag)
          .any((child) => attribute(child, 'name') == name);
      Iterable<XmlElement> launcherFilters(XmlElement component) => component
          .findElements('intent-filter')
          .where(
            (filter) =>
                hasNamedChild(filter, 'action', 'android.intent.action.MAIN') &&
                hasNamedChild(
                  filter,
                  'category',
                  'android.intent.category.LAUNCHER',
                ),
          );

      final launcher = app
          .findElements('activity')
          .singleWhere((activity) => launcherFilters(activity).isNotEmpty);
      expect(attribute(launcher, 'name'), '.MainActivity');
      final toolingData = launcherFilters(launcher).single
          .findElements('data')
          .single;
      expect(attribute(toolingData, 'scheme'), 'musaic-tooling');

      final aliases = app.findElements('activity-alias').toList();
      expect(aliases, hasLength(6));
      for (final name in [
        'default',
        'MusaicMosaic',
        'MusaicVinyl',
        'MusaicVinylWhite',
        'MusaicText',
        'MuasicMosaiclXerox',
      ]) {
        final alias = aliases.singleWhere(
          (alias) =>
              attribute(alias, 'name') ==
              '\${applicationId}.MainActivity.$name',
        );
        expect(attribute(alias, 'targetActivity'), '.MainActivity');
        expect(
          attribute(alias, 'enabled'),
          name == 'default' ? 'true' : 'false',
        );
        expect(launcherFilters(alias).single.findElements('data'), isEmpty);
      }
      for (final variant in ['debug', 'profile', 'release']) {
        final overlay = File('android/app/src/$variant/AndroidManifest.xml');
        if (overlay.existsSync()) {
          expect(overlay.readAsStringSync(), isNot(contains('removeAll')));
        }
      }
    },
  );
}
