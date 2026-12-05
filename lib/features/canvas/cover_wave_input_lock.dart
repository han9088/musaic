import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// Keeps the album wall, player controls and overlay gestures inert during a wave.
class CoverWaveInputLock extends StatefulWidget {
  const CoverWaveInputLock({
    super.key,
    required this.active,
    required this.child,
  });

  final bool active;
  final Widget child;

  @override
  State<CoverWaveInputLock> createState() => _CoverWaveInputLockState();
}

class _CoverWaveInputLockState extends State<CoverWaveInputLock> {
  final _barrier = OverlayPortalController()..show();
  final _pointers = <int>{};

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_onKey);
  }

  KeyEventResult _onKey(KeyEvent event) =>
      widget.active ? KeyEventResult.handled : KeyEventResult.ignored;

  @override
  void didUpdateWidget(CoverWaveInputLock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active == widget.active) return;
    if (widget.active) {
      for (final pointer in _pointers) {
        GestureBinding.instance.cancelPointer(pointer);
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !widget.active,
    child: OverlayPortal(
      controller: _barrier,
      overlayChildBuilder: (_) => widget.active
          ? const BlockSemantics(child: AbsorbPointer(child: SizedBox.expand()))
          : const SizedBox.shrink(),
      child: ExcludeSemantics(
        excluding: widget.active,
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (event) => _pointers.add(event.pointer),
          onPointerUp: (event) => _pointers.remove(event.pointer),
          onPointerCancel: (event) => _pointers.remove(event.pointer),
          child: widget.child,
        ),
      ),
    ),
  );

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_onKey);
    super.dispose();
  }
}
