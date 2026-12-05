import 'package:shared_preferences/shared_preferences.dart';

class IgnoredAppUpdatePreference {
  const IgnoredAppUpdatePreference();

  static String _key(String version) => 'settings.ignored_app_update.$version';

  Future<bool> isIgnored(String version) async =>
      await SharedPreferencesAsync().getBool(_key(version)) ?? false;

  Future<void> ignore(String version) =>
      SharedPreferencesAsync().setBool(_key(version), true);
}
