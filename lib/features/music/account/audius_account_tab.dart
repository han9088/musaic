import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:signals_flutter/signals_flutter.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../../services/music/audius_account.dart';
import '../../../services/music/audius_music_provider.dart';
import '../../../services/music/music_provider.dart';
import '../../../services/music/music_source_controller.dart';
import '../../../ui/bottom_sheet/bottom_sheet.dart';
import '../../../ui/theme/app_colors.dart';
import '../../../ui/theme/app_theme.dart';
import '../playback/album_playback.dart';
import 'audius_catalog.dart';
import 'audius_favorites.dart';
import 'audius_section_tabs.dart';
import 'audius_thumbnail.dart';

class AudiusAccountTab extends StatelessWidget {
  const AudiusAccountTab({super.key, required this.sources, this.playback});

  final MusicSourceController sources;
  final AlbumPlayback? playback;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final account = sources.audiusAccount;
    final provider = sources.provider;
    if (provider is! AudiusMusicProvider) {
      return ListTile(title: Text(l10n.audiusAccountUnavailable));
    }
    final catalog = AudiusCatalog(
      key: ObjectKey(provider),
      provider: provider,
      sources: sources,
      playback: playback,
    );
    return SettingsInteractionTheme(
      child: account == null
          ? BottomSheetScrollView(child: catalog)
          : ListenableBuilder(
              listenable: account,
              builder: (context, _) {
                final user = account.user;
                if (user != null) {
                  return _ConnectedAudius(
                    key: ValueKey((provider, account, user.id)),
                    userId: user.id,
                    account: account,
                    sources: sources,
                    provider: provider,
                    playback: playback,
                  );
                }
                return BottomSheetScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _AudiusProfileRow(account: account),
                      if (account.error != null)
                        ListTile(title: Text(l10n.audiusAccountFailed)),
                      catalog,
                    ],
                  ),
                );
              },
            ),
    );
  }
}

class _AudiusProfileRow extends StatelessWidget {
  const _AudiusProfileRow({super.key, required this.account});

  final AudiusAccount account;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final user = account.user;
    final handle = user?.handle;
    final username = handle == null ? null : '@$handle';
    final name = user?.name;
    return ListTile(
      leading: user == null
          ? const Icon(PhosphorIcons.userCircle)
          : AudiusAccountAvatar(account: account, size: 40),
      title: Text(
        user == null ? l10n.audiusConnect : name ?? username ?? user.id,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: name != null && username != null
          ? Text(username, style: settingsDescriptionStyle)
          : null,
      onTap: user == null && !account.busy ? account.connect : null,
      trailing: account.busy
          ? const _SmallProgress()
          : user == null
          ? const Icon(PhosphorIcons.arrowUpRight)
          : TextButton(
              onPressed: account.disconnect,
              child: Text(l10n.audiusDisconnect),
            ),
    );
  }
}

enum _AudiusSection { library, catalog }

class _ConnectedAudius extends StatefulWidget {
  const _ConnectedAudius({
    super.key,
    required this.userId,
    required this.account,
    required this.sources,
    required this.provider,
    this.playback,
  });

  final String userId;
  final AudiusAccount account;
  final MusicSourceController sources;
  final AudiusMusicProvider provider;
  final AlbumPlayback? playback;

  @override
  State<_ConnectedAudius> createState() => _ConnectedAudiusState();
}

class _ConnectedAudiusState extends State<_ConnectedAudius> {
  late final _favorites = AudiusFavorites(
    account: widget.account,
    userId: widget.userId,
    provider: widget.provider,
    sources: widget.sources,
  );

  final _scroll = ScrollController();
  final _headerKey = GlobalKey();
  var _section = _AudiusSection.library;
  var _catalogVisited = false;

  void _selectSection(_AudiusSection section) {
    FocusScope.of(context).unfocus();
    final headerHeight = _headerKey.currentContext?.size?.height;
    if (_scroll.hasClients &&
        headerHeight != null &&
        _scroll.offset > headerHeight) {
      // Keep the selector pinned and reveal the start of the newly selected list.
      _scroll.jumpTo(headerHeight);
    }
    setState(() {
      _section = section;
      if (section == _AudiusSection.catalog) _catalogVisited = true;
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _favorites.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final sheet = BottomSheetContent.maybeOf(context);
    return ListenableBuilder(
      listenable: _favorites,
      builder: (context, _) => NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (sheet != null &&
              (notification is ScrollUpdateNotification ||
                  notification is ScrollStartNotification)) {
            sheet.scrollOffset.value = notification.metrics.pixels;
          }
          return false;
        },
        child: CustomScrollView(
          controller: _scroll,
          slivers: [
            SliverToBoxAdapter(
              child: _AudiusProfileRow(
                key: _headerKey,
                account: widget.account,
              ),
            ),
            PinnedHeaderSliver(
              child: ColoredBox(
                color: AppColors.sheetBackground,
                child: AudiusSectionTabs(
                  sections: _AudiusSection.values,
                  selected: _section,
                  label: (section) => switch (section) {
                    _AudiusSection.library => l10n.audiusMyLibrary,
                    _AudiusSection.catalog => l10n.audiusCatalog,
                  },
                  onSelected: _selectSection,
                  primary: true,
                ),
              ),
            ),
            SliverVisibility(
              visible: _section == _AudiusSection.library,
              maintainState: true,
              sliver: SliverToBoxAdapter(
                child: _AudiusLibrary(
                  favorites: _favorites,
                  playback: widget.playback,
                ),
              ),
            ),
            if (_catalogVisited)
              SliverVisibility(
                visible: _section == _AudiusSection.catalog,
                maintainState: true,
                sliver: SliverToBoxAdapter(
                  child: AudiusCatalog(
                    provider: widget.provider,
                    sources: widget.sources,
                    playback: widget.playback,
                    favorites: _favorites,
                  ),
                ),
              ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: getBottomSheetScrollBottomPadding(
                  sheet?.bottomInset ?? 0,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _LibrarySection { tracks, albums, playlists }

class _AudiusLibrary extends StatefulWidget {
  const _AudiusLibrary({required this.favorites, this.playback});

  final AudiusFavorites favorites;
  final AlbumPlayback? playback;

  @override
  State<_AudiusLibrary> createState() => _AudiusLibraryState();
}

class _AudiusLibraryState extends State<_AudiusLibrary> {
  var _section = _LibrarySection.tracks;
  var _canvasLoading = false;
  var _canvasError = false;

  Future<void> _showFavorites() async {
    setState(() {
      _canvasLoading = true;
      _canvasError = false;
    });
    try {
      await widget.favorites.sources.showAudiusFavorites();
    } catch (_) {
      if (mounted) setState(() => _canvasError = true);
    } finally {
      if (mounted) setState(() => _canvasLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final favorites = widget.favorites;
    final sources = favorites.sources;
    final provider = favorites.provider;
    final userId = favorites.userId;
    final playback = widget.playback;
    final section = _section;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AudiusSectionTabs(
          sections: _LibrarySection.values,
          selected: section,
          label: (item) => switch (item) {
            _LibrarySection.tracks => l10n.audiusFavoriteTracks,
            _LibrarySection.albums => l10n.audiusFavoriteAlbums,
            _LibrarySection.playlists => l10n.audiusPublicPlaylists,
          },
          onSelected: (item) => setState(() => _section = item),
        ),
        if (section == _LibrarySection.albums)
          SignalBuilder(
            builder: (_) {
              final showingFavorites = sources.showingAudiusFavorites;
              return ListTile(
                leading: const Icon(PhosphorIcons.squaresFour),
                title: Text(
                  showingFavorites
                      ? l10n.audiusTrendingCanvas
                      : l10n.audiusFavoriteCanvas,
                ),
                subtitle: _canvasError
                    ? Text(
                        l10n.audiusLibraryFailed,
                        style: settingsDescriptionStyle,
                      )
                    : null,
                trailing: _canvasLoading ? const _SmallProgress() : null,
                onTap: _canvasLoading
                    ? null
                    : showingFavorites
                    ? sources.showAudiusTrending
                    : _showFavorites,
              );
            },
          ),
        if (section == _LibrarySection.tracks)
          _LibraryList<ProviderSong>(
            key: ValueKey((section, favorites.revision(MusicKind.song))),
            load: (cursor) => provider.favoriteTracks(userId, cursor: cursor),
            visibleItems: favorites.savedTracks,
            itemBuilder: (tracks, index) {
              final song = tracks[index];
              return _LibraryRow(
                title: song.title,
                subtitle: song.artist,
                artworkUrl: song.artworkUrl,
                placeholder: PhosphorIcons.musicNote,
                onTap: playback != null && song.playable
                    ? () => playback.playAudiusFavorites(
                        tracks,
                        index,
                        l10n.audiusFavoriteTracks,
                      )
                    : null,
                trailing: AudiusFavoriteButton(
                  favorites: favorites,
                  reference: song.reference,
                  saved: true,
                  song: song,
                ),
              );
            },
          )
        else
          _LibraryList<ProviderAlbum>(
            key: ValueKey((section, favorites.revision(MusicKind.album))),
            load: (cursor) => section == _LibrarySection.albums
                ? provider.favoriteAlbums(userId, cursor: cursor)
                : provider.publicPlaylists(userId, cursor: cursor),
            visibleItems: section == _LibrarySection.albums
                ? (albums) => [
                    for (final album in albums)
                      if (favorites.confirmed(album.reference) != false) album,
                  ]
                : null,
            itemBuilder: (albums, index) {
              final album = albums[index];
              return _LibraryRow(
                title: album.title,
                subtitle: album.artist,
                artworkUrl: album.artworkUrl,
                placeholder: section == _LibrarySection.albums
                    ? PhosphorIcons.disc
                    : PhosphorIcons.playlist,
                onTap: playback == null
                    ? null
                    : () => playback.playAudiusCollection(album),
                trailing: section == _LibrarySection.albums
                    ? AudiusFavoriteButton(
                        favorites: favorites,
                        reference: album.reference,
                        saved: true,
                      )
                    : null,
              );
            },
          ),
      ],
    );
  }
}

class _LibraryRow extends StatelessWidget {
  const _LibraryRow({
    required this.title,
    required this.subtitle,
    required this.artworkUrl,
    required this.placeholder,
    this.trailing,
    this.onTap,
  });

  final String title;
  final String? subtitle;
  final String? artworkUrl;
  final IconData placeholder;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: settingsItemPadding,
    minVerticalPadding: 8,
    leading: AudiusThumbnail(
      url: artworkUrl,
      fallback: Icon(placeholder, size: 19, color: Colors.white54),
    ),
    title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
    subtitle: subtitle == null
        ? null
        : Text(
            subtitle!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: settingsDescriptionStyle,
          ),
    trailing: trailing,
    onTap: onTap,
  );
}

class _SmallProgress extends StatelessWidget {
  const _SmallProgress();

  @override
  Widget build(BuildContext context) => const SizedBox.square(
    dimension: 18,
    child: CircularProgressIndicator(strokeWidth: 2),
  );
}

class _LibraryList<T> extends StatefulWidget {
  const _LibraryList({
    super.key,
    required this.load,
    required this.itemBuilder,
    this.visibleItems,
  });

  final Future<MusicPage<T>> Function(String?) load;
  final Widget Function(List<T>, int) itemBuilder;
  final List<T> Function(List<T>)? visibleItems;

  @override
  State<_LibraryList<T>> createState() => _LibraryListState<T>();
}

class _LibraryListState<T> extends State<_LibraryList<T>> {
  final _items = <T>[];
  String? _cursor;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final page = await widget.load(_cursor);
      if (!mounted) return;
      setState(() {
        _items.addAll(page.items);
        _cursor = page.nextCursor;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _loadMore() {
    setState(() {
      _loading = true;
      _failed = false;
    });
    unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final items = widget.visibleItems?.call(_items) ?? _items;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < items.length; i++) widget.itemBuilder(items, i),
        if (_loading)
          const Center(child: CircularProgressIndicator())
        else if (_failed)
          ListTile(title: Text(l10n.audiusLibraryFailed), onTap: _loadMore)
        else if (_cursor != null)
          ListTile(title: Text(l10n.audiusLoadMore), onTap: _loadMore)
        else if (items.isEmpty)
          ListTile(title: Text(l10n.audiusLibraryEmpty)),
      ],
    );
  }
}
