import 'package:material_ui/material_ui.dart';

class AlbumCoverEntrance extends StatefulWidget {
  const AlbumCoverEntrance({
    super.key,
    required this.ready,
    required this.animate,
    required this.onMotionChanged,
    required this.child,
  });

  final bool ready;
  final bool animate;
  final ValueChanged<bool> onMotionChanged;
  final Widget child;

  @override
  State<AlbumCoverEntrance> createState() => _AlbumCoverEntranceState();
}

class _AlbumCoverEntranceState extends State<AlbumCoverEntrance>
    with SingleTickerProviderStateMixin {
  AnimationController? _rise;
  bool _hasShownCover = false;
  bool _rising = false;

  @override
  void initState() {
    super.initState();
    _reveal();
  }

  @override
  void didUpdateWidget(covariant AlbumCoverEntrance oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_rising && !widget.animate) _rise!.value = 1;
    _reveal();
  }

  void _reveal() {
    if (_hasShownCover || !widget.ready) return;
    _hasShownCover = true;
    if (!widget.animate) return;
    final rise = _rise = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    );
    _rising = true;
    widget.onMotionChanged(true);
    rise.addStatusListener((status) {
      if (status == AnimationStatus.completed) _finish();
    });
    rise.forward();
  }

  void _finish() {
    if (!_rising) return;
    _rising = false;
    widget.onMotionChanged(false);
  }

  @override
  void dispose() {
    _finish();
    _rise?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rise = _rise;
    if (rise == null || rise.isCompleted) return widget.child;
    return AnimatedBuilder(
      animation: rise,
      child: widget.child,
      builder: (context, child) {
        if (rise.isCompleted) return child!;
        final scale = 0.72 + 0.28 * Curves.easeOutCubic.transform(rise.value);
        final opacity = const Interval(
          0,
          0.42,
          curve: Curves.easeOut,
        ).transform(rise.value);
        return Transform.scale(
          scale: scale,
          transformHitTests: false,
          child: opacity == 1 ? child : Opacity(opacity: opacity, child: child),
        );
      },
    );
  }
}
