import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:signals_flutter/signals_flutter.dart';

enum CanvasPerspectiveMode { sensor, fixed, off }

class CanvasPerspectivePreference {
  static const _key = 'settings.canvas_perspective_mode';
  static const _legacyKey = 'settings.canvas_perspective_follows_sensor';
  final _mode = signal(CanvasPerspectiveMode.sensor);
  Future<void> _pendingWrite = Future<void>.value();
  bool _changed = false;
  bool _disposed = false;

  ReadonlySignal<CanvasPerspectiveMode> get mode => _mode;

  Future<void> restore() async {
    try {
      final preferences = SharedPreferencesAsync();
      final stored = await preferences.getString(_key);
      final restored =
          CanvasPerspectiveMode.values.asNameMap()[stored] ??
          (await preferences.getBool(_legacyKey) == false
              ? CanvasPerspectiveMode.fixed
              : CanvasPerspectiveMode.sensor);
      if (!_disposed && !_changed) _mode.value = restored;
    } on MissingPluginException {
      // The default still works on hosts without a preference store.
    } catch (error) {
      debugPrint('Could not restore canvas perspective preference: $error');
    }
  }

  void setMode(CanvasPerspectiveMode value) {
    if (_disposed || (_changed && value == _mode.value)) return;
    _changed = true;
    _mode.value = value;
    _pendingWrite = _pendingWrite.then((_) async {
      try {
        await SharedPreferencesAsync().setString(_key, value.name);
      } on MissingPluginException {
        // Keep the in-memory setting available.
      } catch (error) {
        debugPrint('Could not save canvas perspective preference: $error');
      }
    });
  }

  void dispose() {
    _disposed = true;
    _mode.dispose();
  }
}
