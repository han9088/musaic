import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MissingPluginException;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:signals_flutter/signals_flutter.dart';

class PocketProtectionPreference {
  static const _key = 'settings.pocket_protection_enabled';

  final _enabled = signal(false);
  Future<void> _pendingWrite = Future<void>.value();
  bool _changed = false;
  bool _disposed = false;

  ReadonlySignal<bool> get enabled => _enabled;

  Future<void> restore() async {
    try {
      final stored = await SharedPreferencesAsync().getBool(_key);
      if (!_disposed && !_changed && stored != null) _enabled.value = stored;
    } on MissingPluginException {
      // Keep the default on hosts without a preference store.
    } catch (error) {
      debugPrint('Could not read pocket protection setting: $error');
    }
  }

  Future<void> setEnabled(bool enabled) {
    if (_disposed || _enabled.value == enabled) return _pendingWrite;
    _changed = true;
    _enabled.value = enabled;
    return _pendingWrite = _pendingWrite.then((_) async {
      try {
        await SharedPreferencesAsync().setBool(_key, enabled);
      } on MissingPluginException {
        // Keep the in-memory setting available.
      } catch (error) {
        debugPrint('Could not save pocket protection setting: $error');
      }
    });
  }

  void dispose() {
    _disposed = true;
    _enabled.dispose();
  }
}
