import 'package:material_ui/material_ui.dart';

import 'screensaver_view.dart';

Future<void> showScreensaverDemo(BuildContext context) {
  const duration = Duration(seconds: 322);
  final elapsed = Stopwatch()..start();
  return Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => Navigator.of(context).pop(),
        child: ColoredBox(
          color: Colors.black,
          child: ScreensaverView(
            title: 'Load Bearing',
            artwork: 'assets/albums/02_rooms_without_echo.jpg',
            readPosition: () => Duration(
              seconds: (42 + elapsed.elapsed.inSeconds) % duration.inSeconds,
            ),
          ),
        ),
      ),
    ),
  );
}
