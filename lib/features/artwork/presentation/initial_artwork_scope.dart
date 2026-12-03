import 'dart:async';

import 'package:flutter/widgets.dart';

/// Tracks the mounted covers that supply the first artwork frame.
class InitialArtwork {
  final _ready = Completer<void>();
  int _pending = 0;
  bool _waiting = false;

  VoidCallback? track() {
    if (_ready.isCompleted) return null;
    _pending++;
    return () {
      _pending--;
      _completeIfReady();
    };
  }

  Future<void> waitForCovers() {
    _waiting = true;
    _completeIfReady();
    return _ready.future;
  }

  void _completeIfReady() {
    if (_waiting && _pending == 0 && !_ready.isCompleted) _ready.complete();
  }
}

class InitialArtworkScope extends InheritedWidget {
  const InitialArtworkScope({
    super.key,
    required this.artwork,
    required super.child,
  });

  final InitialArtwork artwork;

  static InitialArtwork? read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<InitialArtworkScope>()?.artwork;

  @override
  bool updateShouldNotify(InitialArtworkScope oldWidget) => false;
}
