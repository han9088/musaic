import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../../services/music/audius_account.dart';
import '../../../services/music/audius_music_provider.dart';
import '../../../services/music/music_models.dart';
import '../../../services/music/music_source_controller.dart';
import '../../../ui/dialogs/app_notification.dart';
import '../../../ui/theme/app_colors.dart';

/// Shares confirmed account writes across the current track, library, and catalog.
final class AudiusFavorites extends ChangeNotifier {
  AudiusFavorites({
    required this.account,
    required this.userId,
    required this.provider,
    required this.sources,
  });

  final AudiusAccount account;
  final String userId;
  final AudiusMusicProvider provider;
  final MusicSourceController sources;
  final _confirmed = <MusicReference, bool>{};
  final _addedTracks = <MusicReference, ProviderSong>{};
  final _revisions = <MusicKind, int>{};
  bool _disposed = false;

  bool? confirmed(MusicReference reference) => _confirmed[reference];

  int revision(MusicKind kind) => _revisions[kind] ?? 0;

  Future<Map<MusicReference, bool>> load(List<MusicReference> references) =>
      provider.favoriteStates(references, userId);

  List<ProviderSong> savedTracks(List<ProviderSong> remote) {
    final tracks = <MusicReference, ProviderSong>{
      for (final song in _addedTracks.values.toList().reversed)
        song.reference: song,
      for (final song in remote)
        if (_confirmed[song.reference] != false) song.reference: song,
    };
    return tracks.values.toList(growable: false);
  }

  Future<bool> setFavorite(
    MusicReference reference,
    bool favorite, {
    ProviderSong? song,
  }) async {
    if (_disposed || account.user?.id != userId) return false;
    final updated = await account.setFavorite(
      id: reference.id,
      kind: reference.kind,
      favorite: favorite,
    );
    if (!updated) return false;
    if (!_disposed && account.user?.id == userId) {
      _confirmed[reference] = favorite;
      _addedTracks.remove(reference);
      if (favorite && song != null) _addedTracks[reference] = song;
      _revisions[reference.kind] = revision(reference.kind) + 1;
      notifyListeners();
    }
    if (reference.kind == MusicKind.album &&
        account.user?.id == userId &&
        sources.showingAudiusFavorites) {
      try {
        await sources.showAudiusFavorites();
      } catch (_) {
        // Keep the confirmed account write if the canvas refresh fails.
      }
    }
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class AudiusFavoriteButton extends StatelessWidget {
  const AudiusFavoriteButton({
    super.key,
    required this.favorites,
    required this.reference,
    required this.saved,
    this.song,
    this.onRetry,
  });

  final AudiusFavorites favorites;
  final MusicReference reference;
  final bool? saved;
  final ProviderSong? song;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final favorite = favorites.confirmed(reference) ?? saved;
    final tooltip = switch ((reference.kind, favorite)) {
      (MusicKind.song, true) => l10n.audiusUnfavoriteTrack,
      (MusicKind.song, _) => l10n.audiusFavoriteTrack,
      (_, true) => l10n.audiusUnfavoriteAlbum,
      _ => l10n.audiusFavoriteAlbum,
    };
    return IconButton(
      tooltip: favorite == null && onRetry != null ? l10n.audiusRetry : tooltip,
      iconSize: 22,
      icon: Icon(switch (favorite) {
        true => PhosphorIcons.heartFill,
        null when onRetry != null => PhosphorIcons.arrowClockwise,
        _ => PhosphorIcons.heart,
      }),
      color: favorite == true ? AppColors.settingsAccent : Colors.white70,
      disabledColor: favorite == true
          ? AppColors.settingsAccent.withValues(alpha: 0.55)
          : Colors.white38,
      onPressed: favorites.account.busy
          ? null
          : favorite == null
          ? onRetry
          : () async {
              final updated = await favorites.setFavorite(
                reference,
                !favorite,
                song: song,
              );
              if (!updated &&
                  context.mounted &&
                  favorites.account.error != null) {
                showAppNotification(
                  context,
                  type: AppNotificationType.error,
                  message: l10n.audiusAccountFailed,
                );
              }
            },
    );
  }
}

class AudiusFavoriteStates extends StatefulWidget {
  const AudiusFavoriteStates({
    super.key,
    required this.favorites,
    required this.references,
    required this.builder,
  });

  final AudiusFavorites? favorites;
  final List<MusicReference> references;
  final Widget Function(Map<MusicReference, bool> states, VoidCallback? retry)
  builder;

  @override
  State<AudiusFavoriteStates> createState() => _AudiusFavoriteStatesState();
}

class _AudiusFavoriteStatesState extends State<AudiusFavoriteStates> {
  late Future<Map<MusicReference, bool>>? _request = _load();

  Future<Map<MusicReference, bool>>? _load() {
    if (widget.references.isEmpty) return null;
    return widget.favorites?.load(widget.references);
  }

  @override
  void didUpdateWidget(AudiusFavoriteStates oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.favorites != widget.favorites ||
        !listEquals(oldWidget.references, widget.references)) {
      _request = _load();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _request,
    builder: (context, snapshot) => widget.builder(
      snapshot.connectionState == ConnectionState.done
          ? snapshot.data ?? const {}
          : const {},
      snapshot.connectionState == ConnectionState.done && snapshot.hasError
          ? () => setState(() => _request = _load())
          : null,
    ),
  );
}
