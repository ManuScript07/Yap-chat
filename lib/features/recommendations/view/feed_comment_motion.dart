import 'package:flutter/material.dart';

const feedCommentMotionDuration = Duration(milliseconds: 180);

/// Collapses a measured row after its content has been removed from the list.
class FeedCommentExit extends StatelessWidget {
  const FeedCommentExit({super.key, required this.height});

  final double height;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: height, end: 0),
    duration: feedCommentMotionDuration,
    curve: Curves.easeInOutCubic,
    builder: (_, height, _) => SizedBox(height: height),
  );
}

class FeedCommentEntrance extends StatefulWidget {
  const FeedCommentEntrance({
    super.key,
    required this.animate,
    this.grow = false,
    required this.child,
  });

  final bool animate;
  final bool grow;
  final Widget child;

  @override
  State<FeedCommentEntrance> createState() => _FeedCommentEntranceState();
}

class _FeedCommentEntranceState extends State<FeedCommentEntrance> {
  late final bool _animate = widget.animate;
  late final bool _grow = widget.grow;

  @override
  Widget build(BuildContext context) => !_animate
      ? widget.child
      : TweenAnimationBuilder<double>(
          tween: Tween(begin: 0.0, end: 1.0),
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : feedCommentMotionDuration,
          curve: Curves.easeOutCubic,
          child: widget.child,
          builder: (context, value, child) {
            final faded = Opacity(opacity: value, child: child);
            if (_grow) {
              return ClipRect(
                child: Align(
                  alignment: Alignment.topCenter,
                  heightFactor: value,
                  child: faded,
                ),
              );
            }
            return Transform.translate(
              offset: Offset(0, 6 * (1 - value)),
              child: faded,
            );
          },
        );
}
