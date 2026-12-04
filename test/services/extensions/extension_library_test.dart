@TestOn('vm')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:musaic/services/extensions/extension_library.dart';
import 'package:musaic/storage/extensions/extension_files.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late ExtensionFiles files;
  late ExtensionLibrary library;
  const sample = 'dev/extension_lab/examples/audius_extension/audius.musaic';

  setUp(() async {
    final previous = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    addTearDown(() => SharedPreferencesAsyncPlatform.instance = previous);
    directory = await Directory.systemTemp.createTemp('musaic-library-test-');
    addTearDown(() => directory.delete(recursive: true));
    files = ExtensionFiles(supportDirectory: () async => directory);
    library = ExtensionLibrary(files: files);
  });

  test('disabled restore never touches the file system', () async {
    final disabled = ExtensionLibrary(
      files: ExtensionFiles(
        supportDirectory: () => throw StateError('unexpected disk access'),
      ),
    );
    await Future.wait([disabled.restore(), disabled.restore()]);
    expect(disabled.enabled.peek(), isFalse);
    await expectLater(disabled.install('a.musaic', sample), throwsStateError);
    expect(disabled.installed.peek(), isEmpty);
  });

  test(
    'signed install, repeated install, selection, restart and disable',
    () async {
      await library.setEnabled(true);
      await Future.wait([
        library.install('a.musaic', sample),
        library.install('b.musaic', sample),
      ]);
      final entry = library.installed.peek().single;
      expect(
        (entry.id, entry.name, entry.version),
        ('audius', 'Audius', '1.0.0'),
      );
      final icon = await File(
        'dev/extension_lab/examples/audius_extension/icon.png',
      ).readAsBytes();
      expect(entry.iconBytes, orderedEquals(icon));
      expect(library.selectedId.peek(), isNull);
      await expectLater(library.select('missing'), throwsStateError);
      await library.select('audius');
      final restored = ExtensionLibrary(files: files);
      await restored.restore();
      expect(restored.selectedId.peek(), 'audius');
      expect(restored.installed.peek().single.iconBytes, orderedEquals(icon));
      await restored.setEnabled(false);
      final off = ExtensionLibrary(files: files);
      await off.restore();
      expect(off.enabled.peek(), isFalse);
      expect(off.installed.peek(), isEmpty);
      expect(off.selectedId.peek(), isNull);
      await off.setEnabled(true);
      expect(off.installed.peek().single.id, 'audius');
      expect(off.selectedId.peek(), isNull);
    },
  );

  test('existing packages without icons still install and restore', () async {
    await library.setEnabled(true);
    await library.install(
      'deezer.musaic',
      'dev/extension_lab/examples/deezer_catalog/deezer.musaic',
    );
    final restored = ExtensionLibrary(files: files);
    await restored.restore();
    expect(restored.installed.peek().single.iconBytes, isNull);
  });

  test(
    'a rejected update preserves the installed bytes and selection',
    () async {
      await library.setEnabled(true);
      await library.install('Audius.musaic', sample);
      await library.select('audius');
      final bad = File.fromUri(directory.uri.resolve('damaged.musaic'));
      final bytes = await File(sample).readAsBytes();
      await bad.writeAsBytes([...bytes.take(bytes.length - 1), bytes.last ^ 1]);
      await expectLater(
        library.install('wrong.zip', sample),
        throwsFormatException,
      );
      await expectLater(
        library.install('damaged.musaic', bad.path),
        throwsFormatException,
      );
      final restored = ExtensionLibrary(files: files);
      await restored.restore();
      expect(restored.selectedId.peek(), 'audius');
      final installed = File.fromUri(
        directory.uri.resolve('source_extensions/audius.musaic'),
      );
      expect(await installed.readAsBytes(), bytes);
      await installed.writeAsBytes([0, 1, 2]);
      final damaged = ExtensionLibrary(files: files);
      await damaged.restore();
      expect(damaged.installed.peek(), isEmpty);
      expect(damaged.selectedId.peek(), isNull);
    },
  );
}
