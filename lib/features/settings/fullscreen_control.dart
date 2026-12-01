// 文件职责：设置项展示与系统能力控制。

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../ui/dialogs/app_notification.dart';
import '../../services/browser/fullscreen.dart';

/// 封装或定义全屏control相关类型与行为，负责设置项展示与系统能力控制。
class FullscreenControl extends StatefulWidget {
  const FullscreenControl({super.key});

  @override
  State<FullscreenControl> createState() => _FullscreenControlState();
}

/// 封装或定义全屏control状态相关类型与行为，负责设置项展示与系统能力控制。
class _FullscreenControlState extends State<FullscreenControl> {
  final _fullscreen = BrowserFullscreen();
  bool _pending = false;

  Future<void> _toggle() async {
    if (_pending) return;
    setState(() => _pending = true);
    try {
      await _fullscreen.toggle();
    } catch (_) {
      if (mounted) {
        showAppNotification(
          context,
          message: AppLocalizations.of(context).fullscreenFailed,
          type: AppNotificationType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _pending = false);
    }
  }

  @override
  void dispose() {
    _fullscreen.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_fullscreen.supported) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    return ListenableBuilder(
      listenable: _fullscreen,
      builder: (context, _) => ListTile(
        onTap: _pending ? null : _toggle,
        leading: Icon(
          _fullscreen.active ? PhosphorIcons.arrowsIn : PhosphorIcons.arrowsOut,
        ),
        title: Text(
          _fullscreen.active ? l10n.exitFullscreen : l10n.enterFullscreen,
        ),
      ),
    );
  }
}
