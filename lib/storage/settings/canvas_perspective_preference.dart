import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:signals_flutter/signals_flutter.dart';

class CanvasPerspectivePreference {
  static const _key = 'settings.canvas_perspective_follows_sensor';
  final _followsSensor = signal(true);
  Future<void> _pendingWrite = Future<void>.value();
  bool _changed = false;
  bool _disposed = false;

  ReadonlySignal<bool> get followsSensor => _followsSensor;

  Future<void> restore() async {
    try {
      final stored = await SharedPreferencesAsync().getBool(_key);
      if (!_disposed && !_changed && stored != null) {
        _followsSensor.value = stored;
      }
    } on MissingPluginException {
      // The default still works on hosts without a preference store.
    } catch (error) {
      debugPrint('Could not restore canvas perspective preference: $error');
    }
  }

  void setFollowsSensor(bool value) {
    if (_disposed || (_changed && value == _followsSensor.value)) return;
    _changed = true;
    _followsSensor.value = value;
    _pendingWrite = _pendingWrite.then((_) async {
      try {
        await SharedPreferencesAsync().setBool(_key, value);
      } on MissingPluginException {
        // Keep the in-memory setting available.
      } catch (error) {
        debugPrint('Could not save canvas perspective preference: $error');
      }
    });
  }

  void dispose() {
    _disposed = true;
    _followsSensor.dispose();
  }
}
