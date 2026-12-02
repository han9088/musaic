import 'package:flutter_test/flutter_test.dart';
import 'package:musaic/features/coverflow/coverflow_motion.dart';

void main() {
  test('Cover Flow motion keeps settled position and tilt', () {
    final motion = CoverFlowMotion(position: 2, tilt: 0);
    motion.target = 2;
    expect(motion.advance(Duration.zero, reduced: false).changed, isFalse);
    final frame = motion.advance(
      const Duration(milliseconds: 16),
      reduced: false,
    );
    expect(frame.changed, isTrue);
    expect(frame.settled, isTrue);
    expect(motion.position, 2);
    expect(motion.tilt, 0);
  });

  test('movement rate scales scrolling, dragging and release velocity', () {
    final motion = CoverFlowMotion(position: 0, tilt: 0, movementRate: 1.1);
    const stride = 112.0;

    motion.scroll(100, Duration.zero, stride);
    expect(motion.position, closeTo(1.1, 1e-9));
    motion.endScroll();

    motion.startDrag(Duration.zero);
    motion.updateDrag(-100, const Duration(milliseconds: 100), stride);
    expect(motion.position, closeTo(2.2, 1e-9));
    motion.endDrag(-1000, stride);
    expect(motion.velocity, closeTo(11 * (0.65 * 0.65 + 0.35), 1e-9));
  });

  test('short swipe detection remains direction and cadence sensitive', () {
    final motion = CoverFlowMotion(position: 0, tilt: 0);
    motion.dragDistance = 30;
    motion.lastDrag = const Duration(milliseconds: 100);
    motion.recordShortSwipe();
    expect(motion.shortSwipeCount, 1);
    motion.dragDistance = 35;
    motion.lastDrag = const Duration(milliseconds: 300);
    motion.recordShortSwipe();
    expect(motion.shortSwipeCount, 2);
    motion.dragDistance = -30;
    motion.lastDrag = const Duration(milliseconds: 350);
    motion.recordShortSwipe();
    expect(motion.shortSwipeCount, 1);
  });
}
