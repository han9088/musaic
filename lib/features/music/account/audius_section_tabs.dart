import 'package:material_ui/material_ui.dart';

import '../../../ui/theme/app_colors.dart';
import '../../../ui/theme/app_theme.dart';

class AudiusSectionTabs<T> extends StatelessWidget {
  const AudiusSectionTabs({
    super.key,
    required this.sections,
    required this.selected,
    required this.label,
    required this.onSelected,
    this.primary = false,
  });

  final List<T> sections;
  final T selected;
  final String Function(T) label;
  final ValueChanged<T> onSelected;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final options = IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final section in sections)
            Expanded(
              child: Semantics(
                selected: section == selected,
                child: _button(section),
              ),
            ),
        ],
      ),
    );
    return Padding(
      padding: settingsItemPadding.copyWith(top: primary ? 8 : 0, bottom: 8),
      child: primary
          ? DecoratedBox(
              decoration: BoxDecoration(
                color: AppColors.sheetHostBackground,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Padding(padding: const EdgeInsets.all(3), child: options),
            )
          : options,
    );
  }

  Widget _button(T section) {
    final active = section == selected;
    final button = TextButton(
      style: TextButton.styleFrom(
        foregroundColor: active ? Colors.white : Colors.white70,
        backgroundColor: primary && active
            ? Colors.white12
            : Colors.transparent,
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
      ),
      onPressed: () {
        if (!active) onSelected(section);
      },
      child: Text(label(section), textAlign: TextAlign.center),
    );
    return primary
        ? button
        : DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: active ? AppColors.settingsAccent : Colors.white12,
                  width: 2,
                ),
              ),
            ),
            child: button,
          );
  }
}
