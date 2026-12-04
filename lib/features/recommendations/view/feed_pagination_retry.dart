import 'package:flutter/material.dart';
import 'package:yap_chat/ui/ui.dart';

import 'feed_action_button.dart';

const feedPaginationIndicatorSize = 22.0;

TextStyle feedPaginationLabelStyle(BuildContext context) =>
    (Theme.of(context).textTheme.labelLarge ?? const TextStyle()).copyWith(
      fontWeight: FontWeight.w700,
    );

PullRefreshIndicator feedPaginationIndicator({
  Key? key,
  double opacity = 1,
  bool spinning = true,
}) => PullRefreshIndicator(
  key: key,
  opacity: opacity,
  progress: 1,
  spinning: spinning,
  size: feedPaginationIndicatorSize,
  strokeWidth: 2.5,
);

class FeedPaginationAction extends StatelessWidget {
  const FeedPaginationAction({
    super.key,
    required this.label,
    required this.onPressed,
    this.alignment = Alignment.center,
  });

  final String label;
  final VoidCallback? onPressed;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onPressed,
    style: FeedActionButton.style(alignment).copyWith(
      textStyle: WidgetStatePropertyAll(feedPaginationLabelStyle(context)),
    ),
    child: Text(label),
  );
}

class FeedPaginationRetry extends StatelessWidget {
  const FeedPaginationRetry({
    super.key,
    required this.label,
    required this.retrying,
    required this.onPressed,
  });

  final String label;
  final bool retrying;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    return Stack(
      alignment: Alignment.center,
      children: [
        ExcludeSemantics(
          excluding: retrying,
          child: IgnorePointer(
            ignoring: retrying,
            child: ExcludeFocus(
              excluding: retrying,
              child: AnimatedOpacity(
                opacity: retrying ? 0 : 1,
                duration: duration,
                child: RetryPillButton(label: label, onPressed: onPressed),
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: feedPaginationIndicator(
              key: const ValueKey('feed_footer_retry_indicator'),
              opacity: retrying ? 1 : 0,
              spinning: retrying,
            ),
          ),
        ),
      ],
    );
  }
}
