import 'package:material_ui/material_ui.dart';

import '../../ui/theme/app_colors.dart';
import '../../ui/theme/app_spacing.dart';
import '../../ui/theme/app_theme.dart';

class SettingsBottomAction extends StatelessWidget {
  const SettingsBottomAction({
    super.key,
    required this.child,
    required this.onPressed,
    this.description,
  });

  final Widget child;
  final ValueChanged<BuildContext>? onPressed;
  final String? description;

  @override
  Widget build(BuildContext context) => SliverFillRemaining(
    hasScrollBody: false,
    child: Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: settingsItemPadding.copyWith(
          top: AppSpacing.sm,
          bottom: AppSpacing.md,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (description case final text?) ...[
              Text(
                text,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white60, height: 1.5),
              ),
              const SizedBox(height: 12),
            ],
            Builder(
              builder: (origin) => FilledButton(
                onPressed: onPressed == null ? null : () => onPressed!(origin),
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.settingsAccent,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: AppColors.settingsAccent.withValues(
                    alpha: 0.45,
                  ),
                  disabledForegroundColor: Colors.white70,
                  minimumSize: const Size.fromHeight(56),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  shape: const StadiumBorder(),
                  textStyle: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                child: child,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
