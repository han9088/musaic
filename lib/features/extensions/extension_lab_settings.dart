import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:signals_flutter/signals_flutter.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../services/extensions/extension_library.dart';
import '../../storage/extensions/installed_extension.dart';
import '../../ui/dialogs/app_notification.dart';
import '../../ui/widgets/settings_section_heading.dart';
import 'extension_details.dart';
import 'extension_source_icon.dart';

class ExtensionLabSettings extends StatefulWidget {
  const ExtensionLabSettings({
    super.key,
    required this.library,
    this.openDetails = openExtensionDetails,
  });

  final ExtensionLibrary library;
  final void Function(BuildContext, ExtensionLibrary, InstalledExtension)
  openDetails;

  @override
  State<ExtensionLabSettings> createState() => _ExtensionLabSettingsState();
}

class _ExtensionLabSettingsState extends State<ExtensionLabSettings> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _run(widget.library.restore);
  }

  Future<void> _run(
    Future<void> Function() action, {
    bool importing = false,
  }) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) {
        final l10n = AppLocalizations.of(context);
        showAppNotification(
          context,
          type: AppNotificationType.error,
          message: importing
              ? l10n.extensionImportFailed
              : l10n.extensionSettingsFailed,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    final file = await FilePicker.pickFile(type: FileType.any);
    if (file == null || !mounted) return;
    final path = file.path;
    if (path == null) throw const FormatException('Missing local file');
    await widget.library.install(file.name, path);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final library = widget.library;
    return SignalBuilder(
      builder: (_) {
        final enabled = library.enabled.value;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile(
              key: const ValueKey('extension-lab-switch'),
              title: Text(l10n.extensionEnable),
              subtitle: Text(
                l10n.extensionEnableHint,
                style: const TextStyle(fontSize: 12, color: Colors.white60),
              ),
              value: enabled,
              onChanged: _busy
                  ? null
                  : (value) => _run(() => library.setEnabled(value)),
            ),
            if (enabled) ...[
              ListTile(
                key: const ValueKey('extension-lab-import'),
                leading: const Icon(PhosphorIcons.filePlus),
                title: Text(l10n.extensionImport),
                onTap: _busy ? null : () => _run(_import, importing: true),
              ),
              if (library.installed.value.isNotEmpty)
                SettingsSectionHeading(l10n.extensionInstalled),
              for (final entry in library.installed.value)
                ListTile(
                  leading: ExtensionSourceIcon(entry.iconBytes),
                  title: Text(entry.name),
                  subtitle: Text('${entry.version} · ${entry.id}'),
                  trailing: const Icon(PhosphorIcons.caretRight),
                  onTap: _busy
                      ? null
                      : () => widget.openDetails(context, library, entry),
                ),
            ],
          ],
        );
      },
    );
  }
}
