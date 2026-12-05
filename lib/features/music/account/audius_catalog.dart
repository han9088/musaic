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
import 'audius_favorites.dart';
import 'audius_section_tabs.dart';
import 'audius_thumbnail.dart';

class AudiusCatalog extends StatefulWidget {
  const AudiusCatalog({
    super.key,
    required this.provider,
    required this.sources,
    this.playback,
    this.favorites,
  });

  final AudiusMusicProvider provider;
  final MusicSourceController sources;
  final AlbumPlayback? playback;
  final AudiusFavorites? favorites;

  @override
  State<AudiusCatalog> createState() => _AudiusCatalogState();
}

class _AudiusCatalogState extends State<AudiusCatalog> {
  static const _pageSize = 20;
  static const _kinds = [
    MusicKind.album,
    MusicKind.song,
    MusicKind.artist,
    null,
  ];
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
          if (widget.favorites == null)
            SettingsSectionHeading(l10n.audiusCatalog),
          AudiusSectionTabs<MusicKind?>(
            sections: _kinds,
            selected: _kind,
            label: (kind) => _category(l10n, kind),
            onSelected: (kind) {
              _debounce?.cancel();
              setState(() {
                _kind = kind;
                _query = _search.text.trim();
                _reset();
              });
            },
          ),
          if (_kind != null)
            Padding(
              padding: settingsItemPadding.copyWith(top: 2, bottom: 10),
              child: TextField(
                controller: _search,
                textInputAction: TextInputAction.search,
                style: const TextStyle(color: Colors.white),
                cursorColor: Colors.white,
                decoration: InputDecoration(
                  hintText: l10n.audiusCatalogSearch,
                  hintStyle: const TextStyle(color: Colors.white54),
                  prefixIcon: const Icon(
                    PhosphorIcons.magnifyingGlass,
                    size: 20,
                  ),
                  prefixIconColor: Colors.white60,
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.08),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 12,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: const BorderSide(color: Colors.white38),
                  ),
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
  ) => AudiusFavoriteStates(
    favorites: widget.favorites,
    references: [
      for (final item in items)
        if (_canFavorite(item.reference)) item.reference,
    ],
    builder: (states, retry) =>
        _resultList(l10n, items, saved, next, states, retry),
  );

  bool _canFavorite(MusicReference reference) =>
      widget.favorites != null &&
      (reference.kind == MusicKind.song || reference.kind == MusicKind.album);

  Widget _resultList(
    AppLocalizations l10n,
    List<ProviderAlbum> items,
    Set<MusicReference> saved,
    String? next,
    Map<MusicReference, bool> states,
    VoidCallback? retry,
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
          leading: AudiusThumbnail(
            url: item.artworkUrl,
            radius: item.reference.kind == MusicKind.artist ? 20 : 7,
            fallback: Icon(switch (item.reference.kind) {
              MusicKind.artist => PhosphorIcons.userCircle,
              MusicKind.song => PhosphorIcons.musicNote,
              _ => PhosphorIcons.disc,
            }, size: 19),
          ),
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
          trailing: _actions(l10n, item, saved, states, retry),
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

  Widget _actions(
    AppLocalizations l10n,
    ProviderAlbum item,
    Set<MusicReference> saved,
    Map<MusicReference, bool> states,
    VoidCallback? retry,
  ) {
    final reference = item.reference;
    final pinned = saved.contains(reference);
    final canvasAction = pinned
        ? l10n.audiusCanvasRemove
        : l10n.audiusCanvasAdd;
    final pinIcon = pinned
        ? PhosphorIcons.bookmarkFill
        : PhosphorIcons.bookmark;
    if (!_canFavorite(reference)) {
      return IconButton(
        tooltip: canvasAction,
        icon: Icon(pinIcon),
        onPressed: () => widget.sources.toggleAudiusCanvasFavorite(item),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AudiusFavoriteButton(
          favorites: widget.favorites!,
          reference: reference,
          saved: states[reference],
          song: reference.kind == MusicKind.song
              ? item.tracks?.firstOrNull
              : null,
          onRetry: retry,
        ),
        PopupMenuButton<bool>(
          icon: const Icon(PhosphorIcons.dotsThree, size: 20),
          itemBuilder: (_) => [
            PopupMenuItem(
              value: true,
              child: Row(
                children: [
                  Icon(pinIcon, size: 18),
                  const SizedBox(width: 10),
                  Flexible(child: Text(canvasAction)),
                ],
              ),
            ),
          ],
          onSelected: (_) => widget.sources.toggleAudiusCanvasFavorite(item),
        ),
      ],
    );
  }
}
