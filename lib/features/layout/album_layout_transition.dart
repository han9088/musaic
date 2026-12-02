// 文件职责：专辑墙布局切换及过渡效果。

import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../artwork/artwork_renderer.dart';
import '../artwork/model/artwork_identity.dart';
import '../canvas/album_grid_snapshot.dart';
import '../canvas/canvas_perspective_shadow.dart';
import '../canvas/portrait_tilt.dart';
import '../coverflow/coverflow_geometry.dart';

/// 封装或定义专辑布局过渡相关类型与行为，负责专辑墙布局切换及过渡效果。
class AlbumLayoutTransition extends StatelessWidget {
  const AlbumLayoutTransition({
    super.key,
    required this.albums,
    required this.snapshot,
    required this.position,
    required this.tilt,
    required this.gridOffset,
    required this.progress,
    this.collapseReplacements = const {},
    this.retainLandscapeAlignment = false,
    this.xerox = false,
    this.canvasPerspective,
  });

  final List<Map<String, dynamic>> albums;
  final AlbumGridSnapshot snapshot;
  final double position;
  final double tilt;
  final int gridOffset;
  final Animation<double> progress;
  final Map<int, Map<String, dynamic>> collapseReplacements;
  final bool retainLandscapeAlignment;
  final bool xerox;
  final Offset? canvasPerspective;

  @override
  Widget build(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    final selected = albums[position.round() % albums.length];
    final portrait =
        !retainLandscapeAlignment &&
        MediaQuery.orientationOf(context) == Orientation.portrait;
    final angle = canvasPerspective ?? Offset.zero;
    final tiles = IgnorePointer(
      child: ExcludeSemantics(
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.light,
          child: ColoredBox(
            color: Colors.black,
            child: SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final size = CoverFlowGeometry.coverSize(constraints.biggest);
                  final alignment = CoverFlowGeometry.alignment(
                    portrait: portrait,
                    height: constraints.maxHeight,
                    coverSize: size,
                    bottomPadding: padding.bottom,
                  );
                  final coverCenter = alignment.alongSize(constraints.biggest);
                  final center = position.round();
                  final first = math.min(center - 7, gridOffset);
                  final last = math.max(
                    center + 7,
                    gridOffset + snapshot.cells.length - 1,
                  );
                  final indices = List.generate(
                    last - first + 1,
                    (i) => first + i,
                  );
                  final geometry = CoverFlowGeometry.calculate(
                    indices: indices,
                    position: position,
                    size: size,
                  );
                  final widths = geometry.widths;
                  final centers = geometry.centers;
                  final anchor = geometry.anchor;
                  final paintOrder = indices.toList()
                    ..sort(
                      (a, b) =>
                          (b - position).abs().compareTo((a - position).abs()),
                    );
                  return Stack(
                    clipBehavior: Clip.hardEdge,
                    children: [
                      Positioned.fill(
                        child: AnimatedBuilder(
                          animation: progress,
                          builder: (context, child) {
                            final flow = Transform(
                              alignment: alignment,
                              transform: Matrix4.identity()
                                ..setEntry(
                                  3,
                                  2,
                                  0.88 / constraints.maxWidth * progress.value,
                                )
                                ..rotateY(tilt * progress.value),
                              child: child,
                            );
                            if (angle == Offset.zero || progress.value == 1) {
                              return flow;
                            }
                            final viewport = Size(
                              constraints.maxWidth + padding.horizontal,
                              constraints.maxHeight + padding.vertical,
                            );
                            final center =
                                viewport.center(Offset.zero) -
                                Offset(padding.left, padding.top);
                            return Transform(
                              origin: center,
                              transform: PortraitTilt.projection(
                                angle * (1 - progress.value),
                                viewport,
                              ),
                              child: flow,
                            );
                          },
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              for (final index in paintOrder)
                                _tile(
                                  index,
                                  Rect.fromCenter(
                                    center: coverCenter.translate(
                                      centers[index]! - anchor,
                                      0,
                                    ),
                                    width: widths[index]!,
                                    height: widths[index]!,
                                  ),
                                  constraints.biggest,
                                  padding,
                                ),
                            ],
                          ),
                        ),
                      ),
                      Positioned(
                        top: 6,
                        left: 20,
                        right: 20,
                        child: FadeTransition(
                          opacity: progress.drive(
                            CurveTween(curve: const Interval(0.55, 1)),
                          ),
                          child: Column(
                            children: [
                              Text(
                                selected['artist'] as String,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Color(0xffbfc6ce),
                                  fontSize: 12,
                                ),
                              ),
                              Text(
                                selected['title'] as String,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    if (canvasPerspective == null) return tiles;
    return Stack(
      fit: StackFit.expand,
      children: [
        tiles,
        CanvasPerspectiveShadow(angle: angle, coverFlowProgress: progress),
      ],
    );
  }

  Widget _tile(int index, Rect destination, Size size, EdgeInsets padding) {
    final cell = index - gridOffset;
    final hasSource = cell >= 0 && cell < snapshot.cells.length;
    final source = hasSource
        ? snapshot.rectFor(
            cell,
            Size(
              size.width + padding.horizontal,
              size.height + padding.vertical,
            ),
            padding,
          )
        : destination.translate(0, size.height * 0.2);
    final album = albums[index % albums.length];
    final replacement = collapseReplacements[cell];
    Widget cover(Map<String, dynamic> item) {
      final identity = item['id'] as String?;
      return albumArtwork(
        item['asset'] as String,
        artworkIdentity: identity == null ? null : ArtworkIdentity(identity),
        width: 142,
        height: 142,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        excludeFromSemantics: true,
        xerox: xerox,
      );
    }

    Widget image() => replacement == null
        ? cover(album)
        : Stack(
            children: [
              cover(album),
              FadeTransition(
                opacity: ReverseAnimation(
                  progress.drive(CurveTween(curve: const Interval(0, .25))),
                ),
                child: cover(replacement),
              ),
            ],
          );
    return Positioned.fill(
      child: AnimatedBuilder(
        animation: progress,
        child: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 142,
            height: 142 * 1.36,
            child: Column(
              children: [
                RepaintBoundary(child: image()),
                if ((index - position).abs() <= 7)
                  SizedBox(
                    height: 142 * 0.36,
                    child: FadeTransition(
                      opacity: progress.drive(
                        CurveTween(curve: const Interval(0.65, 1)),
                      ),
                      child: RepaintBoundary(
                        child: ClipRect(
                          child: ShaderMask(
                            blendMode: BlendMode.dstIn,
                            shaderCallback: (rect) => const LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Color(0x70ffffff), Color(0x00ffffff)],
                            ).createShader(rect),
                            child: OverflowBox(
                              alignment: Alignment.topCenter,
                              maxHeight: 142,
                              child: Transform.flip(
                                flipY: true,
                                child: image(),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        builder: (context, child) {
          final rect = Rect.lerp(source, destination, progress.value)!;
          return Opacity(
            opacity: hasSource ? 1 : progress.value,
            child: Transform(
              alignment: Alignment.topLeft,
              transform: Matrix4.identity()
                ..translateByDouble(rect.left, rect.top, 0, 1)
                ..scaleByDouble(rect.width / 142, rect.height / 142, 1, 1),
              child: child,
            ),
          );
        },
      ),
    );
  }
}
