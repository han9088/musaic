import 'package:flutter/foundation.dart';
import 'package:signals_flutter/signals_flutter.dart';

import '../../../services/extensions/extension_library.dart';
import '../../../services/music/music_source_controller.dart';
import '../../../storage/music/music_source_canvas.dart';
import '../../../storage/music/music_source_storage.dart';

/// Combines the selected source's publications with its own display catalog.
/// A third-party source owns its entire canvas. Playback keeps its own catalog.
final class SourceCanvasCatalog {
  List<Map<String, dynamic>>? _base;
  List<Map<String, dynamic>>? get base => _base;
  set base(List<Map<String, dynamic>>? value) {
    _base = value;
    _compose();
  }

  List<Map<String, dynamic>>? visible;
  List<Map<String, dynamic>>? _published;
  bool isExtension = false;
  bool get hasPublications => _published?.isNotEmpty == true;
  Object? loadError;
  StoredSourceCanvas? _selected;
  List<PublishedCover>? _previous;

  void _compose() {
    visible = isExtension
        ? _published
        : hasPublications
        ? [...?_base, ..._published!]
        : _base;
  }

  VoidCallback watch(MusicSourceController sources, VoidCallback changed) {
    final library = sources.extensions;
    if (ExtensionLibrary.supported) library.restore().ignore();
    var watching = true;
    final stop = effect(() {
      final extension = ExtensionLibrary.supported
          ? library.selectedId.value
          : null;
      final providerId = sources.selectedProviderId;
      final scope = extension != null
          ? MusicSourceStorageScope.extension(extension)
          : providerId == null
          ? null
          : MusicSourceStorageScope.builtIn(providerId);
      final canvas = scope == null ? null : library.canvases.forSource(scope);
      final publications = canvas?.items.value;
      if (identical(canvas, _selected) && identical(publications, _previous)) {
        return;
      }
      final hadOverlay = isExtension || hasPublications;
      _previous = publications;
      _selected = canvas;
      isExtension = extension != null;
      loadError = null;
      _published = publications == null
          ? null
          : [
              for (final cover in publications)
                {
                  'id': canvas!.displayId(cover.item.ref),
                  'asset': cover.asset,
                  'title': cover.item.title,
                  'artist': cover.item.artist ?? '',
                  'publishedCover': true,
                },
            ];
      _compose();
      if (hadOverlay || isExtension || hasPublications) untracked(changed);
      if (canvas != null && publications == null) {
        canvas.load().catchError((Object error) {
          if (watching && identical(canvas, _selected)) {
            loadError = error;
            if (isExtension) changed();
          }
        });
      }
    });
    return () {
      watching = false;
      stop();
    };
  }
}
