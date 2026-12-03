import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musaic/features/pocket_protection/pocket_touch_guard.dart';

void main() {
  testWidgets('coverage cancels current touches and blocks new ones', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final sensor = StreamController<bool>.broadcast();
    addTearDown(sensor.close);
    var taps = 0;
    await tester.pumpWidget(
      PocketTouchGuard(
        enabled: true,
        proximityEvents: () => sensor.stream,
        child: GestureDetector(
          onTap: () => taps++,
          behavior: HitTestBehavior.opaque,
          child: const SizedBox.expand(),
        ),
      ),
    );

    const location = Offset(40, 40);
    final pressBeforeCover = await tester.startGesture(location);
    sensor.add(true);
    await tester.pump();
    await pressBeforeCover.up();
    expect(taps, 0);

    final pressWhileCovered = await tester.startGesture(location);
    sensor.add(false);
    await tester.pump();
    await pressWhileCovered.up();
    expect(taps, 0);

    await tester.tapAt(location);
    expect(taps, 1);

    sensor.add(true);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(sensor.hasListener, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    expect(sensor.hasListener, isFalse);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(sensor.hasListener, isTrue);
    expect(
      tester.widget<AbsorbPointer>(find.byType(AbsorbPointer)).absorbing,
      isFalse,
    );
    sensor.add(true);
    await tester.pump();
    sensor.addError(StateError('sensor unavailable'));
    await tester.pump();
    await tester.tapAt(location);
    expect(taps, 2);
  });
}
