import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:signals_flutter/signals_flutter.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../../services/music/audius_music_provider.dart';
import '../../../services/music/music_provider.dart';
import '../../../services/music/music_source_controller.dart';
import '../../../ui/theme/app_theme.dart';
import '../../../ui/widgets/settings_section_heading.dart';
import '../playback/album_playback.dart';

class AudiusCatalog extends StatefulWidget {
  const AudiusCatalog({
    super.key,
    required this.provider,
    required this.sources,
    this.playback,
  });

  final AudiusMusicProvider provider;
  final MusicSourceController sources;
  final AlbumPlayback? playback;

  @override
  State<AudiusCatalog> createState() => _AudiusCatalogState();
}

class _AudiusCatalogState extends State<AudiusCatalog> {
  static const _pageSize = 20;
  static const _kinds = [MusicKind.album, MusicKind.song, MusicKind.artist];
  final _search = TextEditingController();
  final _offsets = [0];
  MusicKind? _kind = MusicKind.album;
  ProviderAlbum? _artist;
  String _query = '';
  Timer? _debounce;
  late Future<MusicPage<ProviderAlbum>> _page = _load();

  Future<MusicPage<ProviderAlbum>> _load() => widget.provider.catalogPage(
    kind: _artist == null ? _kind! : MusicKind.song,
    query: _artist == null ? _query : '',
    artistId: _artist?.reference.id,
    limit: _pageSize,
    offset: _offsets.last,
  );

  void _reset() {
    _offsets
      ..clear()
      ..add(0);
    if (_kind != null || _artist != null) _page = _load();
  }

  void _searchFor(String text) {
    _debounce?.cancel();
    final query = text.trim();
    if (query == _query) return;
    setState(() {
      _query = query;
      _reset();
    });
  }

  void _changePage(String? next) {
    setState(() {
      if (next == null) {
        _offsets.removeLast();
      } else {
        _offsets.add(int.parse(next));
      }
      if (_kind != null || _artist != null) _page = _load();
    });
    unawaited(Scrollable.ensureVisible(context));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  String _category(AppLocalizations l10n, MusicKind? kind) => switch (kind) {
    MusicKind.album => l10n.audiusCatalogAlbums,
    MusicKind.song => l10n.audiusCatalogTracks,
    MusicKind.artist => l10n.audiusCatalogArtists,
    _ => l10n.audiusCanvasFavorites,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final artist = _artist;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (artist == null) ...[
          SettingsSectionHeading(l10n.audiusCatalog),
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: settingsContentInset,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_kind != null)
                  TextField(
                    controller: _search,
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      hintText: l10n.audiusCatalogSearch,
                      prefixIcon: const Icon(PhosphorIcons.magnifyingGlass),
                    ),
                    onSubmitted: _searchFor,
                    onChanged: (text) {
                      _debounce?.cancel();
                      _debounce = Timer(const Duration(milliseconds: 350), () {
                        final composing = _search.value.composing;
                        if (!composing.isValid || composing.isCollapsed) {
                          _searchFor(text);
                        }
                      });
                    },
                  ),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final kind in [..._kinds, null])
                      ChoiceChip(
                        label: Text(_category(l10n, kind)),
                        selected: kind == _kind,
                        onSelected: (_) {
                          if (kind == _kind) return;
                          _debounce?.cancel();
                          setState(() {
                            _kind = kind;
                            _query = _search.text.trim();
                            _reset();
                          });
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
        ] else
          ListTile(
            leading: const Icon(PhosphorIcons.caretLeft),
            title: Text(artist.title),
            onTap: () => setState(() {
              _artist = null;
              _reset();
            }),
          ),
        SignalBuilder(
          builder: (_) {
            final favorites = widget.sources.audiusCanvasFavorites.value;
            final saved = {for (final item in favorites) item.reference};
            if (_kind == null && artist == null) {
              final offset = _offsets.last;
              final end = offset + _pageSize;
              return _results(
                l10n,
                favorites.skip(offset).take(_pageSize).toList(),
                saved,
                end < favorites.length ? '$end' : null,
              );
            }
            return FutureBuilder<MusicPage<ProviderAlbum>>(
              future: _page,
              builder: (_, state) {
                if (state.connectionState != ConnectionState.done) {
                  return const Padding(
                    padding: EdgeInsets.all(16),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                if (state.hasError) {
                  return ListTile(
                    title: Text(l10n.audiusLibraryFailed),
                    onTap: () => setState(() => _page = _load()),
                  );
                }
                final page = state.requireData;
                return _results(l10n, page.items, saved, page.nextCursor);
              },
            );
          },
        ),
      ],
    );
  }

  Widget _results(
    AppLocalizations l10n,
    List<ProviderAlbum> items,
    Set<MusicReference> saved,
    String? next,
  ) => Column(
    children: [
      if (items.isEmpty) ListTile(title: Text(l10n.audiusLibraryEmpty)),
      for (final item in items)
        ListTile(
          title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: item.artist == null
              ? null
              : Text(
                  item.artist!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
          leading: Icon(switch (item.reference.kind) {
            MusicKind.artist => PhosphorIcons.userCircle,
            MusicKind.song => PhosphorIcons.musicNote,
            _ => PhosphorIcons.disc,
          }),
          onTap: item.reference.kind == MusicKind.artist
              ? () {
                  _debounce?.cancel();
                  setState(() {
                    _artist = item;
                    _reset();
                  });
                  unawaited(Scrollable.ensureVisible(context));
                }
              : widget.playback == null ||
                    item.tracks?.every((track) => !track.playable) == true
              ? null
              : () => widget.playback!.playAudiusCollection(item),
          trailing: IconButton(
            tooltip: saved.contains(item.reference)
                ? l10n.audiusCanvasRemove
                : l10n.audiusCanvasAdd,
            icon: Icon(
              saved.contains(item.reference)
                  ? PhosphorIcons.heartFill
                  : PhosphorIcons.heart,
            ),
            onPressed: () => widget.sources.toggleAudiusCanvasFavorite(item),
          ),
        ),
      if (next != null || _offsets.length > 1)
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              tooltip: l10n.audiusPreviousPage,
              onPressed: _offsets.length > 1 ? () => _changePage(null) : null,
              icon: const Icon(PhosphorIcons.caretLeft),
            ),
            Text('${_offsets.length}'),
            IconButton(
              tooltip: l10n.audiusNextPage,
              onPressed: next == null ? null : () => _changePage(next),
              icon: const Icon(PhosphorIcons.caretRight),
            ),
          ],
        ),
    ],
  );
}
