import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../ui/dialogs/app_alert_dialog.dart';
import '../../ui/dialogs/app_notification.dart';
import 'desktop_wallpaper.dart';

enum _Choice { continueWallpaper, openSettings }

Future<bool> confirmWallpaperInputMonitoring(BuildContext context) async {
  final l10n = AppLocalizations.of(context);
  final choice = await showAppDialog<_Choice>(
    context: context,
    waitForDismissal: true,
    builder: (dialog) => AppAlertDialog(
      title: Text(l10n.wallpaperPermissionTitle),
      content: Text(l10n.wallpaperPermissionMessage),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialog, _Choice.continueWallpaper),
          child: Text(l10n.wallpaperPermissionContinue),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialog, _Choice.openSettings),
          child: Text(l10n.wallpaperPermissionSettings),
        ),
      ],
    ),
  );
  if (choice == _Choice.openSettings && context.mounted) {
    final opened = await DesktopWallpaper.openInputMonitoringSettings();
    if (!opened && context.mounted) {
      showAppNotification(context, message: l10n.wallpaperPermissionOpenFailed);
    }
  }
  return choice == _Choice.continueWallpaper;
}
