import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:yap_chat/core/core.dart';
import 'package:yap_chat/features/profile/view/view.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/features/recommendations/data/feed_media_frames.dart';
import 'package:yap_chat/repositories/feed/feed.dart';
import 'package:yap_chat/ui/ui.dart';

import 'feed_post_body.dart';
import 'feed_post_controls.dart';
import 'feed_post_gallery.dart';
import 'feed_post_text.dart';

class FeedPostCard extends StatefulWidget {
  const FeedPostCard({
    super.key,
    required this.post,
    required this.timeline,
    required this.visible,
    required this.onOpenPost,
    this.details = false,
    this.onComments,
  });

  final FeedPost post;
  final FeedCubit timeline;
  final bool visible;
  final ValueChanged<String> onOpenPost;
  final bool details;
  final VoidCallback? onComments;

  @override
  State<FeedPostCard> createState() => _FeedPostCardState();
}

class _FeedPostCardState extends State<FeedPostCard>
    with _FeedAuthorNavigation<FeedPostCard> {
  @override
  Widget build(BuildContext context) {
    final post = widget.post;
    final timeline = widget.timeline;
    final reposterId = post.repostedBy?.authorId;
    final openProfile = post.authorId == timeline.account.userId
        ? null
        : () => _openAuthor(
            timeline,
            post.authorId,
            () => widget.post.authorId == post.authorId ? widget.post : null,
          );
    final details = widget.details;
    final safe = MediaQuery.paddingOf(context);
    const gutter = PrimaryHeaderGeometry.horizontalPadding;
    final contentInsets = EdgeInsets.only(
      left: safe.left + gutter,
      right: safe.right + gutter,
    );
    const avatarSize = 40.0;
    const authorGap = 10.0;
    const headerEndAdjustment = 4.0;
    final leftToRight = Directionality.of(context) == TextDirection.ltr;
    final headerInsets = leftToRight
        ? contentInsets.copyWith(
            right: contentInsets.right - headerEndAdjustment,
          )
        : contentInsets.copyWith(
            left: contentInsets.left - headerEndAdjustment,
          );
    final textInsets = leftToRight
        ? contentInsets.copyWith(
            left: contentInsets.left + avatarSize + authorGap,
          )
        : contentInsets.copyWith(
            right: contentInsets.right + avatarSize + authorGap,
          );
    final avatar = FeedPostAuthorAvatar(
      post: post,
      timeline: timeline,
      visible: widget.visible,
      size: avatarSize,
      heroEnabled: _openingProfile,
      onOpenProfile: openProfile,
    );
    void openPost() {
      if (timeline.actions?.canShow(post) != false) widget.onOpenPost(post.id);
    }

    final header = FeedPostHeader(
      post: post,
      timeline: timeline,
      details: details,
      avatar: avatar,
      onOpenProfile: openProfile,
      onOpenReposter:
          reposterId == null || reposterId == timeline.account.userId
          ? null
          : () => _openAuthor(
              timeline,
              reposterId,
              () => widget.post.repostedBy?.authorId == reposterId
                  ? widget.post
                  : null,
              animateAvatar: false,
            ),
    );

    const separatorSpacing = FeedDivider.spacing;
    return Card(
      margin: EdgeInsets.zero,
      color: context.scaffoldBackgroundColor,
      elevation: 0,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: details ? null : openPost,
        child: Padding(
          padding: const EdgeInsets.only(top: separatorSpacing),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(padding: headerInsets, child: header),
              if (post.text.isNotEmpty) ...[
                const SizedBox(height: 4),
                Padding(
                  padding: details ? contentInsets : textInsets,
                  child: FeedPostBody(
                    post: post,
                    timeline: timeline,
                    details: details,
                    onOpen: openPost,
                  ),
                ),
              ],
              if (post.photos.isNotEmpty) ...[
                const SizedBox(height: 12),
                _FeedPhotos(
                  post: post,
                  timeline: timeline,
                  visible: widget.visible,
                  padding: contentInsets,
                  leadingInset: details ? 0 : avatarSize + authorGap,
                ),
              ],
              Padding(
                padding: details ? contentInsets : textInsets,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (post.isRepost)
                      FeedQuotePreview(
                        post: post.original,
                        timeline: timeline,
                        containingPost: post,
                        visible: widget.visible,
                        onOpenPost: widget.onOpenPost,
                      ),
                    if (details) _DetailsTimestamp(post: post),
                    FeedPostFooter(
                      post: post,
                      actions: timeline.actions,
                      details: details,
                      bottomSpacing: separatorSpacing,
                      onOpenPost: widget.onOpenPost,
                      onComments: widget.onComments,
                    ),
                  ],
                ),
              ),
              const FeedDivider(),
            ],
          ),
        ),
      ),
    );
  }
}

/// A single compact level, also usable as a read-only composer preview.
class FeedQuotePreview extends StatefulWidget {
  const FeedQuotePreview({
    super.key,
    required this.post,
    required this.timeline,
    this.containingPost,
    this.visible = true,
    this.onOpenPost,
  });

  final FeedPost? post;
  final FeedCubit timeline;
  final FeedPost? containingPost;
  final bool visible;
  final ValueChanged<String>? onOpenPost;

  @override
  State<FeedQuotePreview> createState() => _FeedQuotePreviewState();
}

class _FeedQuotePreviewState extends State<FeedQuotePreview>
    with _FeedAuthorNavigation<FeedQuotePreview> {
  @override
  Widget build(BuildContext context) {
    final post = widget.post;
    final actions = widget.timeline.actions;
    if (post == null || actions == null) return _preview(context, post);
    return BlocSelector<FeedActionsCubit, FeedActionsState, bool>(
      bloc: actions,
      selector: (_) => actions.canShowFrom(post, widget.containingPost),
      builder: (context, allowed) => _preview(context, allowed ? post : null),
    );
  }

  Widget _preview(BuildContext context, FeedPost? post) {
    const avatarSize = 28.0;
    final timeline = widget.timeline;
    final onOpenPost = widget.onOpenPost;
    final openProfile =
        post == null ||
            onOpenPost == null ||
            post.authorId == timeline.account.userId
        ? null
        : () => _openAuthor(
            timeline,
            post.authorId,
            () =>
                widget.post?.id == post.id &&
                    timeline.actions?.canShowFrom(
                          post,
                          widget.containingPost,
                        ) !=
                        false
                ? widget.containingPost ?? widget.post
                : null,
          );
    void openPost(String id) {
      if (post != null &&
          timeline.isCurrentAccount() &&
          timeline.actions?.canShowFrom(post, widget.containingPost) != false) {
        onOpenPost?.call(id);
      }
    }

    return Card.outlined(
      margin: const EdgeInsets.only(top: 10),
      color: context.scaffoldBackgroundColor,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: context.colorScheme.primary, width: .5),
      ),
      clipBehavior: Clip.antiAlias,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: post != null && onOpenPost != null
            ? () => openPost(post.id)
            : null,
        child: Padding(
          padding: const EdgeInsets.only(top: _verticalInset),
          child: post == null
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, _verticalInset),
                  child: Text(context.l10n.feedPostUnavailable),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: _contentInsets,
                      child: Row(
                        children: [
                          FeedPostAuthorAvatar(
                            post: post,
                            timeline: timeline,
                            visible: widget.visible,
                            size: avatarSize,
                            heroEnabled: _openingProfile,
                            onOpenProfile: openProfile,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FeedPostAuthorLine(
                              post: post,
                              onOpenProfile: openProfile,
                              fontSize: 14,
                              avatarSize: avatarSize,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (post.text.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Padding(
                        padding: _contentInsets,
                        child: Text.rich(
                          feedPostText(
                            post,
                            context.textTheme.bodyMedium?.merge(
                                  AppTextStyles.feedQuoteBody,
                                ) ??
                                AppTextStyles.feedQuoteBody,
                          ),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                    if (post.photos.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      _FeedPhotos(
                        post: post,
                        timeline: timeline,
                        visible: widget.visible,
                        padding: _contentInsets,
                        leadingInset: 0,
                        compact: true,
                        containingPost: widget.containingPost,
                        interactive: onOpenPost != null,
                      ),
                    ],
                    Padding(
                      padding: _contentInsets,
                      child: FeedPostFooter(
                        post: post,
                        actions: onOpenPost == null ? null : timeline.actions,
                        containingPost: widget.containingPost,
                        onOpenPost: onOpenPost == null ? null : openPost,
                        details: false,
                        compact: true,
                        bottomSpacing: _verticalInset,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }

  static const _contentInsets = EdgeInsets.symmetric(horizontal: 10);
  static const _verticalInset =
      (FeedActionButton.buttonHeight - FeedActionButton.iconSize) / 2;
}

mixin _FeedAuthorNavigation<T extends StatefulWidget> on State<T> {
  bool _openingProfile = false;

  Future<void> _openAuthor(
    FeedCubit timeline,
    String authorId,
    FeedPost? Function() accessPost, {
    bool animateAvatar = true,
  }) async {
    final actions = timeline.actions;
    bool canOpen() {
      final post = accessPost();
      return post != null &&
          timeline.isCurrentAccount() &&
          ModalRoute.isCurrentOf(context) != false &&
          actions?.state.blocked.contains(authorId) != true &&
          actions?.canShow(post) != false;
    }

    if (_openingProfile || !canOpen() || actions?.beginProfile() == false) {
      return;
    }
    try {
      if (animateAvatar) {
        setState(() => _openingProfile = true);
        // Register just the tapped avatar with the navigator before the push.
        await WidgetsBinding.instance.endOfFrame;
        if (!mounted || !canOpen()) return;
      }
      await openViewedProfile(context, userId: authorId, waitForClose: true);
      if (animateAvatar) await WidgetsBinding.instance.endOfFrame;
    } finally {
      actions?.endProfile();
      if (animateAvatar && mounted) setState(() => _openingProfile = false);
    }
  }
}

class _DetailsTimestamp extends StatelessWidget {
  const _DetailsTimestamp({required this.post});
  final FeedPost post;

  @override
  Widget build(BuildContext context) {
    final date = post.createdAt.toLocal();
    final format = MaterialLocalizations.of(context);
    final time = format.formatTimeOfDay(
      TimeOfDay.fromDateTime(date),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 2),
      child: Text(
        '$time · ${format.formatMediumDate(date)} · ${date.year}'
        '${post.edited ? ' · ${context.l10n.feedEdited}' : ''}',
        style: AppTextStyles.metadata.copyWith(
          color: context.colorScheme.outline,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _FeedPhotos extends StatefulWidget {
  const _FeedPhotos({
    required this.post,
    required this.timeline,
    required this.visible,
    required this.padding,
    required this.leadingInset,
    this.compact = false,
    this.containingPost,
    this.interactive = true,
  });

  final FeedPost post;
  final FeedCubit timeline;
  final bool visible;
  final EdgeInsets padding;
  final double leadingInset;
  final bool compact, interactive;
  final FeedPost? containingPost;

  @override
  State<_FeedPhotos> createState() => _FeedPhotosState();
}

class _FeedPhotosState extends State<_FeedPhotos> {
  final _instance = Object();
  bool _opening = false;
  ValueNotifier<bool>? _attachmentAvailable;

  Future<void> _open(int index, Object tag, ui.Image image) async {
    if (_opening || !widget.interactive) return;
    _opening = true;
    final availability = widget.containingPost == null
        ? null
        : ValueNotifier(true);
    _attachmentAvailable = availability;
    try {
      await openFeedGallery(
        context,
        timeline: widget.timeline,
        post: widget.post,
        containingPost: widget.containingPost,
        attachmentAvailable: availability,
        index: index,
        heroTag: tag,
        heroTags: [
          for (final photo in widget.post.photos) (_instance, photo.id),
        ],
        preview: image,
      );
    } finally {
      _attachmentAvailable = null;
      availability?.dispose();
      _opening = false;
    }
  }

  @override
  void didUpdateWidget(covariant _FeedPhotos oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post.id != widget.post.id ||
        oldWidget.containingPost?.id != widget.containingPost?.id) {
      _revokeAttachment();
    }
  }

  @override
  void dispose() {
    _revokeAttachment();
    super.dispose();
  }

  void _revokeAttachment() {
    final availability = _attachmentAvailable;
    if (availability == null) return;
    scheduleMicrotask(() {
      if (identical(_attachmentAvailable, availability)) {
        availability.value = false;
      }
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final photos = widget.post.photos;
      final media = MediaQuery.of(context);
      final landscape = media.orientation == Orientation.landscape;
      final available = math.max(
        1.0,
        constraints.maxWidth - widget.padding.horizontal - widget.leadingInset,
      );
      final maxWidth = math.min(available, landscape ? 300.0 : 460.0);
      final singleRatio = photos.length == 1
          ? photos.single.aspectRatio ?? 1.0
          : null;
      final heightLimit = _previewHeightLimit(media, available, maxWidth);
      final height = singleRatio == null
          ? heightLimit
          : (maxWidth / singleRatio).clamp(
              widget.compact ? 72.0 : 88.0,
              heightLimit,
            );
      final minWidth = math.min(maxWidth, height * .55);
      return SizedBox(
        height: height,
        child: ListView.separated(
          key: widget.compact
              ? PageStorageKey((
                  'feed-quote-photos',
                  widget.containingPost?.id,
                  widget.post.id,
                ))
              : PageStorageKey(('feed-photos', widget.post.id)),
          primary: false,
          scrollDirection: Axis.horizontal,
          padding: widget.padding.add(
            EdgeInsetsDirectional.only(start: widget.leadingInset),
          ),
          itemCount: photos.length,
          separatorBuilder: (_, _) => const SizedBox(width: 6),
          itemBuilder: (_, index) {
            final photo = photos[index];
            final tag = (_instance, photo.id);
            final width = singleRatio != null && !landscape
                ? maxWidth
                : (height * (photo.aspectRatio ?? 1.0)).clamp(
                    minWidth,
                    maxWidth,
                  );
            return SizedBox(
              width: width,
              child: _FeedThumbnail(
                key: ValueKey(photo.id),
                timeline: widget.timeline,
                post: widget.post,
                containingPost: widget.containingPost,
                photo: photo,
                visible: widget.visible,
                decodeSize: (math.max(width, height) * media.devicePixelRatio)
                    .ceil()
                    .clamp(1, 900),
                heroTag: tag,
                onOpen: widget.interactive
                    ? (image) => _open(index, tag, image)
                    : null,
              ),
            );
          },
        ),
      );
    },
  );

  double _previewHeightLimit(
    MediaQueryData media,
    double available,
    double maxWidth,
  ) {
    final compact = widget.compact;
    if (media.orientation == Orientation.landscape) {
      return compact
          ? (available * .56).clamp(84.0, 112.0)
          : (media.size.height * .40).clamp(88.0, 164.0);
    }
    final photos = widget.post.photos;
    if (photos.length == 1) {
      return compact
          ? (media.size.height * .43).clamp(164.0, 320.0)
          : (media.size.height * .56).clamp(208.0, 440.0);
    }

    final baseline = compact
        ? (available * .56).clamp(84.0, 164.0)
        : (available * .66).clamp(144.0, 208.0);
    var hasPortrait = false;
    var widestRatio = 1.0;
    for (final photo in photos) {
      final ratio = photo.aspectRatio ?? 1.0;
      hasPortrait = hasPortrait || ratio < 1;
      widestRatio = math.max(widestRatio, ratio);
    }
    if (!hasPortrait) return baseline;
    final taller = compact
        ? (available * .68).clamp(84.0, 196.0)
        : (available * .78).clamp(144.0, 232.0);
    // Keep the shared height and preserve the wide photos' existing framing.
    return math.min(taller, math.max(baseline, maxWidth / widestRatio));
  }
}

class _FeedThumbnail extends StatefulWidget {
  const _FeedThumbnail({
    super.key,
    required this.timeline,
    required this.post,
    required this.photo,
    required this.decodeSize,
    required this.heroTag,
    required this.onOpen,
    required this.visible,
    this.containingPost,
  });

  final FeedCubit timeline;
  final FeedPost post;
  final FeedPost? containingPost;
  final FeedPhoto photo;
  final int decodeSize;
  final Object heroTag;
  final ValueChanged<ui.Image>? onOpen;
  final bool visible;

  @override
  State<_FeedThumbnail> createState() => _FeedThumbnailState();
}

class _FeedThumbnailState extends State<_FeedThumbnail> {
  static const _radius = BorderRadius.all(
    Radius.circular(feedPhotoPreviewRadius),
  );
  ui.Image? _image;
  int? _frameSize;
  int _generation = 0;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant _FeedThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changedPhoto =
        widget.photo.thumbnailPath != oldWidget.photo.thumbnailPath ||
        widget.timeline.account != oldWidget.timeline.account;
    final needsFrame =
        changedPhoto || widget.decodeSize != oldWidget.decodeSize;
    if (changedPhoto) {
      _image?.dispose();
      _image = null;
      _frameSize = null;
    }
    if (needsFrame) {
      _generation++;
      _loading = false;
    }
    if (_frameSize != widget.decodeSize &&
        !_loading &&
        (widget.visible || _image == null)) {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    _loading = true;
    final generation = ++_generation;
    final timeline = widget.timeline;
    final post = widget.post;
    final photo = widget.photo;
    final decodeSize = widget.decodeSize;
    final frames = timeline.actions?.thumbnailFrames;
    bool isCurrent() =>
        mounted &&
        generation == _generation &&
        timeline.isCurrentAccount() &&
        timeline.actions?.canShowFrom(post, widget.containingPost) != false;
    try {
      if (!isCurrent()) return;
      var frame = frames?.find(post, photo.thumbnailPath, decodeSize);
      if (frame == null) {
        // PageView builds an incoming tab before it becomes active. Resolve a
        // cached frame synchronously, including after a change of tile size.
        if (_image == null) {
          final fallback = frames?.findPreview(post, photo.thumbnailPath);
          if (fallback != null) _showFrame(fallback, null);
        }
        if (!widget.visible) return;
        final bytes = await timeline.repository.downloadThumbnail(
          photo,
          post: post,
          account: timeline.account,
          stillNeeded: () => isCurrent() && widget.visible,
        );
        if (!isCurrent()) return;
        frame = await decodeFeedFrame(bytes, decodeSize);
        if (!isCurrent()) {
          frame.dispose();
          return;
        }
        frames?.store(post, photo.thumbnailPath, decodeSize, frame);
      }
      _showFrame(frame, decodeSize);
    } catch (_) {
      // Keep the tile's dimensions on storage or decoding errors.
    } finally {
      if (generation == _generation) _loading = false;
    }
  }

  void _showFrame(ui.Image frame, int? decodeSize) {
    final preceding = _image;
    setState(() {
      _image = frame;
      _frameSize = decodeSize;
    });
    preceding?.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    if (image == null) {
      return GestureDetector(
        onTap: () {
          if (widget.visible && !_loading) unawaited(_load());
        },
        child: const ClipRRect(
          borderRadius: _radius,
          child: _PhotoPlaceholder(),
        ),
      );
    }
    final ratio = feedPhotoDisplayRatio(
      widget.photo.aspectRatio ?? image.width / image.height,
      MediaQuery.sizeOf(context),
      MediaQuery.devicePixelRatioOf(context),
    );
    return Semantics(
      button: true,
      label: context.l10n.feedOpenPhoto,
      child: GestureDetector(
        onTap: widget.onOpen == null ? null : () => widget.onOpen!(image),
        child: Hero(
          tag: widget.heroTag,
          child: ClipRRect(
            borderRadius: _radius,
            child: feedPhotoFrame(image, ratio, BoxFit.cover),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }
}

class _PhotoPlaceholder extends StatelessWidget {
  const _PhotoPlaceholder();

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: context.colorScheme.onSurface.withValues(alpha: .08),
    child: const Center(child: Icon(Icons.image_outlined)),
  );
}
