import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../ui/theme/app_colors.dart';
import '../../ui/theme/app_spacing.dart';
import '../../ui/theme/app_theme.dart';
import 'camera_background_demo.dart';
import 'playback_drag_demo.dart';

class UsageGuideSettings extends StatelessWidget {
  const UsageGuideSettings({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final isMobile =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Padding(
          padding: settingsItemPadding.add(const EdgeInsets.only(bottom: 24)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _GuideSection(
                title: l10n.usageGuideBrowseTitle,
                description: l10n.usageGuideBrowse,
                rows: [
                  (l10n.usageGuideCanvasTitle, l10n.usageGuideCanvasGesture),
                  (l10n.settingsCoverFlow, l10n.usageGuideFlowGesture),
                ],
              ),
              if (isMobile)
                _GuideSection(
                  title: l10n.usageGuideShakeWaveTitle,
                  description: l10n.usageGuideShakeWave,
                ),
              _GuideSection(
                title: l10n.usageGuidePlaybackTitle,
                description: l10n.usageGuidePlayback,
                rows: [
                  (l10n.musicPreviousTrack, l10n.usageGuideShortLeft),
                  (l10n.musicNextTrack, l10n.usageGuideShortRight),
                  (l10n.usageGuideDragFastForward, l10n.usageGuideHoldRight),
                  (l10n.usageGuideDragRewind, l10n.usageGuideHoldLeft),
                ],
                demo: const PlaybackDragDemo(),
              ),
              if (isMobile)
                _GuideSection(
                  title: l10n.usageGuideCameraTitle,
                  description: l10n.usageGuideCamera,
                  demo: const CameraBackgroundDemo(),
                ),
              _GuideSection(
                title: l10n.settingsCoverFloor,
                description: l10n.usageGuideOpenFloor,
              ),
              _GuideSection(
                title: l10n.musicSource,
                rows: [
                  (l10n.musicSourceMock, l10n.usageGuideMusic),
                  if (isMobile)
                    (l10n.musicSourceLocal, l10n.usageGuideMusicMobile),
                ],
              ),
              _GuideSection(
                title: l10n.usageGuideLayoutTitle,
                description: l10n.usageGuideLayout,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GuideSection extends StatelessWidget {
  const _GuideSection({
    required this.title,
    this.description,
    this.rows = const [],
    this.demo,
  });

  final String title;
  final String? description;
  final List<(String, String)> rows;
  final Widget? demo;

  static const _bodyStyle = TextStyle(color: Colors.white70, height: 1.5);
  static const _labelStyle = TextStyle(
    color: Colors.white,
    fontWeight: FontWeight.w600,
    height: 1.5,
  );

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (description case final text?) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(text, style: _bodyStyle),
        ],
        if (rows.isNotEmpty)
          Table(
            columnWidths: const {
              0: MinColumnWidth(
                IntrinsicColumnWidth(),
                FractionColumnWidth(.4),
              ),
            },
            children: [
              for (final (label, instruction) in rows)
                TableRow(
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(
                        top: AppSpacing.xs,
                        right: AppSpacing.sm,
                      ),
                      child: Text(label, style: _labelStyle),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.xs),
                      child: Text(instruction, style: _bodyStyle),
                    ),
                  ],
                ),
            ],
          ),
        if (demo case final preview?) ...[const SizedBox(height: 12), preview],
      ],
    ),
  );
}

class UsageGuideDismissFooter extends StatelessWidget {
  const UsageGuideDismissFooter({super.key, required this.onDismiss});

  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) => Center(
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640),
      child: Padding(
        padding: settingsItemPadding.copyWith(
          top: AppSpacing.sm,
          bottom: AppSpacing.md,
        ),
        child: FilledButton(
          onPressed: onDismiss,
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.settingsAccent,
            foregroundColor: Colors.white,
            minimumSize: const Size.fromHeight(56),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            shape: const StadiumBorder(),
            textStyle: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          child: Text(
            AppLocalizations.of(context).usageGuideDismiss,
            textAlign: TextAlign.center,
          ),
        ),
      ),
    ),
  );
}
