import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

/// Matches the horizontal drag feedback of the profile photo editor.
class PhotoReorderFeedback {
  static const _distancePerTick = 28.0;
  var _active = false;
  var _distance = 0.0;

  void start() {
    _active = true;
    _distance = 0;
    unawaited(HapticFeedback.mediumImpact());
  }

  void move(PointerMoveEvent event) {
    if (!_active || event.delta.dx == 0) return;
    _distance += event.delta.dx.abs();
    if (_distance < _distancePerTick) return;
    _distance %= _distancePerTick;
    unawaited(HapticFeedback.selectionClick());
  }

  void finish() {
    _active = false;
    _distance = 0;
  }
}
