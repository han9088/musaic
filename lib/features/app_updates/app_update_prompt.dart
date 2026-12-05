import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../services/app_updates.dart';
import '../../services/diagnostics/diagnostic_log.dart';
import '../../storage/settings/ignored_app_update_preference.dart';
import '../../ui/bottom_sheet/bottom_sheet.dart';
import '../../ui/dialogs/app_alert_dialog.dart';
import '../../ui/dialogs/app_notification.dart';
import '../onboarding/first_use_gesture_guide.dart';

/// Shares one check between startup and the manual version row.
class AppUpdateController extends ChangeNotifier {
  AppUpdateController(
    this._checkForUpdate, [
    this._ignoredUpdates = const IgnoredAppUpdatePreference(),
  ]);

  final Future<MusaicAppUpdate?> Function(PackageInfo) _checkForUpdate;
  final IgnoredAppUpdatePreference _ignoredUpdates;
  Future<MusaicAppUpdate?>? _checking;
  String? _pendingVersion;
  String? _shownVersion;
  bool _disposed = false;

  Future<void> checkInBackground() async {
    try {
      final installed = await PackageInfo.fromPlatform();
      if (!_disposed) await check(installed);
    } catch (error) {
      if (!_disposed) {
        diagnosticLog.record(DiagnosticEvent.updateCheckFailed, error: error);
      }
    }
  }

  Future<MusaicAppUpdate?> check(PackageInfo installed) =>
      _checking ??= _check(installed).whenComplete(() => _checking = null);

  Future<MusaicAppUpdate?> _check(PackageInfo installed) async {
    final update = await _checkForUpdate(installed);
    if (_disposed || update == null || !update.available) return update;
    final version = update.version;
    final ignored = await _ignoredUpdates.isIgnored(version);
    if (!_disposed && !ignored && version != _shownVersion) {
      _pendingVersion = version;
      notifyListeners();
    }
    return update;
  }

  Future<void> _ignoreVersion(String version) async {
    await _ignoredUpdates.ignore(version);
    if (!_disposed && _pendingVersion == version) {
      _pendingVersion = null;
      notifyListeners();
    }
  }

  String? _takePendingVersion() {
    final version = _pendingVersion;
    if (version != null) {
      _shownVersion = version;
      _pendingVersion = null;
    }
    return version;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// Presents an available update once the foreground home screen is idle.
class AppUpdatePrompt extends StatefulWidget {
  const AppUpdatePrompt({
    super.key,
    required this.controller,
    required this.isIdle,
    required this.child,
  });

  final AppUpdateController controller;
  final bool Function() isIdle;
  final Widget child;

  @override
  State<AppUpdatePrompt> createState() => _AppUpdatePromptState();
}

class _AppUpdatePromptState extends State<AppUpdatePrompt> {
  late final AppLifecycleListener _lifecycle;
  ModalRoute<dynamic>? _homeRoute;
  BottomSheetSheetStore? _sheets;
  bool _homeVisible = false;
  Timer? _idleCheck;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_schedulePresentation);
    _lifecycle = AppLifecycleListener(
      onStateChange: (_) => _schedulePresentation(),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _homeRoute = ModalRoute.of(context);
    _homeVisible = TickerMode.valuesOf(context).enabled;
    final sheets = BottomSheetScope.maybeOf(context)?.sheetStore;
    if (_sheets != sheets) {
      _sheets?.removeListener(_schedulePresentation);
      _sheets = sheets;
      _sheets?.addListener(_schedulePresentation);
    }
    _schedulePresentation();
  }

  bool get _homeIsForeground {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return _homeVisible &&
        _homeRoute?.isCurrent == true &&
        _sheets?.snapshot.isPresented != true &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed);
  }

  void _schedulePresentation() {
    if (!_homeIsForeground || widget.controller._pendingVersion == null) {
      _idleCheck?.cancel();
      _idleCheck = null;
      return;
    }
    // Some canvas interactions finish without rebuilding the home widget.
    _idleCheck ??= Timer.periodic(const Duration(milliseconds: 400), (_) {
      _presentIfIdle();
    });
  }

  void _presentIfIdle() {
    if (!_homeIsForeground) {
      _schedulePresentation();
      return;
    }
    if (_homeRoute?.secondaryAnimation?.isDismissed == false ||
        FirstUseGestureGuide.blocksInput(context) ||
        !widget.isIdle()) {
      return;
    }
    final version = widget.controller._takePendingVersion();
    _schedulePresentation();
    if (version == null) return;
    final l10n = AppLocalizations.of(context);
    unawaited(
      showAppDialog<void>(
        context: context,
        builder: (dialog) => AppAlertDialog(
          title: Text(l10n.settingsUpdateAvailable),
          content: Text('v$version'),
          actions: [
            TextButton(
              onPressed: () => _ignoreUpdate(dialog, version),
              child: Text(l10n.settingsIgnoreUpdate),
            ),
            TextButton(onPressed: null, child: Text(l10n.settingsViewRelease)),
          ],
        ),
      ),
    );
  }

  Future<void> _ignoreUpdate(BuildContext dialog, String version) async {
    try {
      await widget.controller._ignoreVersion(version);
    } catch (_) {
      if (dialog.mounted && ModalRoute.isCurrentOf(dialog) == true) {
        showAppNotification(
          dialog,
          message: AppLocalizations.of(dialog).settingsIgnoreUpdateFailed,
          type: AppNotificationType.error,
        );
      }
      return;
    }
    if (dialog.mounted && ModalRoute.isCurrentOf(dialog) == true) {
      Navigator.of(dialog).pop();
    }
  }

  @override
  void dispose() {
    _idleCheck?.cancel();
    _lifecycle.dispose();
    _sheets?.removeListener(_schedulePresentation);
    widget.controller.removeListener(_schedulePresentation);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
