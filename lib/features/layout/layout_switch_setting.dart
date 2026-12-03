import 'package:material_ui/material_ui.dart';
import 'package:signals_flutter/signals_flutter.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../storage/settings/manual_rotation_preference.dart';
import '../../ui/theme/app_theme.dart';

class LayoutSwitchSetting extends StatelessWidget {
  const LayoutSwitchSetting({super.key, required this.preference});

  final ManualRotationPreference preference;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return SignalBuilder(
      builder: (context) => SwitchListTile(
        title: Text(l10n.settingsShowLayoutSwitch),
        subtitle: Text(
          l10n.settingsShowLayoutSwitchDescription,
          style: settingsDescriptionStyle,
        ),
        value: preference.enabled.value,
        onChanged: preference.setEnabled,
      ),
    );
  }
}
