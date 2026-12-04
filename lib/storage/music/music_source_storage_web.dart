import 'dart:convert';

import 'package:musaic_extension_api/storage.dart';
import 'package:musaic_extension_api/storage_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';

MusicSourceStorage openMusicSourceStorage(MusicSourceStorageScope scope) =>
    _BrowserStorage(scope);

final class _BrowserStorage implements MusicSourceStorage {
  _BrowserStorage(MusicSourceStorageScope scope)
    : _prefix =
          'music_source_data.v1.${base64Url.encode(utf8.encode(scope.identifier))}.';

  final String _prefix;
  final _preferences = SharedPreferencesAsync();
  String _key(String key) {
    if (key.isEmpty || utf8.encode(key).length > 120) {
      throw ArgumentError('Storage keys must contain 1 to 120 UTF-8 bytes');
    }
    return '$_prefix$key';
  }

  @override
  Future<Object?> read(String key) async {
    final raw = await _preferences.getString(_key(key));
    return raw == null ? null : jsonDecode(raw);
  }

  @override
  Future<void> write(String key, Object? value) =>
      _preferences.setString(_key(key), jsonEncode(value));
  @override
  Future<void> remove(String key) => _preferences.remove(_key(key));
  @override
  Future<List<String>> keys() async => [
    for (final key in await _preferences.getKeys())
      if (key.startsWith(_prefix)) key.substring(_prefix.length),
  ]..sort();
}
