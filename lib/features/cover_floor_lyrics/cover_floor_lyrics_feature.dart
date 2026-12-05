import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:signals_flutter/signals_flutter.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../storage/settings/cover_floor_lyrics_preference.dart';
import '../../ui/widgets/settings_section_heading.dart';
import '../canvas/curved_wall/curved_wall_controller.dart';
import '../music/playback/album_playback.dart';
import 'cover_floor_lyrics_view.dart';
import 'demo_lyrics.dart';
import 'ttml_lyrics.dart';

/// The only entry point for the optional Cover Floor lyrics feature.
class CoverFloorLyricsFeature {
  CoverFloorLyricsFeature._() {
    unawaited(_preference.restore());
  }

  /// Set to false to omit the entry and overlay, including for returning users.
  static const available = true;
  static CoverFloorLyricsFeature? create() =>
      available ? CoverFloorLyricsFeature._() : null;

  final _preference = CoverFloorLyricsPreference();
  Future<TtmlLyrics>? _sample;

  Widget get settings => Builder(
    builder: (context) {
      final l10n = AppLocalizations.of(context);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsSectionHeading(l10n.settingsCoverFloor),
          SignalBuilder(
            builder: (_) => SwitchListTile(
              title: Text(l10n.settingsEnableLyrics),
              value: _preference.enabled.value,
              onChanged: _preference.setEnabled,
            ),
          ),
        ],
      );
    },
  );

  Widget wrapCanvas(
    Widget canvas, {
    required CurvedWallController wall,
    required AlbumPlayback playback,
  }) => Stack(
    fit: StackFit.expand,
    children: [
      canvas,
      SignalBuilder(
        builder: (_) {
          final enabled = _preference.enabled.value;
          if (!enabled && _sample == null) return const SizedBox.shrink();
          return FutureBuilder<TtmlLyrics>(
            future: _sample ??= loadDemoLyrics(),
            builder: (_, snapshot) => CoverFloorLyricsView(
              wall: wall,
              playback: playback,
              enabled: enabled,
              lyrics: snapshot.data,
              matchesTrack: hasDemoLyrics,
            ),
          );
        },
      ),
    ],
  );

  void dispose() => _preference.dispose();
}
