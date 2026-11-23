import 'dart:async';

import 'package:flutter/material.dart';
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

Widget photoReorderProxy(
  Widget child,
  int index,
  Animation<double> animation,
) => FadeTransition(
  opacity: animation.drive(Tween(begin: .76, end: 1.0)),
  child: ScaleTransition(
    scale: animation.drive(Tween(begin: 1.0, end: 1.03)),
    child: child,
  ),
);

class AnimatedPhotoStripTile extends StatelessWidget {
  const AnimatedPhotoStripTile({
    super.key,
    required this.extent,
    required this.removing,
    required this.child,
    this.animateInsertion = false,
  });

  static const duration = Duration(milliseconds: 280);
  final double extent;
  final bool removing;
  final bool animateInsertion;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    duration: duration,
    curve: Curves.easeInOutCubic,
    tween: Tween(
      begin: animateInsertion ? 0 : extent,
      end: removing ? 0 : extent,
    ),
    builder: (context, width, child) {
      final progress = (width / extent).clamp(0.0, 1.0);
      final fading = removing || animateInsertion;
      return SizedBox(
        width: width,
        child: ClipRect(
          child: Opacity(
            opacity: fading ? progress : 1,
            child: Transform.scale(
              scale: fading ? .94 + .06 * progress : 1,
              child: child,
            ),
          ),
        ),
      );
    },
    child: child,
  );
}

class PhotoReorderHandle extends StatelessWidget {
  const PhotoReorderHandle({
    super.key,
    required this.index,
    required this.feedback,
    required this.child,
    this.enabled = true,
  });

  final int index;
  final PhotoReorderFeedback feedback;
  final Widget child;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerMove: feedback.move,
    onPointerUp: (_) => feedback.finish(),
    onPointerCancel: (_) => feedback.finish(),
    child: ReorderableDelayedDragStartListener(
      index: index,
      enabled: enabled,
      child: child,
    ),
  );
}

class PhotoRemoveButton extends StatelessWidget {
  const PhotoRemoveButton({super.key, this.tooltip, required this.onPressed});

  final String? tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return IconButton.filled(
      tooltip: tooltip,
      onPressed: onPressed,
      style: IconButton.styleFrom(
        minimumSize: const Size.square(32),
        maximumSize: const Size.square(32),
        backgroundColor: colors.surface,
        foregroundColor: colors.onPrimary,
        padding: EdgeInsets.zero,
        shape: const CircleBorder(),
      ),
      icon: const Icon(Icons.close_rounded, size: 21),
    );
  }
}
