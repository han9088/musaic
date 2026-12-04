@TestOn('vm')
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:musaic/storage/music/music_source_canvas.dart';
import 'package:musaic/storage/music/music_source_storage.dart';
import 'package:musaic_extension_api/musaic_extension_api.dart';
import 'package:musaic_extension_runtime/file_music_source_storage.dart';

void main() {
  test('source and kind isolate publications; metadata and covers survive reopening', () async {
    final root = await Directory.systemTemp.createTemp('source-canvas-');
    addTearDown(() => root.delete(recursive: true));
    FileMusicSourceStorage open(MusicSourceStorageScope scope) =>
        FileMusicSourceStorage(() async => root, scope);
    const scope = MusicSourceStorageScope.extension('same');
    const builtin = MusicSourceStorageScope.builtIn('same');
    const album = ResourceId('same', MusicResourceKind.album, '42');
    const playlist = ResourceId('same', MusicResourceKind.playlist, '42');
    final first = MusicSourceCanvases(openStorage: open);
    final source = first.forSource(scope);
    final image = Uint8List.fromList([1, 2, 3]);
    await Future.wait([
      source.publishWithArtwork(const PlaylistItem(album, 'Album'), image),
      source.publishWithArtwork(
        const PlaylistItem(playlist, 'Playlist'),
        image,
      ),
      first.forSource(builtin).publish(const PlaylistItem(album, 'Built-in')),
      open(scope).write('items', ['private records']),
    ]);
    await source.publishWithArtwork(
      const PlaylistItem(album, 'New title'),
      image,
    );
    // The source was replaced while the new image was being written.
    var checks = 0;
    await expectLater(
      source.publishWithArtwork(
        const PlaylistItem(album, 'Stale update'),
        Uint8List.fromList([9]),
        checkSession: () {
          if (++checks == 2) throw StateError('Source changed');
        },
      ),
      throwsStateError,
    );
    expect(await open(scope.canvas).keys(), hasLength(2));
    final fresh = MusicSourceCanvases(openStorage: open);
    final restored = fresh.forSource(scope);
    await restored.load();
    final entries = restored.items.peek()!;
    expect(entries.map((e) => e.item.title), ['New title', 'Playlist']);
    expect(entries.first.asset, entries.last.asset);
    final uri = Uri.parse(entries.first.asset);
    expect(await fresh.readArtwork(uri), image);
    await restored.remove(album);
    expect(await fresh.readArtwork(uri), image);
    await restored.remove(playlist);
    await restored.remove(playlist);
    expect(await fresh.readArtwork(uri), isNull);
    await fresh.forSource(builtin).load();
    expect(
      fresh.forSource(builtin).items.peek()!.single.item.title,
      'Built-in',
    );
    expect(await open(scope).keys(), ['items']);
    expect(await open(scope).read('items'), ['private records']);
    await expectLater(
      restored.publish(
        const PlaylistItem(
          ResourceId('other', MusicResourceKind.track, '42'),
          'Foreign',
        ),
      ),
      throwsFormatException,
    );
  });
}
