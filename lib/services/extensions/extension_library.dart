import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:signals_flutter/signals_flutter.dart';

import '../../storage/extensions/extension_files.dart';
import '../../storage/music/music_source_canvas.dart';
import '../../storage/extensions/installed_extension.dart';

/// The source picker's optional selection. This service owns no playback provider.
class ExtensionLibrary {
  ExtensionLibrary({ExtensionFiles? files, MusicSourceCanvases? canvases})
    : files = files ?? ExtensionFiles(),
      canvases = canvases ?? MusicSourceCanvases.instance;
  final MusicSourceCanvases canvases;

  static bool get supported =>
      !kIsWeb &&
      switch (defaultTargetPlatform) {
        TargetPlatform.android ||
        TargetPlatform.iOS ||
        TargetPlatform.macOS => true,
        _ => false,
      };

  // A missing key means disabled. An empty string means enabled with no
  // extension selected. One write commits the switch and selection together.
  static const _preference = 'laboratory.musicSourceExtensions';
  final ExtensionFiles files;
  final _revisions = <String, int>{};
  int revisionOf(String id) => _revisions[id] ?? 0;

  final enabled = signal(false);
  final selectedId = signal<String?>(null);
  final installed = signal<List<InstalledExtension>>(const []);

  Future<void>? _restoration;
  Future<void> _pending = Future.value();

  Future<void> restore() => _restoration ??= _restore().onError((error, stack) {
    _restoration = null;
    Error.throwWithStackTrace(error!, stack);
  });

  Future<void> _restore() async {
    final prefs = SharedPreferencesAsync();
    final id = await prefs.getString(_preference);
    if (id == null) return;
    final entries = await files.load();
    final selected = entries.any((e) => e.id == id) ? id : null;
    if (id.isNotEmpty && selected == null) {
      await prefs.setString(_preference, '');
    }
    _publish(true, entries, selected);
  }

  Future<void> _change(Future<void> Function() action) {
    final operation = _pending.then((_) async {
      await restore();
      await action();
    });
    _pending = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }

  Future<void> setEnabled(bool value) => _change(() async {
    if (value == enabled.peek()) return;
    final entries = value ? await files.load() : <InstalledExtension>[];
    final prefs = SharedPreferencesAsync();
    if (value) {
      await prefs.setString(_preference, '');
    } else {
      await prefs.remove(_preference);
    }
    _publish(value, entries, null);
  });

  Future<void> install(String name, String path) => _change(() async {
    if (!enabled.peek()) throw StateError('Extensions disabled');
    final entry = await files.install(name, path);
    _revisions[entry.id] = revisionOf(entry.id) + 1;
    _publish(true, [
      ...installed.peek().where((e) => e.id != entry.id),
      entry,
    ], selectedId.peek());
  });

  Future<void> select(String? id) => _change(() async {
    if (id == selectedId.peek()) return;
    if (!enabled.peek() ||
        (id != null && !installed.peek().any((e) => e.id == id))) {
      throw StateError('Source unavailable');
    }
    await SharedPreferencesAsync().setString(_preference, id ?? '');
    selectedId.value = id;
  });

  void _publish(
    bool active,
    List<InstalledExtension> entries,
    String? selected,
  ) {
    final sorted = entries.toList()
      ..sort((a, b) {
        final byName = a.name.compareTo(b.name);
        return byName == 0 ? a.id.compareTo(b.id) : byName;
      });
    batch(() {
      enabled.value = active;
      installed.value = List.unmodifiable(sorted);
      selectedId.value = selected;
    });
  }
}
