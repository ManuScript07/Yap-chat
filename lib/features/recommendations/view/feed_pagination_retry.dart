import 'package:flutter/material.dart';
import 'package:yap_chat/ui/ui.dart';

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
            child: PullRefreshIndicator(
              key: const ValueKey('feed_footer_retry_indicator'),
              opacity: retrying ? 1 : 0,
              progress: 1,
              spinning: retrying,
              size: 24,
              strokeWidth: 3,
            ),
          ),
        ),
      ],
    );
  }
}
