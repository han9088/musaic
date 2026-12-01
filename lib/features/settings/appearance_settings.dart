import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:signals_flutter/signals_flutter.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../services/app_icon_service.dart';
import '../../services/cache_size.dart';
import '../../storage/settings/manual_rotation_preference.dart';
import '../../ui/dialogs/app_notification.dart';
import '../../ui/formatters/format_byte_size.dart';
import 'app_icon_picker.dart';
import 'fullscreen_control.dart';

class AppearanceSettings extends StatefulWidget {
  const AppearanceSettings({
    super.key,
    required this.icons,
    this.manualRotation,
    this.onClearCache,
    this.loadCacheSize = readCacheSize,
  });

  final AppIconService icons;
  final ManualRotationPreference? manualRotation;
  final Future<void> Function()? onClearCache;
  final Future<int?> Function() loadCacheSize;

  @override
  State<AppearanceSettings> createState() => _AppearanceSettingsState();
}

class _AppearanceSettingsState extends State<AppearanceSettings> {
  bool _clearingCache = false;
  late Future<int?> _cacheSize = widget.loadCacheSize();

  Future<void> _clearCache() async {
    if (_clearingCache) return;
    setState(() => _clearingCache = true);
    var succeeded = false;
    try {
      await widget.onClearCache!();
      succeeded = true;
    } catch (error) {
      debugPrint('Could not clear caches: $error');
    }
    if (!mounted) return;
    setState(() {
      _clearingCache = false;
      _cacheSize = widget.loadCacheSize();
    });
    final l10n = AppLocalizations.of(context);
    showAppNotification(
      context,
      message: succeeded
          ? l10n.settingsCacheCleared
          : l10n.settingsCacheClearFailed,
      type: succeeded ? AppNotificationType.success : AppNotificationType.error,
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (widget.manualRotation case final rotation?)
        SignalBuilder(
          builder: (context) => SwitchListTile(
            secondary: const Icon(
              PhosphorIcons.deviceRotate,
              color: Colors.white70,
            ),
            title: Text(AppLocalizations.of(context).settingsShowLayoutSwitch),
            subtitle: Text(
              AppLocalizations.of(context).settingsShowLayoutSwitchDescription,
              style: const TextStyle(fontSize: 12, color: Colors.white60),
            ),
            value: rotation.enabled.value,
            onChanged: rotation.setEnabled,
          ),
        ),
      if (kIsWeb) const FullscreenControl(),
      AppIconPicker(icons: widget.icons),
      if (widget.onClearCache != null)
        ListTile(
          leading: const Icon(PhosphorIcons.trash),
          title: Text(AppLocalizations.of(context).settingsClearCache),
          trailing: _clearingCache
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : FutureBuilder<int?>(
                  future: _cacheSize,
                  builder: (context, snapshot) => Text(
                    snapshot.connectionState == ConnectionState.done &&
                            snapshot.data != null
                        ? formatByteSize(snapshot.data!)
                        : '—',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
          enabled: !_clearingCache,
          onTap: _clearingCache ? null : _clearCache,
        ),
    ],
  );
}
