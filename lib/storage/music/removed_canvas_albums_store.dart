import 'package:shared_preferences/shared_preferences.dart';

final class RemovedCanvasAlbumsStore {
  static const _key = 'canvas.removed_albums';
  late final _preferences = SharedPreferencesAsync();

  Future<Set<String>> read() async =>
      (await _preferences.getStringList(_key) ?? const <String>[]).toSet();

  Future<void> write(Set<String> ids) =>
      _preferences.setStringList(_key, ids.toList());
}
