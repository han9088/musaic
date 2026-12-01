import 'package:material_ui/material_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../services/cache_size.dart';
import '../../ui/dialogs/app_notification.dart';
import '../../ui/formatters/format_byte_size.dart';
import '../../ui/theme/app_colors.dart';
import '../../ui/theme/app_theme.dart';
import 'settings_bottom_action.dart';

class CacheManagementSettings extends StatefulWidget {
  const CacheManagementSettings({
    super.key,
    required this.onClearCache,
    this.loadCacheSizes = readCacheSizes,
  });

  final Future<void> Function(Set<CacheKind>) onClearCache;
  final Future<CacheSizes?> Function() loadCacheSizes;

  @override
  State<CacheManagementSettings> createState() =>
      _CacheManagementSettingsState();
}

class _CacheManagementSettingsState extends State<CacheManagementSettings> {
  final _selection = CacheKind.values.toSet();
  bool _clearing = false;
  late Future<CacheSizes?> _cacheSizes = widget.loadCacheSizes();

  Future<void> _clearCache() async {
    if (_clearing || _selection.isEmpty) return;
    setState(() => _clearing = true);
    var succeeded = false;
    try {
      await widget.onClearCache(Set.unmodifiable(_selection));
      succeeded = true;
    } catch (error) {
      debugPrint('Could not clear caches: $error');
    }
    if (!mounted) return;
    setState(() {
      _clearing = false;
      _cacheSizes = widget.loadCacheSizes();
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
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final foreground =
        ListTileTheme.of(context).textColor ?? theme.colorScheme.onSurface;
    Widget sizeLabel(int? bytes, TextStyle? style) => Text(
      bytes == null ? '—' : formatByteSize(bytes),
      style: style?.copyWith(
        color: foreground,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );

    final content = FutureBuilder<CacheSizes?>(
      future: _cacheSizes,
      builder: (context, snapshot) {
        final sizes = snapshot.data;
        final total = sizes == null ? null : sizes.music + sizes.artwork;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              title: Text(l10n.settingsCacheTotal),
              trailing: sizeLabel(
                total,
                theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const Padding(
              padding: settingsItemPadding,
              child: Divider(height: 1, color: Colors.white24),
            ),
            for (final (kind, label, bytes) in [
              (CacheKind.music, l10n.settingsMusicCache, sizes?.music),
              (CacheKind.artwork, l10n.settingsArtworkCache, sizes?.artwork),
            ])
              CheckboxListTile(
                controlAffinity: ListTileControlAffinity.leading,
                activeColor: AppColors.settingsAccent,
                side: const BorderSide(color: Colors.white60, width: 1.5),
                title: Text(label),
                secondary: sizeLabel(bytes, theme.textTheme.bodySmall),
                value: _selection.contains(kind),
                onChanged: _clearing
                    ? null
                    : (checked) => setState(() {
                        if (checked == true) {
                          _selection.add(kind);
                        } else {
                          _selection.remove(kind);
                        }
                      }),
              ),
          ],
        );
      },
    );
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(child: content),
        SettingsBottomAction(
          onPressed: _clearing || _selection.isEmpty
              ? null
              : (_) => _clearCache(),
          child: _clearing
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(
                    color: Colors.white,
                    strokeWidth: 2,
                  ),
                )
              : Text(
                  _selection.length == CacheKind.values.length
                      ? l10n.settingsClearAllCaches
                      : l10n.settingsClearCache,
                  textAlign: TextAlign.center,
                ),
        ),
      ],
    );
  }
}
