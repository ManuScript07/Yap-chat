import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:yap_chat/core/core.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/repositories/feed/feed.dart';
import 'package:yap_chat/ui/ui.dart';

class FeedPublishingFeedback extends StatefulWidget {
  const FeedPublishingFeedback({
    super.key,
    required this.child,
    required this.openPost,
  });

  final Widget child;
  final ValueChanged<String> openPost;

  @override
  State<FeedPublishingFeedback> createState() => _FeedPublishingFeedbackState();
}

class _FeedPublishingFeedbackState extends State<FeedPublishingFeedback> {
  StreamSubscription<FeedPostDelivery>? _delivery;

  @override
  void initState() {
    super.initState();
    final publisher = context.read<FeedPostPublisher?>();
    if (publisher == null) return;
    final accounts = context.read<AccountSessionController>();
    _delivery = publisher.deliveries.listen((event) async {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted || !accounts.isCurrent(event.account)) return;
      final l10n = context.l10n;
      if (event.post case final post?) {
        final actions = context.read<FeedAccountScope?>()?.actionsFor(
          event.account,
        );
        if (actions != null) {
          final old = actions.publicationCache.readPost(post.id)?.post;
          final saved = event.submission.isEditable && old != null
              ? old.withEditedContent(post)
              : post;
          actions.publicationCache.writePost(
            saved,
            allowed: () => actions.canShow(saved),
          );
          if (!event.submission.isEditable &&
              post.isRepost &&
              post.text.isEmpty) {
            actions.recordPlainRepost(post);
          }
        }
        showAppSnackBar(
          context,
          message: event.submission.isEditable
              ? l10n.feedComposerSaved
              : l10n.feedComposerPublished,
          type: SnackBarType.success,
          actionLabel: l10n.feedComposerOpen,
          onActionPressed: () {
            if (accounts.isCurrent(event.account)) widget.openPost(post.id);
          },
        );
        return;
      }
      final message = switch (event.failure) {
        'post_location_expired' => l10n.feedComposerLocationExpired,
        'photo_reservation_expired' ||
        'photo_rejected' ||
        'photo_missing' => l10n.feedComposerPhotoRejected,
        'post_version_conflict' => l10n.feedComposerConflict,
        'feed_plain_repost_once_idx' ||
        'plain_repost_already_exists' => l10n.feedComposerDuplicate,
        _ => l10n.feedComposerFailed,
      };
      showAppSnackBar(
        context,
        message: message,
        type: SnackBarType.error,
        actionLabel: event.retryable ? l10n.feedRetry : null,
        onActionPressed: event.retryable
            ? () => unawaited(_retry(publisher, event))
            : null,
      );
    });
  }

  Future<void> _retry(
    FeedPostPublisher publisher,
    FeedPostDelivery event,
  ) async {
    try {
      await publisher.retry(event.account, event.submission.id);
    } catch (_) {
      if (mounted) {
        showAppSnackBar(
          context,
          message: context.l10n.feedComposerFailed,
          type: SnackBarType.error,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;

  @override
  void dispose() {
    unawaited(_delivery?.cancel());
    super.dispose();
  }
}
