import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:yap_chat/core/core.dart';
import 'package:yap_chat/features/profile/view/viewed_profile_navigation.dart';
import 'package:yap_chat/features/profile/widgets/widgets.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/features/recommendations/data/feed_media_frames.dart';
import 'package:yap_chat/repositories/feed/feed.dart';
import 'package:yap_chat/ui/ui.dart';

import 'feed_post_controls.dart';

class FeedInboxRow extends StatefulWidget {
  const FeedInboxRow({
    super.key,
    required this.item,
    required this.inbox,
    required this.actions,
    required this.onOpenPost,
  });

  final FeedInboxItem item;
  final FeedInboxCubit inbox;
  final FeedActionsCubit? actions;
  final ValueChanged<FeedInboxItem> onOpenPost;

  @override
  State<FeedInboxRow> createState() => _FeedInboxRowState();
}

class _FeedInboxRowState extends State<FeedInboxRow> {
  static const _avatarSize = 38.0;
  static const _avatarStride = 27.0;
  String? _openingActor;

  String _name(BuildContext context, FeedInboxActor actor) {
    final name = actor.displayName?.trim();
    if (name != null && name.isNotEmpty) return name;
    final username = actor.username?.trim();
    return username == null || username.isEmpty
        ? context.l10n.feedUnknownAuthor
        : '@$username';
  }

  Future<void> _openActor(FeedInboxActor actor) async {
    final actions = widget.actions;
    if (_openingActor != null ||
        !widget.inbox.active ||
        ModalRoute.isCurrentOf(context) == false ||
        actions?.beginProfile() == false) {
      return;
    }
    setState(() => _openingActor = actor.id);
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted ||
          !widget.inbox.active ||
          ModalRoute.isCurrentOf(context) == false ||
          !widget.inbox.state.entries.any(
            (entry) =>
                entry.item.id == widget.item.id &&
                entry.item.actors.any((visible) => visible.id == actor.id),
          )) {
        return;
      }
      await openViewedProfile(context, userId: actor.id, waitForClose: true);
      await WidgetsBinding.instance.endOfFrame;
    } finally {
      actions?.endProfile();
      if (mounted) setState(() => _openingActor = null);
    }
  }

  Widget _avatar(BuildContext context, FeedInboxActor actor) {
    final source = widget.inbox.repository;
    final path = actor.avatarPath;
    return Semantics(
      button: true,
      label: _name(context, actor),
      child: InkWell(
        onTap: () => _openActor(actor),
        customBorder: const CircleBorder(),
        child: HeroMode(
          enabled: _openingActor == actor.id,
          child: ProfileAvatarHero(
            profileId: _openingActor == actor.id ? actor.id : null,
            avatarUrl: actor.avatarUrl,
            avatarStoragePath: path,
            child: UserAvatar(
              size: _avatarSize,
              avatarUrl: path == null ? actor.avatarUrl : null,
              avatarRevision: path ?? actor.avatarUrl ?? actor.avatarRevision,
              preferAvatarLoader: path != null,
              avatarLoader: source is FeedRepository && path != null
                  ? () => source.loadAvatar(path, widget.inbox.account)
                  : null,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final actors = item.actors;
    final colors = context.colorScheme;
    final nameStyle = AppTextStyles.chatName.copyWith(color: colors.onSurface);
    final actionStyle = context.textTheme.bodyMedium?.copyWith(
      color: colors.onSurface,
    );
    final count = item.actorCount - actors.length;
    final postId = item.postId;
    final moderation = item.kind.isModeration;
    final canShowPhoto = item.commentPreview == null && item.thumbnail != null;
    return InkWell(
      onTap: postId == null ? null : () => widget.onOpenPost(item),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (moderation)
              SizedBox.square(
                dimension: _avatarSize,
                child: Icon(
                  Icons.shield_outlined,
                  color: colors.onSurfaceVariant,
                ),
              )
            else if (actors.isNotEmpty)
              SizedBox(
                width: _avatarSize + _avatarStride * (actors.length - 1),
                height: _avatarSize,
                child: Stack(
                  children: [
                    for (var i = actors.length - 1; i >= 0; i--)
                      PositionedDirectional(
                        start: i * _avatarStride,
                        child: _avatar(context, actors[i]),
                      ),
                  ],
                ),
              ),
            const SizedBox(width: 10),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  // On narrow screens and with large type the preview gives
                  // priority to the actor names and notification text.
                  final thumbnail =
                      canShowPhoto &&
                      constraints.maxWidth > 185 &&
                      MediaQuery.textScalerOf(context).scale(16) < 23;
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (actors.isNotEmpty)
                              Wrap(
                                spacing: 6,
                                children: [
                                  for (final actor in actors)
                                    InkWell(
                                      onTap: () => _openActor(actor),
                                      child: Text(
                                        _name(context, actor),
                                        style: nameStyle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  if (count > 0)
                                    Text(
                                      context.l10n.feedInboxOtherActors(count),
                                      style: actionStyle,
                                    ),
                                ],
                              ),
                            Text(
                              _description(context, item.kind),
                              style: actionStyle,
                            ),
                            if (item.commentPreview case final preview?)
                              Text(
                                preview,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: actionStyle?.copyWith(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                            FeedTimestamp(
                              timestamp: feedRelativeTime(
                                context,
                                item.occurredAt,
                              ),
                              maxWidth:
                                  constraints.maxWidth - (thumbnail ? 52 : 0),
                            ),
                          ],
                        ),
                      ),
                      if (thumbnail) ...[
                        const SizedBox(width: 8),
                        _InboxThumbnail(
                          key: ValueKey(item.thumbnail!.photo.thumbnailPath),
                          item: item,
                          inbox: widget.inbox,
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _description(BuildContext context, FeedInboxKind kind) {
    final l10n = context.l10n;
    return switch (kind) {
      FeedInboxKind.postLike => l10n.feedInboxPostLike,
      FeedInboxKind.postComment => l10n.feedInboxPostComment,
      FeedInboxKind.postRepost => l10n.feedInboxPostRepost,
      FeedInboxKind.postQuote => l10n.feedInboxPostQuote,
      FeedInboxKind.commentLike => l10n.feedInboxCommentLike,
      FeedInboxKind.commentReply => l10n.feedInboxCommentReply,
      FeedInboxKind.postModerated => l10n.feedInboxPostModerated,
      FeedInboxKind.commentModerated => l10n.feedInboxCommentModerated,
    };
  }
}

class _InboxThumbnail extends StatefulWidget {
  const _InboxThumbnail({super.key, required this.item, required this.inbox});

  final FeedInboxItem item;
  final FeedInboxCubit inbox;

  @override
  State<_InboxThumbnail> createState() => _InboxThumbnailState();
}

class _InboxThumbnailState extends State<_InboxThumbnail> {
  static const _size = 44.0;
  ui.Image? _frame;
  bool _loading = false;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) unawaited(_load());
  }

  @override
  void didUpdateWidget(_InboxThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.item, widget.item) &&
        _frame == null &&
        !_loading) {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    _started = true;
    final repository = widget.inbox.repository;
    if (repository is! FeedRepository) return;
    final thumbnail = widget.item.thumbnail!;
    final pixels = (_size * MediaQuery.devicePixelRatioOf(context)).ceil();
    bool stillNeeded() =>
        mounted &&
        widget.inbox.active &&
        widget.inbox.state.entries.any(
          (entry) =>
              entry.item.id == widget.item.id &&
              entry.item.thumbnail?.photo.thumbnailPath ==
                  thumbnail.photo.thumbnailPath,
        );
    _loading = true;
    try {
      final bytes = await repository.downloadInboxThumbnail(
        thumbnail,
        account: widget.inbox.account,
        stillNeeded: stillNeeded,
        networkAvailable: widget.inbox.networkAvailable,
      );
      if (!stillNeeded()) return;
      final frame = await decodeFeedFrame(bytes, pixels);
      if (!stillNeeded()) {
        frame.dispose();
        return;
      }
      setState(() => _frame = frame);
    } catch (_) {
      // Keep the media slot stable when the authorized object is unavailable.
    } finally {
      _loading = false;
    }
  }

  @override
  void dispose() {
    _frame?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(8),
    child: RawImage(
      image: _frame,
      width: _size,
      height: _size,
      fit: BoxFit.cover,
    ),
  );
}
