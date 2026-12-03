import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:signals_flutter/signals_flutter.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../storage/settings/canvas_perspective_preference.dart';
import '../../ui/bottom_sheet/bottom_sheet.dart';
import '../../ui/theme/app_colors.dart';
import '../../ui/theme/app_theme.dart';
import '../../ui/widgets/app_selection_dot.dart';
import '../../ui/widgets/settings_section_heading.dart';
import 'perspective_drag_haptics.dart';
import 'portrait_tilt.dart';

class CanvasPerspectiveSetting extends StatelessWidget {
  const CanvasPerspectiveSetting({
    super.key,
    required this.preference,
    required this.angle,
    required this.onChanged,
  });

  static const _height = BottomSheetDetent.fraction(.38);

  final CanvasPerspectivePreference preference;
  final ReadonlySignal<Offset> angle;
  final ValueChanged<Offset> onChanged;

  void _open(BuildContext context) {
    final host = DeskBottomSheet.of(context);
    if (host.isPresented) return;
    preference.setMode(CanvasPerspectiveMode.fixed);
    final initial = angle.value;
    var draft = initial;
    var closed = false;
    late final String id;
    final history = LocalHistoryEntry(
      impliesAppBarDismissal: false,
      onRemove: () {
        if (!closed) host.dismiss(id);
      },
    );
    final route = ModalRoute.of(context)!;
    id = host.present(
      _PerspectiveEditor(initial: initial, onChanged: (value) => draft = value),
      BottomSheetOptions(
        snapPoints: const [_height],
        maxDragDetent: _height,
        mode: BottomSheetMode.push,
        enableDynamicSizing: false,
        enableContentPanningGesture: false,
        enablePanDownToClose: true,
        dismissOnScrimPress: true,
        showHandle: true,
        extendBodyBehindHandle: true,
        accessibilityLabel: AppLocalizations.of(context)
            .settingsCanvasPerspective,
        onDismiss: () {
          closed = true;
          history.remove();
          if (context.mounted && draft != initial) onChanged(draft);
        },
      ),
    );
    route.addLocalHistoryEntry(history);
  }

  @override
  Widget build(BuildContext context) => SignalBuilder(
    builder: (context) {
      final l10n = AppLocalizations.of(context);
      final mode = preference.mode.value;
      final followsSensor = mode == CanvasPerspectiveMode.sensor;
      final fixed = mode == CanvasPerspectiveMode.fixed;
      final off = mode == CanvasPerspectiveMode.off;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsSectionHeading(l10n.settingsPerspective),
          ListTile(
            selected: followsSensor,
            title: AppSelectionTitle(
              selected: followsSensor,
              child: Text(l10n.settingsSensorPerspective),
            ),
            onTap: () => preference.setMode(CanvasPerspectiveMode.sensor),
          ),
          ListTile(
            selected: fixed,
            titleAlignment: ListTileTitleAlignment.center,
            title: Text(l10n.settingsStaticPerspective),
            subtitle: Text(
              l10n.settingsStaticPerspectiveDescription,
              style: const TextStyle(fontSize: 12, color: Colors.white60),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: settingsItemTitleGap,
              children: [
                if (fixed) const AppSelectionDot(),
                const Icon(PhosphorIcons.caretUp, size: settingsItemArrowSize),
              ],
            ),
            onTap: () => _open(context),
          ),
          ListTile(
            selected: off,
            title: AppSelectionTitle(
              selected: off,
              child: Text(l10n.settingsPerspectiveOff),
            ),
            onTap: () => preference.setMode(CanvasPerspectiveMode.off),
          ),
        ],
      );
    },
  );
}

class _PerspectiveEditor extends StatefulWidget {
  const _PerspectiveEditor({required this.initial, required this.onChanged});

  final Offset initial;
  final ValueChanged<Offset> onChanged;

  @override
  State<_PerspectiveEditor> createState() => _PerspectiveEditorState();
}

class _PerspectiveEditorState extends State<_PerspectiveEditor> {
  late Offset _angle = widget.initial;
  final _haptics = PerspectiveDragHaptics(
    gridSpacing: _SurfaceGridPainter._spacing,
  );

  void _drag(DragUpdateDetails event, Size size) {
    if (size.isEmpty) return;
    const angleRange = 2 * PortraitTilt.maxBaseAngle;
    final previous = _angle;
    _setAngle(
      previous +
          Offset(-event.delta.dy / size.height, event.delta.dx / size.width) *
              angleRange,
    );
    final applied = _angle - previous;
    _haptics.move(
      Offset(applied.dy * size.width, -applied.dx * size.height) / angleRange,
      event.sourceTimeStamp,
    );
  }

  void _setAngle(Offset value) {
    final next = PortraitTilt.limitBaseAngle(value);
    if (next == _angle) return;
    setState(() => _angle = next);
    widget.onChanged(next);
  }

  Widget _reading(IconData icon, String label, Offset step) {
    String degrees(Offset value) =>
        '${((step.dx == 0 ? value.dy : value.dx) * 180 / math.pi).round()}°';
    final up = PortraitTilt.limitBaseAngle(_angle + step);
    final down = PortraitTilt.limitBaseAngle(_angle - step);
    return Semantics(
      label: label,
      value: degrees(_angle),
      increasedValue: degrees(up),
      decreasedValue: degrees(down),
      onIncrease: () => _setAngle(up),
      onDecrease: () => _setAngle(down),
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: Colors.white60),
          const SizedBox(width: 6),
          Text(
            degrees(_angle),
            style: const TextStyle(
              color: Colors.white,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    const degree = math.pi / 180;
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        return GestureDetector(
          key: const ValueKey('canvas-perspective-pad'),
          behavior: HitTestBehavior.opaque,
          onPanStart: (_) => _haptics.beginDrag(),
          onPanUpdate: (event) => _drag(event, size),
          child: Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(painter: _SurfaceGridPainter(_angle)),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: settingsContentInset,
                    ),
                    child: Row(
                      children: [
                        _reading(
                          PhosphorIcons.arrowsVertical,
                          l10n.settingsCanvasPitch,
                          const Offset(degree, 0),
                        ),
                        const SizedBox(width: 20),
                        _reading(
                          PhosphorIcons.arrowsHorizontal,
                          l10n.settingsCanvasYaw,
                          const Offset(0, degree),
                        ),
                        const Spacer(),
                        IconButton(
                          tooltip: l10n.settingsCanvasPerspectiveReset,
                          icon: const Icon(
                            PhosphorIcons.arrowCounterClockwise,
                            size: 20,
                          ),
                          color: Colors.white,
                          disabledColor: Colors.white38,
                          onPressed: _angle == Offset.zero
                              ? null
                              : () => _setAngle(Offset.zero),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SurfaceGridPainter extends CustomPainter {
  const _SurfaceGridPainter(this.angle);

  final Offset angle;
  static const _tint = AppColors.settingsAccent;
  static const _spacing = 20.0;
  static final _lineColor = Color.lerp(_tint, Colors.white, .25)!;
  static final _lineGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      _lineColor.withValues(alpha: .24),
      _lineColor.withValues(alpha: .52),
      _lineColor.withValues(alpha: .24),
    ],
  );
  static final _shadowColor = Color.lerp(Colors.black, _tint, .09)!;
  static final _edgeGradient = LinearGradient(
    colors: [
      _shadowColor.withValues(alpha: .65),
      _shadowColor.withValues(alpha: .20),
      _shadowColor.withValues(alpha: 0),
    ],
    stops: const [0, .5, 1],
  );

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    final center = bounds.center;
    final padding = PortraitTilt.viewportPadding(size, baseAngle: angle);
    final halfWidth = center.dx + padding.dx;
    final halfHeight = center.dy + padding.dy;
    canvas.drawRect(bounds, Paint()..color = _tint.withValues(alpha: .25));
    canvas.save();
    canvas.clipRect(bounds);
    canvas.translate(center.dx, center.dy);
    canvas.transform(PortraitTilt.projection(angle, size).storage);
    _paintLines(canvas, halfWidth, halfHeight);
    canvas.rotate(math.pi / 2);
    _paintLines(canvas, halfHeight, halfWidth);
    canvas.restore();

    final fade = size.shortestSide * .18;
    canvas.save();
    for (final length in [size.height, size.width, size.height, size.width]) {
      final band = Rect.fromLTWH(0, 0, fade, length);
      canvas.drawRect(band, Paint()..shader = _edgeGradient.createShader(band));
      canvas.translate(0, length);
      canvas.rotate(-math.pi / 2);
    }
    canvas.restore();
  }

  void _paintLines(Canvas canvas, double halfSpan, double halfLength) {
    const tipRadius = .17;
    const middleRadius = .45;
    // The quadratic's midpoint lies halfway between its tip and control radii.
    const controlRadius = 2 * middleRadius - tipRadius;
    final line = Path()
      ..moveTo(-tipRadius, -halfLength)
      ..quadraticBezierTo(-controlRadius, 0, -tipRadius, halfLength)
      ..lineTo(tipRadius, halfLength)
      ..quadraticBezierTo(controlRadius, 0, tipRadius, -halfLength)
      ..close();
    final lines = Path();
    final count = (halfSpan / _spacing).ceil();
    for (var i = -count; i <= count; i++) {
      lines.addPath(line, Offset(i * _spacing, 0));
    }
    final bounds = Rect.fromLTRB(-halfSpan, -halfLength, halfSpan, halfLength);
    canvas.drawPath(
      lines,
      Paint()..shader = _lineGradient.createShader(bounds),
    );
  }

  @override
  bool shouldRepaint(_SurfaceGridPainter oldDelegate) =>
      oldDelegate.angle != angle;
}
