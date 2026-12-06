import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:yap_chat/core/core.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/repositories/feed/feed.dart';
import 'package:yap_chat/ui/ui.dart';

import 'feed_action_button.dart';

ButtonStyle feedCommentActionStyle(Color color) =>
    FeedActionButton.style(AlignmentDirectional.centerStart).copyWith(
      foregroundColor: WidgetStatePropertyAll(color),
      textStyle: WidgetStatePropertyAll(
        AppTextStyles.metadata.copyWith(fontWeight: FontWeight.w600),
      ),
    );

class FeedCommentDeliveryStatus extends StatelessWidget {
  const FeedCommentDeliveryStatus({
    super.key,
    required this.entry,
    required this.actions,
    this.showText = false,
  });

  final FeedCommentOutboxEntry entry;
  final FeedActionsCubit actions;
  final bool showText;

  Future<void> _discard(BuildContext context, FeedCommentOutbox outbox) async {
    if (!actions.active || ModalRoute.isCurrentOf(context) == false) return;
    final l10n = context.l10n;
    final confirmed = await showConfirmationDialog(
      context,
      title: l10n.feedCommentDiscardLocal,
      content: l10n.feedCommentDiscardConfirmation,
      confirmLabel: l10n.feedComposerCancelConfirm,
      cancelLabel: l10n.feedComposerCancelDecline,
    );
    if (confirmed != true || !context.mounted || !actions.active) return;
    await _perform(
      context,
      () => outbox.discardFailed(actions.account, entry.id),
    );
  }

  Future<void> _perform(
    BuildContext context,
    Future<void> Function() operation,
  ) async {
    if (!actions.active) return;
    try {
      await operation();
    } catch (_) {
      if (context.mounted && actions.active) {
        showAppSnackBar(
          context,
          message: context.l10n.feedActionFailed,
          type: SnackBarType.error,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final outbox = actions.outbox;
    if (outbox == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: outbox.statusChanges,
      builder: (context, _) => _status(context, outbox),
    );
  }

  Widget _status(BuildContext context, FeedCommentOutbox outbox) {
    final l10n = context.l10n;
    final colors = context.colorScheme;
    final failure = entry.failure;
    final sending = outbox.isSending(entry.id);
    final showActions = !sending && failure != null;
    final status = switch ((sending, failure)) {
      (true, _) => l10n.feedCommentSending,
      (_, FeedCommentFailure.postUnavailable) =>
        l10n.feedCommentPostUnavailable,
      (_, FeedCommentFailure.replyUnavailable) =>
        l10n.feedCommentReplyUnavailable,
      (_, FeedCommentFailure.exhausted || FeedCommentFailure.unconfirmed) =>
        l10n.feedCommentUnconfirmed,
      (_, FeedCommentFailure.rejected) => l10n.feedCommentSendFailed,
      _ when outbox.isOffline => l10n.feedCommentWaitingForNetwork,
      (_, FeedCommentFailure.retryScheduled) => l10n.feedCommentRetryScheduled,
      _ => l10n.feedCommentQueued,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showText) Text(entry.text, style: context.textTheme.bodyMedium),
        Semantics(
          liveRegion: showActions,
          child: Text(
            status,
            style: context.textTheme.bodySmall?.copyWith(
              color: showActions && failure != FeedCommentFailure.retryScheduled
                  ? colors.error
                  : colors.outline,
            ),
          ),
        ),
        if (showActions)
          Wrap(
            spacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (failure.canRetry)
                TextButton(
                  style: feedCommentActionStyle(colors.outline),
                  onPressed: () => _perform(
                    context,
                    () =>
                        outbox.retryFailed(actions.account, entry.id, failure),
                  ),
                  child: Text(l10n.feedRetry),
                ),
              TextButton(
                style: feedCommentActionStyle(colors.error),
                onPressed: () => _discard(context, outbox),
                child: Text(l10n.cancel.toLowerCase()),
              ),
              IconButton(
                tooltip: l10n.feedCommentCopyText,
                icon: const Icon(Icons.copy_outlined, size: 18),
                onPressed: () async {
                  if (actions.active) {
                    await Clipboard.setData(ClipboardData(text: entry.text));
                  }
                },
              ),
            ],
          ),
      ],
    );
  }
}
