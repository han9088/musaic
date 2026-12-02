import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:signals_flutter/signals_flutter.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../../storage/settings/album_movement_speed_preference.dart';
import '../../../storage/settings/animated_covers_preference.dart';
import '../../../storage/settings/screensaver_delay_preference.dart';
import '../../../ui/theme/app_theme.dart';
import '../../../ui/widgets/horizontal_selection_wheel.dart';
import '../../../ui/widgets/settings_section_heading.dart';

class AnimatedCoversSetting extends StatelessWidget {
  const AnimatedCoversSetting({super.key, required this.preference});

  final AnimatedCoversPreference preference;

  @override
  Widget build(BuildContext context) => SignalBuilder(
    builder: (context) => SwitchListTile(
      title: Text(AppLocalizations.of(context).settingsAnimatedCovers),
      value: preference.enabled.value,
      onChanged: preference.setEnabled,
    ),
  );
}

class AlbumMovementSpeedSetting extends StatelessWidget {
  const AlbumMovementSpeedSetting({super.key, required this.preference});

  static const _minPercent = AlbumMovementSpeedPreference.minPercent;
  static const _stepPercent = AlbumMovementSpeedPreference.stepPercent;
  static final _labels = [
    for (
      var percent = _minPercent;
      percent <= AlbumMovementSpeedPreference.maxPercent;
      percent += _stepPercent
    )
      (percent / 100).toStringAsFixed(percent % 10 == 0 ? 1 : 2),
  ];

  final AlbumMovementSpeedPreference preference;

  @override
  Widget build(BuildContext context) {
    final title = AppLocalizations.of(context).settingsAlbumMovementSpeed;
    final theme = Theme.of(context);
    final foreground =
        theme.listTileTheme.textColor ?? theme.colorScheme.onSurface;

    return LayoutBuilder(
      builder: (context, constraints) => ListTile(
        title: Text(title),
        trailing: SizedBox(
          width: math.min(
            136,
            math.max(0, constraints.maxWidth - settingsItemPadding.horizontal) *
                0.40,
          ),
          child: SignalBuilder(
            builder: (context) => HorizontalSelectionWheel(
              labels: _labels,
              selectedIndex: (preference.percent - _minPercent) ~/ _stepPercent,
              onSettled: (index) => unawaited(
                preference.select(_minPercent + index * _stepPercent),
              ),
              semanticLabel: title,
              semanticValue: (index) => _labels[index],
              showTickMarks: true,
              textStyle: theme.textTheme.bodyMedium!.copyWith(
                color: foreground,
                fontWeight: FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ScreensaverSettings extends StatelessWidget {
  const ScreensaverSettings({super.key, required this.screensaverDelay});

  final ScreensaverDelayPreference screensaverDelay;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final foreground =
        theme.listTileTheme.textColor ?? theme.colorScheme.onSurface;
    const options = ScreensaverDelayPreference.options;

    return SignalBuilder(
      builder: (context) {
        final enabled = screensaverDelay.enabled.value;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingsSectionHeading(l10n.settingsScreensaver),
            SwitchListTile(
              title: Text(l10n.settingsScreensaverEnabled),
              value: enabled,
              onChanged: (value) =>
                  unawaited(screensaverDelay.setEnabled(value)),
            ),
            if (enabled) _delayPicker(l10n, theme, foreground, options),
          ],
        );
      },
    );
  }

  Widget _delayPicker(
    AppLocalizations l10n,
    ThemeData theme,
    Color foreground,
    List<int> options,
  ) => LayoutBuilder(
    builder: (context, constraints) => ListTile(
      title: Text(l10n.settingsScreensaverDelay),
      trailing: SizedBox(
        width: math.min(
          148,
          math.max(0, constraints.maxWidth - settingsItemPadding.horizontal) *
              0.44,
        ),
        child: Row(
          children: [
            Expanded(
              child: SignalBuilder(
                builder: (context) => HorizontalSelectionWheel(
                  labels: [for (final seconds in options) '$seconds'],
                  selectedIndex: options.indexOf(
                    screensaverDelay.seconds.value,
                  ),
                  onSettled: (index) =>
                      unawaited(screensaverDelay.select(options[index])),
                  semanticLabel: l10n.settingsScreensaverDelay,
                  semanticValue: (index) =>
                      l10n.settingsScreensaverSeconds(options[index]),
                  textStyle: theme.textTheme.bodyMedium!.copyWith(
                    color: foreground,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            ExcludeSemantics(
              child: Text(
                l10n.settingsScreensaverSecondsUnit,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: foreground.withValues(alpha: 0.65),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
