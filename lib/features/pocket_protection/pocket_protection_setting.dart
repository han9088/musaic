import 'package:material_ui/material_ui.dart';
import 'package:signals_flutter/signals_flutter.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../storage/settings/pocket_protection_preference.dart';
import 'pocket_touch_guard.dart';

class PocketProtectionSetting extends StatefulWidget {
  const PocketProtectionSetting({super.key, required this.preference});

  final PocketProtectionPreference preference;

  @override
  State<PocketProtectionSetting> createState() =>
      _PocketProtectionSettingState();
}

class _PocketProtectionSettingState extends State<PocketProtectionSetting> {
  final _availability = PocketTouchGuard.isSensorAvailable();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return FutureBuilder<bool>(
      future: _availability,
      builder: (context, snapshot) => SignalBuilder(
        builder: (context) => SwitchListTile(
          title: Text(l10n.settingsPocketProtection),
          subtitle: Text(
            snapshot.data == false
                ? l10n.settingsPocketProtectionUnavailable
                : l10n.settingsPocketProtectionDescription,
          ),
          value: widget.preference.enabled.value,
          onChanged: snapshot.data == true
              ? widget.preference.setEnabled
              : null,
        ),
      ),
    );
  }
}
