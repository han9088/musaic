import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:signals_flutter/signals_flutter.dart';

class AlbumMovementSpeedPreference {
  static const options = [
    50,
    90,
    100,
    110,
    120,
    130,
    140,
    150,
    160,
    170,
    180,
    190,
    200,
  ];
  static const _defaultPercent = 100;
  static const _key = 'settings.album_movement_speed';

  final _percent = signal(_defaultPercent);
  Future<void> _pendingWrite = Future<void>.value();
  bool _changed = false;
  bool _disposed = false;

  int get percent => _percent.value;
  double get rate => percent / _defaultPercent;

  Future<void> restore() async {
    try {
      final stored = await SharedPreferencesAsync().getInt(_key);
      if (!_disposed &&
          !_changed &&
          stored != null &&
          stored >= options.first &&
          stored <= options.last) {
        _percent.value = options.reduce(
          (closest, option) =>
              (option - stored).abs() < (closest - stored).abs()
              ? option
              : closest,
        );
      }
    } on MissingPluginException {
      // Keep the default when the preference store is unavailable.
    } catch (error) {
      debugPrint('Could not restore album movement speed: $error');
    }
  }

  Future<void> select(int percent) {
    if (_disposed || percent == _percent.value || !options.contains(percent)) {
      return _pendingWrite;
    }
    _changed = true;
    _percent.value = percent;
    return _pendingWrite = _pendingWrite.then((_) async {
      try {
        await SharedPreferencesAsync().setInt(_key, percent);
      } on MissingPluginException {
        // Keep the in-memory setting available.
      } catch (error) {
        debugPrint('Could not save album movement speed: $error');
      }
    });
  }

  void dispose() {
    _disposed = true;
    _percent.dispose();
  }
}
