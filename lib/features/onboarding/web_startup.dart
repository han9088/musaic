import 'package:flutter/widgets.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../services/browser/startup_overlay_stub.dart'
    if (dart.library.js_interop) '../../services/browser/startup_overlay_web.dart';
import '../artwork/presentation/initial_artwork_scope.dart';
import 'gesture_guide_spotlight.dart';

class WebStartup {
  final artwork = InitialArtwork();
  final _spotlightReady = GestureGuideSpotlight.preload();

  Future<void> reveal(VoidCallback onReady) async {
    final binding = WidgetsBinding.instance;
    // The first frame may only contain the catalog's loading placeholder.
    await binding.endOfFrame;
    await Future.wait([
      binding.waitUntilFirstFrameRasterized,
      artwork.waitForCovers(),
      _spotlightReady,
      _waitForFonts(),
    ]);
    onReady();
    await binding.endOfFrame;
    removeStartupOverlay();
  }

  Future<void> _waitForFonts() async {
    try {
      await GoogleFonts.pendingFonts();
    } catch (_) {
      // Flutter can render the first screen with its fallback fonts.
    }
  }
}
