import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:yap_chat/core/core.dart';
import 'package:yap_chat/features/profile/widgets/widgets.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/repositories/repositories.dart';
import 'package:yap_chat/ui/ui.dart';

import 'feed_composer_navigation.dart';

class FeedPostAuthorAvatar extends StatelessWidget {
  const FeedPostAuthorAvatar({
    super.key,
    required this.post,
    required this.timeline,
    required this.visible,
    required this.size,
    required this.heroEnabled,
    this.onOpenProfile,
  });

  final FeedPost post;
  final FeedCubit timeline;
  final bool visible;
  final double size;
  final bool heroEnabled;
  final VoidCallback? onOpenProfile;

  @override
  Widget build(BuildContext context) => FeedAuthorAvatar(
    authorId: post.authorId,
    avatarUrl: post.avatarUrl,
    avatarPath: post.avatarPath,
    avatarRevision: post.avatarRevision,
    timeline: timeline,
    visible: visible,
    size: size,
    heroEnabled: heroEnabled,
    onOpenProfile: onOpenProfile,
  );
}

class FeedAuthorAvatar extends StatelessWidget {
  const FeedAuthorAvatar({
    super.key,
    required this.authorId,
    this.avatarUrl,
    this.avatarPath,
    this.avatarRevision,
    this.avatarImage,
    required this.timeline,
    this.visible = true,
    required this.heroEnabled,
    required this.size,
    this.onOpenProfile,
  });

  final String? authorId, avatarUrl, avatarPath, avatarRevision;
  final ImageProvider? avatarImage;
  final FeedCubit timeline;
  final bool visible, heroEnabled;
  final double size;
  final VoidCallback? onOpenProfile;

  @override
  Widget build(BuildContext context) {
    final path = avatarPath;
    final repository = timeline.repository;
    // The feed stops being current during a push. Keep both the selected
    // Hero and its image available to the Navigator for the whole transition.
    final showAvatar = visible || heroEnabled;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onOpenProfile ?? () {},
      excludeFromSemantics: onOpenProfile == null,
      child: HeroMode(
        enabled: heroEnabled,
        child: ProfileAvatarHero(
          profileId: heroEnabled ? authorId : null,
          avatarUrl: avatarUrl,
          avatarStoragePath: path,
          child: UserAvatar(
            size: size,
            avatarImage: showAvatar ? avatarImage : null,
            avatarUrl: showAvatar && path == null ? avatarUrl : null,
            avatarRevision: path ?? avatarUrl ?? avatarRevision,
            preferAvatarLoader: path != null,
            avatarLoader:
                showAvatar &&
                    avatarImage == null &&
                    path != null &&
                    repository is FeedRepository
                ? () => repository.loadAvatar(path, timeline.account)
                : null,
          ),
        ),
      ),
    );
  }
}

class FeedPostHeader extends StatelessWidget {
  const FeedPostHeader({
    super.key,
    required this.post,
    required this.timeline,
    required this.details,
    required this.avatar,
    this.onOpenProfile,
    this.onOpenReposter,
  });

  final FeedPost post;
  final FeedCubit timeline;
  final bool details;
  final FeedPostAuthorAvatar avatar;
  final VoidCallback? onOpenProfile;
  final VoidCallback? onOpenReposter;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final actions = timeline.actions;
    final own = post.authorId == timeline.account.userId;
    final reposter = !details && timeline.tab != FeedTab.friends
        ? post.repostedBy
        : null;
    final hasLocation = post.coordinates != null || post.nearby;
    final author = FeedPostAuthorLine(
      post: post,
      showTimestamp: !details,
      onOpenProfile: onOpenProfile,
      avatarSize: hasLocation ? null : avatar.size,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (reposter != null)
          _FeedRepostAttribution(
            username: reposter.username,
            onOpenProfile: onOpenReposter,
          ),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            avatar,
            const SizedBox(width: 10),
            Expanded(
              child: hasLocation
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        author,
                        FeedPostLocation(post: post, actions: actions),
                      ],
                    )
                  : author,
            ),
            if (actions != null && !own)
              BlocSelector<
                FeedActionsCubit,
                FeedActionsState,
                (FeedFollowState?, bool)
              >(
                bloc: actions,
                selector: (state) => (
                  actions.followFor(post),
                  state.busy.contains('author:${post.authorId}'),
                ),
                builder: (context, selected) {
                  final (follow, busy) = selected;
                  if (follow == null ||
                      !follow.canFollow && !follow.following) {
                    return const SizedBox.shrink();
                  }
                  return Padding(
                    padding: const EdgeInsetsDirectional.only(start: 4),
                    child: Tooltip(
                      message: follow.following
                          ? l10n.feedUnfollow
                          : l10n.feedFollow,
                      child: PrimaryIconButton(
                        width: 44,
                        height: 36,
                        iconSize: 20,
                        icon: follow.following
                            ? Icons.how_to_reg_rounded
                            : Icons.person_add_rounded,
                        muted: follow.following,
                        busy: busy,
                        onTap: () =>
                            _changeFollow(context, actions, follow.following),
                      ),
                    ),
                  );
                },
              ),
            IconButton(
              tooltip: l10n.feedPostOptions,
              alignment: AlignmentDirectional.centerEnd,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 36, height: 36),
              style: const ButtonStyle(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              icon: const Icon(Icons.more_vert),
              onPressed: () => _showOptions(context),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _changeFollow(
    BuildContext context,
    FeedActionsCubit actions,
    bool following,
  ) async {
    if (following) {
      final l10n = context.l10n;
      final confirmed = await showConfirmationDialog(
        context,
        title: l10n.feedUnfollow,
        content: l10n.feedConfirmUnfollow,
        confirmLabel: l10n.feedUnfollow,
        cancelLabel: l10n.cancel.toLowerCase(),
      );
      if (confirmed != true || !context.mounted) return;
    }
    if (actions.followFor(post)?.following != following) return;
    await _perform(context, () => actions.toggleFollow(post));
  }

  Future<void> _showOptions(BuildContext context) async {
    final l10n = context.l10n;
    final actions = timeline.actions;
    final blocks = context.read<IBlocklistRepository?>();
    final publisher = context.read<FeedPostPublisher?>();
    final own = post.authorId == timeline.account.userId;
    final selected = await _options(context, [
      (Icons.link_rounded, l10n.feedCopyLink, 'copy'),
      if (own && publisher != null && (!post.isRepost || post.text.isNotEmpty))
        (Icons.edit_rounded, l10n.feedComposerEdit, 'edit'),
      if (own && publisher != null && actions != null)
        (Icons.delete_outline_rounded, l10n.feedComposerDelete, 'delete'),
      if (actions != null && !own)
        (Icons.flag_rounded, l10n.feedReport, 'report'),
      if (actions != null &&
          !own &&
          !details &&
          timeline.tab == FeedTab.forYou &&
          post.delivery?.expiresAt.isAfter(DateTime.now()) == true)
        (Icons.visibility_off_rounded, l10n.feedLessSimilar, 'less'),
      if (blocks != null && !own)
        (Icons.block_rounded, l10n.feedBlock, 'block'),
    ]);
    if (!context.mounted ||
        !timeline.isCurrentAccount() ||
        actions?.canShow(post) == false) {
      return;
    }
    switch (selected) {
      case 'edit':
        await _perform(context, () async {
          final current = post.version != null
              ? post
              : await actions?.repository.getPost(post.id, timeline.account);
          if (!context.mounted || current?.version == null) return;
          await openFeedComposer(context, edit: current);
        });
      case 'delete':
        final confirmed = await showConfirmationDialog(
          context,
          title: l10n.feedComposerDelete,
          content: l10n.feedComposerConfirmDelete,
          confirmLabel: l10n.feedComposerDelete,
          cancelLabel: l10n.cancel.toLowerCase(),
        );
        if (confirmed == true && context.mounted) {
          await _perform(
            context,
            () => actions!.deleteOwnPost(post, publisher!),
          );
        }
      case 'copy':
        await _perform(
          context,
          () => Clipboard.setData(
            ClipboardData(text: _postLink(post).toString()),
          ),
        );
      case 'report':
        final reason = await showFeedReportReason(
          context,
          timeline.isCurrentAccount,
        );
        if (reason != null && context.mounted) {
          await _perform(context, () => actions!.report(post, reason));
        }
      case 'less':
        await _perform(context, () => actions!.act(post, lessSimilar: true));
      case 'block':
        final confirmed = await showConfirmationDialog(
          context,
          title: l10n.viewedProfileBlockTitle.toLowerCase(),
          content: l10n.viewedProfileBlockContent(
            post.authorName ?? l10n.feedUnknownAuthor,
          ),
          confirmLabel: l10n.feedBlock,
          cancelLabel: l10n.cancel.toLowerCase(),
        );
        if (confirmed == true &&
            context.mounted &&
            timeline.isCurrentAccount()) {
          await _perform(
            context,
            () => blocks!.blockUser(
              BlockedUser(
                id: post.authorId,
                username: post.username ?? '',
                displayName: post.authorName ?? '',
                blockedAt: DateTime.now(),
                avatarUrl: post.avatarUrl,
                avatarStoragePath: post.avatarPath,
              ),
            ),
          );
        }
    }
  }
}

class _FeedRepostAttribution extends StatefulWidget {
  const _FeedRepostAttribution({required this.username, this.onOpenProfile});

  final String username;
  final VoidCallback? onOpenProfile;

  @override
  State<_FeedRepostAttribution> createState() => _FeedRepostAttributionState();
}

class _FeedRepostAttributionState extends State<_FeedRepostAttribution> {
  final _tap = TapGestureRecognizer();

  @override
  Widget build(BuildContext context) {
    _tap.onTap = widget.onOpenProfile;
    final colors = context.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: '@${widget.username}',
              recognizer: _tap.onTap == null ? null : _tap,
              style: TextStyle(
                color: colors.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
            TextSpan(text: ' ${context.l10n.feedSharedPost}'),
          ],
        ),
        style: (context.textTheme.bodySmall ?? const TextStyle()).copyWith(
          color: colors.outline,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _tap.dispose();
    super.dispose();
  }
}

class FeedPostAuthorLine extends StatelessWidget {
  const FeedPostAuthorLine({
    super.key,
    required this.post,
    this.onOpenProfile,
    this.showTimestamp = true,
    this.fontSize = 16,
    this.avatarSize,
  });

  final FeedPost post;
  final VoidCallback? onOpenProfile;
  final bool showTimestamp;
  final double fontSize;
  final double? avatarSize;

  @override
  Widget build(BuildContext context) {
    final author = FeedPostAuthorName(
      name: post.authorName,
      onOpenProfile: onOpenProfile,
      fontSize: fontSize,
    );
    final line = showTimestamp ? _withTimestamp(context, author) : author;
    if (avatarSize case final size?) {
      return ConstrainedBox(
        constraints: BoxConstraints(minHeight: size),
        child: Align(
          alignment: const AlignmentDirectional(-1, -.2),
          child: line,
        ),
      );
    }
    return line;
  }

  Widget _withTimestamp(BuildContext context, Widget author) {
    final time = feedRelativeTime(context, post.createdAt);
    final timestamp = post.edited ? '$time · ${context.l10n.feedEdited}' : time;
    return LayoutBuilder(
      builder: (context, constraints) => Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Flexible(child: author),
          const SizedBox(width: 6),
          FeedTimestamp(
            timestamp: timestamp,
            maxWidth: constraints.maxWidth * .55,
          ),
        ],
      ),
    );
  }
}

class FeedPostAuthorName extends StatelessWidget {
  const FeedPostAuthorName({
    super.key,
    required this.name,
    required this.onOpenProfile,
    this.fontSize = 16,
  });

  final String? name;
  final VoidCallback? onOpenProfile;
  final double fontSize;

  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onOpenProfile ?? () {},
    excludeFromSemantics: onOpenProfile == null,
    child: Text(
      name ?? context.l10n.feedUnknownAuthor,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppTextStyles.chatName.copyWith(
        fontSize: fontSize,
        color: context.colorScheme.onSurface,
      ),
    ),
  );
}

class FeedTimestamp extends StatelessWidget {
  const FeedTimestamp({
    super.key,
    required this.timestamp,
    required this.maxWidth,
  });

  final String timestamp;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final style = _metadataStyle(context).copyWith(fontWeight: FontWeight.w600);
    final scaler = MediaQuery.textScalerOf(context);
    final effectiveStyle = DefaultTextStyle.of(context).style.merge(style);
    final painter = TextPainter(
      text: TextSpan(
        text: timestamp,
        style: MediaQuery.boldTextOf(context)
            ? effectiveStyle.merge(const TextStyle(fontWeight: FontWeight.bold))
            : effectiveStyle,
      ),
      textDirection: Directionality.of(context),
      locale: Localizations.localeOf(context),
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    final fontSize = style.fontSize!;
    final fit = width > maxWidth
        ? TextScaler.linear(
            scaler.scale(fontSize) / fontSize * maxWidth / width,
          )
        : scaler;
    // Use a real text baseline even when the full date needs to scale down.
    return Text(
      timestamp,
      maxLines: 1,
      softWrap: false,
      textScaler: fit,
      style: style,
    );
  }
}

class FeedPostLocation extends StatelessWidget {
  const FeedPostLocation({
    super.key,
    required this.post,
    required this.actions,
  });

  final FeedPost post;
  final FeedActionsCubit? actions;

  @override
  Widget build(BuildContext context) {
    final actions = this.actions;
    if (actions == null || post.coordinates == null) {
      return _location(context, post.coordinates);
    }
    return BlocSelector<FeedActionsCubit, FeedActionsState, FeedCoordinates?>(
      bloc: actions,
      selector: (_) => actions.coordinatesFor(post),
      builder: _location,
    );
  }

  Widget _location(BuildContext context, FeedCoordinates? point) {
    final colorScheme = context.colorScheme;
    final metadata = _metadataStyle(context);
    if (point == null) {
      if (!post.nearby) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(context.l10n.feedNearYou, style: metadata),
      );
    }
    final locationLabel = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.place_rounded),
        const SizedBox(width: 3),
        Flexible(
          child: Text(
            context.l10n.feedPostLocation,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: metadata.copyWith(
              color: colorScheme.primary,
              fontWeight: FontWeight.w700,
              letterSpacing: .25,
            ),
          ),
        ),
      ],
    );
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: TextButton(
        style: TextButton.styleFrom(
          foregroundColor: colorScheme.primary,
          minimumSize: Size.zero,
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          iconSize: 19,
          alignment: AlignmentDirectional.centerStart,
          overlayColor: Colors.transparent,
        ),
        // Compensate for the pin glyph's own inset without moving the hit box.
        child: Transform.translate(
          offset: Offset(
            Directionality.of(context) == TextDirection.ltr ? -3 : 3,
            0,
          ),
          transformHitTests: false,
          child: locationLabel,
        ),
        onPressed: () => _perform(context, () async {
          final actions = this.actions;
          final current = actions == null
              ? point
              : actions.coordinatesFor(post);
          if (current == null) return;
          final coordinates = '${current.latitude},${current.longitude}';
          final uri = Uri.parse('geo:$coordinates?q=$coordinates');
          if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
            throw StateError('Could not open map');
          }
        }),
      ),
    );
  }
}

class FeedPostFooter extends StatelessWidget {
  const FeedPostFooter({
    super.key,
    required this.post,
    required this.actions,
    required this.onOpenPost,
    required this.details,
    required this.bottomSpacing,
    this.onComments,
    this.containingPost,
    this.compact = false,
  });

  final FeedPost post;
  final FeedActionsCubit? actions;
  final ValueChanged<String>? onOpenPost;
  final bool details;
  final double bottomSpacing;
  final VoidCallback? onComments;
  final FeedPost? containingPost;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final actions = this.actions;
    if (actions == null) {
      return _buttons(
        context,
        post.reaction,
        false,
        null,
        post.commentCount,
        false,
      );
    }
    return BlocSelector<
      FeedActionsCubit,
      FeedActionsState,
      (FeedReaction, bool, int?, int, bool)
    >(
      bloc: actions,
      selector: (state) => (
        actions.reactionFor(post),
        state.busy.contains(post.id),
        state.reposts[post.id],
        actions.commentCountFor(post),
        !compact && actions.canRepost(post),
      ),
      builder: (context, value) =>
          _buttons(context, value.$1, value.$2, value.$3, value.$4, value.$5),
    );
  }

  Widget _buttons(
    BuildContext context,
    FeedReaction reaction,
    bool busy,
    int? repostCount,
    int commentCount,
    bool canRepost,
  ) {
    final l10n = context.l10n;
    final actions = this.actions;
    final supportedComposer = context.read<FeedPostPublisher?>() != null;
    final openComposer =
        supportedComposer && actions != null && post.repostTarget != null;
    final locale = Localizations.localeOf(context).toString();
    final compactNumber = NumberFormat.compact(locale: locale);
    final complete = NumberFormat.decimalPattern(locale);
    const shareWidth = FeedActionButton.buttonHeight;
    const buttonHeight = FeedActionButton.buttonHeight;
    const iconSize = FeedActionButton.iconSize;
    const counterSize = FeedActionButton.counterSize;
    const counterGap = FeedActionButton.counterGap;

    Widget item(
      IconData icon,
      String label,
      int? count,
      VoidCallback? onPressed, {
      required bool stacked,
      bool active = false,
      bool readOnly = false,
    }) {
      return FeedActionButton(
        icon: icon,
        label: label,
        count: count,
        onPressed: onPressed,
        compact: compactNumber,
        complete: complete,
        stacked: stacked,
        active: active,
        readOnly: readOnly,
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final scaledCounterSize = MediaQuery.textScalerOf(
          context,
        ).scale(counterSize);
        final stacked =
            (constraints.maxWidth - (compact ? 0 : shareWidth)) / 4 <
            iconSize + counterGap + scaledCounterSize * 2;
        final like = item(
          reaction.liked ? Icons.favorite : Icons.favorite_border,
          l10n.feedLike,
          reaction.likes,
          actions != null && !busy && (compact || post.delivery != null)
              ? () => _perform(
                  context,
                  () => actions.act(post, containingPost: containingPost),
                )
              : null,
          stacked: stacked,
          active: reaction.liked,
          readOnly: compact && actions == null,
        );
        Widget views(int count) => item(
          Icons.visibility_outlined,
          l10n.feedViews,
          count,
          null,
          stacked: stacked,
          readOnly: true,
        );
        final attention = actions?.attention;
        final row = Row(
          children: [
            Expanded(
              child: compact && busy
                  ? GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      excludeFromSemantics: true,
                      onTap: () {},
                      child: like,
                    )
                  : like,
            ),
            Expanded(
              child: item(
                Icons.chat_bubble_outline,
                l10n.feedComments,
                commentCount,
                details
                    ? onComments
                    : onOpenPost != null && (compact || actions != null)
                    ? () => onOpenPost!(post.id)
                    : null,
                stacked: stacked,
                readOnly: compact && onOpenPost == null,
              ),
            ),
            Expanded(
              child: item(
                Icons.repeat,
                l10n.feedRepost,
                repostCount ?? post.repostCount,
                openComposer
                    ? () => openFeedComposer(context, repost: post)
                    : canRepost && actions != null
                    ? () async {
                        final confirmed = await showConfirmationDialog(
                          context,
                          title: l10n.feedRepost,
                          content: l10n.feedConfirmRepost,
                          confirmLabel: l10n.feedRepost,
                          cancelLabel: l10n.cancel.toLowerCase(),
                        );
                        if (confirmed == true && context.mounted) {
                          await _perform(context, () => actions.repost(post));
                        }
                      }
                    : null,
                stacked: stacked,
                readOnly: compact && !openComposer,
              ),
            ),
            Expanded(
              child: attention == null
                  ? views(post.viewCount)
                  : BlocSelector<FeedAttentionCubit, Map<String, int>, int>(
                      bloc: attention,
                      selector: (_) => attention.viewsFor(post),
                      builder: (_, count) => views(count),
                    ),
            ),
            if (!compact)
              SizedBox(
                width: shareWidth,
                child: item(
                  Icons.share_outlined,
                  l10n.feedShare,
                  null,
                  () => _perform(context, () async {
                    final box = context.findRenderObject() as RenderBox?;
                    await SharePlus.instance.share(
                      ShareParams(
                        uri: _postLink(post),
                        sharePositionOrigin: box == null
                            ? null
                            : box.localToGlobal(Offset.zero) & box.size,
                      ),
                    );
                  }),
                  stacked: false,
                ),
              ),
          ],
        );
        final controls = compact
            ? ConstrainedBox(
                constraints: const BoxConstraints(minHeight: buttonHeight),
                child: row,
              )
            : row;
        if (bottomSpacing == 0) return controls;
        final counterHeight =
            scaledCounterSize * (AppTextStyles.metadata.height ?? 1);
        final contentHeight = stacked
            ? iconSize + counterHeight
            : math.max(iconSize, counterHeight);
        final tapTargetInset = math.max(
          0.0,
          (buttonHeight - contentHeight) / 2,
        );
        return Padding(
          padding: EdgeInsets.only(
            bottom: math.max(0.0, bottomSpacing - tapTargetInset),
          ),
          child: controls,
        );
      },
    );
  }
}

class FeedDivider extends StatelessWidget {
  const FeedDivider({super.key});

  static const spacing = 14.0;

  @override
  Widget build(BuildContext context) => Divider(
    height: 1,
    color: context.colorScheme.onSurface.withValues(alpha: .12),
  );
}

class FeedActionButton extends StatelessWidget {
  const FeedActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.count,
    required this.onPressed,
    required this.compact,
    required this.complete,
    this.alignment,
    this.stacked = false,
    this.active = false,
    this.readOnly = false,
  });

  final IconData icon;
  final String label;
  final int? count;
  final VoidCallback? onPressed;
  final NumberFormat compact;
  final NumberFormat complete;
  final AlignmentGeometry? alignment;
  final bool stacked;
  final bool active;
  final bool readOnly;

  static const buttonHeight = 44.0;
  static const iconSize = 22.0;
  static const counterSize = 14.0;
  static const counterGap = 5.0;
  static final _thousandsSuffix = RegExp(r'[\s\u00a0]*тыс\.?$');

  static ButtonStyle style(AlignmentGeometry alignment) => TextButton.styleFrom(
    alignment: alignment,
    minimumSize: const Size(0, buttonHeight),
    padding: EdgeInsets.zero,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    overlayColor: Colors.transparent,
  );

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final count = this.count;
    final color = active ? colorScheme.primary : colorScheme.outline;
    final align =
        alignment ??
        (count == null
            ? AlignmentDirectional.centerEnd
            : AlignmentDirectional.centerStart);
    final glyph = Icon(icon, size: iconSize, color: color);
    final counter = count == null
        ? null
        : Text(
            compact
                .format(count)
                .toLowerCase()
                .replaceFirst(_thousandsSuffix, 'к'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.metadata.copyWith(
              fontSize: counterSize,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          );
    final content = counter == null
        ? glyph
        : stacked
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [glyph, counter],
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              glyph,
              SizedBox(width: counterGap),
              Flexible(child: counter),
            ],
          );
    return Semantics(
      label: label,
      value: count == null ? null : complete.format(count),
      child: Tooltip(
        excludeFromSemantics: true,
        message: label,
        child: readOnly
            ? Align(
                alignment: align,
                child: ExcludeSemantics(child: content),
              )
            : TextButton(
                style: style(align),
                onPressed: onPressed,
                child: ExcludeSemantics(child: content),
              ),
      ),
    );
  }
}

Uri _postLink(FeedPost post) => FeedPostLink.create(post.id);

TextStyle _metadataStyle(BuildContext context) => AppTextStyles.metadata
    .copyWith(color: context.colorScheme.onSurfaceVariant, fontSize: 12);

String feedRelativeTime(BuildContext context, DateTime createdAt) {
  final elapsed = DateTime.now().difference(createdAt);
  final l10n = context.l10n;
  if (elapsed.isNegative || elapsed.inDays >= 7) {
    return MaterialLocalizations.of(
      context,
    ).formatCompactDate(createdAt.toLocal());
  }
  if (elapsed.inMinutes < 1) return l10n.timeJustNow.toLowerCase();
  if (elapsed.inHours < 1) return l10n.feedMinutesAgo(elapsed.inMinutes);
  if (elapsed.inDays < 1) return l10n.feedHoursAgo(elapsed.inHours);
  return l10n.feedDaysAgo(elapsed.inDays);
}

Future<FeedReportReason?> showFeedReportReason(
  BuildContext context,
  bool Function() isCurrent, {
  bool comment = false,
}) async {
  final l10n = context.l10n;
  final reason = await _options(context, [
    (Icons.flag_outlined, l10n.feedSpam, FeedReportReason.spam),
    (Icons.flag_outlined, l10n.feedScam, FeedReportReason.scam),
    (Icons.flag_outlined, l10n.feedPornography, FeedReportReason.pornography),
    (Icons.flag_outlined, l10n.feedOther, FeedReportReason.other),
  ]);
  if (reason == null || !context.mounted || !isCurrent()) return null;
  final confirmed = await showConfirmationDialog(
    context,
    title: l10n.feedReport,
    content: comment ? l10n.feedConfirmCommentReport : l10n.feedConfirmReport,
    confirmLabel: l10n.feedReport,
    cancelLabel: l10n.cancel.toLowerCase(),
  );
  return confirmed == true && isCurrent() ? reason : null;
}

Future<T?> _options<T>(
  BuildContext context,
  List<(IconData, String, T)> options,
) => showProfileActionSheet<T>(
  context,
  builder: (context) => ProfileActionSheetContent(
    children: [
      for (final (icon, label, value) in options)
        ListTile(
          leading: Icon(icon),
          title: Text(label),
          onTap: () => Navigator.pop(context, value),
        ),
    ],
  ),
);

Future<void> _perform(
  BuildContext context,
  Future<void> Function() action,
) async {
  try {
    await action();
  } catch (_) {
    if (context.mounted) {
      showAppSnackBar(
        context,
        message: context.l10n.feedActionFailed,
        type: SnackBarType.error,
      );
    }
  }
}
