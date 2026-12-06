import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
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
    required this.insets,
    required this.inbox,
    required this.actions,
    required this.onOpen,
    required this.thumbnailsReady,
  });

  static const _avatarSize = 38.0;
  static const _verticalPadding = 12.0;
  static const minimumHeight = _avatarSize + _verticalPadding * 2;

  final FeedInboxItem item;
  final EdgeInsets insets;
  final FeedInboxCubit inbox;
  final FeedActionsCubit? actions;
  final ValueChanged<FeedInboxItem> onOpen;
  final ValueListenable<bool> thumbnailsReady;

  @override
  State<FeedInboxRow> createState() => _FeedInboxRowState();
}

class _FeedInboxRowState extends State<FeedInboxRow> {
  static final _whitespace = RegExp(r'\s+');
  final _actorTaps = <String, TapGestureRecognizer>{};
  String? _openingActor;

  @override
  void didUpdateWidget(covariant FeedInboxRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    for (final actor in oldWidget.item.actors) {
      if (!widget.item.actors.any((current) => current.id == actor.id)) {
        _actorTaps.remove(actor.id)?.dispose();
      }
    }
  }

  @override
  void dispose() {
    for (final tap in _actorTaps.values) {
      tap.dispose();
    }
    super.dispose();
  }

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

  Widget _avatar(
    BuildContext context,
    FeedInboxActor actor, {
    double size = FeedInboxRow._avatarSize,
  }) {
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
              size: size,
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

  Widget _avatarGroup(BuildContext context, List<FeedInboxActor> actors) {
    final count = actors.length.clamp(2, 3);
    final size = count == 2 ? 29.0 : 24.0;
    final step = (FeedInboxRow._avatarSize - size) / (count - 1);
    final border = BoxDecoration(
      borderRadius: BorderRadius.circular(size * AvatarGeometry.cornerFraction),
      border: Border.all(color: context.scaffoldBackgroundColor),
    );
    return SizedBox.square(
      dimension: FeedInboxRow._avatarSize,
      child: Stack(
        children: [
          for (var index = count - 1; index >= 0; index--)
            PositionedDirectional(
              key: ValueKey(actors[index].id),
              start: index * step,
              top: (count - 1 - index) * step,
              child: DecoratedBox(
                position: DecorationPosition.foreground,
                decoration: border,
                child: _avatar(context, actors[index], size: size),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final actors = item.actors;
    final colors = context.colorScheme;
    final canOpen =
        item.postId != null ||
        (item.decisionId != null &&
            widget.inbox.repository is IFeedInboxModerationRepository);
    final message = _message(context, item);
    final thumbnail = item.commentPreview == null ? item.thumbnail : null;
    final body = thumbnail == null
        ? message
        : LayoutBuilder(
            builder: (context, constraints) {
              // Keep room for the text at large font scales.
              if (constraints.maxWidth <= 185 ||
                  MediaQuery.textScalerOf(context).scale(16) >= 23) {
                return message;
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: message),
                  const SizedBox(width: 8),
                  _InboxThumbnail(
                    key: ValueKey(thumbnail.photo.thumbnailPath),
                    item: item,
                    inbox: widget.inbox,
                    ready: widget.thumbnailsReady,
                  ),
                ],
              );
            },
          );
    final content = switch (actors) {
      [final actor] => _withLeading(_avatar(context, actor), body),
      [_, _, ...] => _withLeading(_avatarGroup(context, actors), body),
      _ when item.kind.isModeration => _withLeading(
        SizedBox.square(
          dimension: FeedInboxRow._avatarSize,
          child: Icon(Icons.shield_outlined, color: colors.onSurfaceVariant),
        ),
        body,
      ),
      _ => body,
    };
    return InkWell(
      onTap: canOpen ? () => widget.onOpen(item) : null,
      highlightColor: colors.primary.withValues(alpha: .14),
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: FeedInboxRow.minimumHeight,
        ),
        child: Padding(
          padding: widget.insets.add(
            const EdgeInsets.symmetric(vertical: FeedInboxRow._verticalPadding),
          ),
          child: content,
        ),
      ),
    );
  }

  Widget _withLeading(Widget leading, Widget body) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      leading,
      const SizedBox(width: 8),
      Expanded(child: body),
    ],
  );

  Widget _message(BuildContext context, FeedInboxItem item) {
    final l10n = context.l10n;
    final colors = context.colorScheme;
    final actors = item.actors;
    final more = item.actorCount - actors.length;
    final otherActors = item.actorCountIsLowerBound
        ? l10n.feedInboxOtherActorsAtLeast
        : l10n.feedInboxOtherActors;
    final nameStyle = AppTextStyles.chatName.copyWith(
      fontSize: 15,
      fontWeight: FontWeight.w700,
      height: 1.2,
    );
    final actionStyle = AppTextStyles.feedPostBody.copyWith(
      fontSize: 15,
      height: 1.2,
      color: colors.onSurface,
    );
    final description = switch (item.kind) {
      FeedInboxKind.postLike => l10n.feedInboxPostLike,
      FeedInboxKind.postComment => l10n.feedInboxPostComment(item.actorCount),
      FeedInboxKind.postRepost => l10n.feedInboxPostRepost(item.actorCount),
      FeedInboxKind.postQuote => l10n.feedInboxPostQuote(item.actorCount),
      FeedInboxKind.commentLike => l10n.feedInboxCommentLike,
      FeedInboxKind.commentReply => l10n.feedInboxCommentReply(item.actorCount),
      FeedInboxKind.postModerated => l10n.feedInboxPostModerated,
      FeedInboxKind.commentModerated => l10n.feedInboxCommentModerated,
    };
    final preview =
        item.commentPreview?.replaceAll(_whitespace, ' ').trim() ?? '';
    final time = feedRelativeTime(context, item.occurredAt);
    return Text.rich(
      TextSpan(
        children: [
          for (final (index, actor) in actors.indexed) ...[
            if (index > 0)
              TextSpan(
                text: index == actors.length - 1 && more <= 0
                    ? ' ${l10n.feedInboxAnd} '
                    : ', ',
              ),
            TextSpan(
              text: _name(context, actor),
              style: nameStyle,
              recognizer: _actorTaps.putIfAbsent(
                actor.id,
                TapGestureRecognizer.new,
              )..onTap = () => _openActor(actor),
            ),
          ],
          if (actors.isNotEmpty && more > 0)
            TextSpan(text: ' ${otherActors(more)}'),
          TextSpan(
            text:
                '${actors.isEmpty ? '' : ' '}$description${preview.isEmpty ? '' : ':'}',
          ),
          if (preview.isNotEmpty)
            TextSpan(
              text: ' $preview',
              style: TextStyle(color: colors.onSurfaceVariant),
            ),
          TextSpan(
            text: ' ${time.replaceAll(' ', '\u00a0')}',
            style: feedTimestampStyle(context),
          ),
        ],
      ),
      style: actionStyle,
    );
  }
}

class _InboxThumbnail extends StatefulWidget {
  const _InboxThumbnail({
    super.key,
    required this.item,
    required this.inbox,
    required this.ready,
  });

  final FeedInboxItem item;
  final FeedInboxCubit inbox;
  final ValueListenable<bool> ready;

  @override
  State<_InboxThumbnail> createState() => _InboxThumbnailState();
}

class _InboxThumbnailState extends State<_InboxThumbnail> {
  static const _size = 44.0;
  ui.Image? _frame;
  bool _loading = false;
  bool _started = false;

  @override
  void initState() {
    super.initState();
    widget.ready.addListener(_startIfReady);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _startIfReady();
  }

  void _startIfReady() {
    if (widget.ready.value && !_started) unawaited(_load());
  }

  @override
  void didUpdateWidget(_InboxThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ready != widget.ready) {
      oldWidget.ready.removeListener(_startIfReady);
      widget.ready.addListener(_startIfReady);
    }
    if (!identical(oldWidget.item, widget.item) &&
        _frame == null &&
        !_loading) {
      _started = false;
    }
    _startIfReady();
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
    widget.ready.removeListener(_startIfReady);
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
