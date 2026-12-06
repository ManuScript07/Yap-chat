import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/features/recommendations/data/feed_media_frames.dart';
import 'package:yap_chat/repositories/feed/feed.dart';

import 'feed_photo_preview_layout.dart';
import 'feed_photo_strip.dart';
import 'feed_post_gallery.dart';

class FeedModerationPhotos extends StatefulWidget {
  const FeedModerationPhotos({
    super.key,
    required this.details,
    required this.inbox,
    required this.repository,
    required this.decisionId,
    required this.verified,
    required this.insets,
  });

  final FeedInboxModerationDetails details;
  final FeedInboxCubit inbox;
  final IFeedModerationMediaRepository repository;
  final String decisionId;
  final bool verified;
  final EdgeInsets insets;

  @override
  State<FeedModerationPhotos> createState() => _FeedModerationPhotosState();
}

class _FeedModerationPhotosState extends State<FeedModerationPhotos> {
  Timer? _expiry;

  @override
  void initState() {
    super.initState();
    _scheduleExpiry();
  }

  @override
  void didUpdateWidget(covariant FeedModerationPhotos oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.details.expiresAt != oldWidget.details.expiresAt) {
      _scheduleExpiry();
    }
  }

  void _scheduleExpiry() {
    _expiry?.cancel();
    final remaining = widget.details.expiresAt.difference(DateTime.now());
    if (remaining > Duration.zero) {
      _expiry = Timer(remaining, () => setState(() {}));
    }
  }

  @override
  Widget build(BuildContext context) {
    final photos = widget.details.reviewPhotos;
    if (!widget.details.expiresAt.isAfter(DateTime.now()) || photos.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: FeedPhotoStrip(
        photos: photos,
        padding: widget.insets,
        itemBuilder: (_, index, _) {
          final photo = photos[index];
          return _ReviewThumbnail(
            key: ValueKey((widget.decisionId, photo.id, photo.thumbnailPath)),
            photo: photo,
            decisionId: widget.decisionId,
            expiresAt: widget.details.expiresAt,
            inbox: widget.inbox,
            repository: widget.repository,
            verified: widget.verified,
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    _expiry?.cancel();
    super.dispose();
  }
}

class _ReviewThumbnail extends StatefulWidget {
  const _ReviewThumbnail({
    super.key,
    required this.photo,
    required this.decisionId,
    required this.expiresAt,
    required this.inbox,
    required this.repository,
    required this.verified,
  });

  final FeedPhoto photo;
  final String decisionId;
  final DateTime expiresAt;
  final FeedInboxCubit inbox;
  final IFeedModerationMediaRepository repository;
  final bool verified;

  @override
  State<_ReviewThumbnail> createState() => _ReviewThumbnailState();
}

class _ReviewThumbnailState extends State<_ReviewThumbnail> {
  ui.Image? _frame;
  bool _loading = false;
  bool _fetchedAfterVerification = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant _ReviewThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.verified && !oldWidget.verified) _loadAfterVerification();
  }

  void _loadAfterVerification() {
    if (!_loading && _frame == null && !_fetchedAfterVerification) {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    bool stillNeeded() =>
        mounted &&
        widget.inbox.active &&
        widget.expiresAt.isAfter(DateTime.now());
    final verified = widget.verified;
    _loading = true;
    _fetchedAfterVerification |= verified;
    try {
      final bytes = await widget.repository.downloadModerationThumbnail(
        widget.photo,
        decisionId: widget.decisionId,
        account: widget.inbox.account,
        stillNeeded: stillNeeded,
        networkAvailable: verified
            ? widget.inbox.networkAvailable
            : () => false,
      );
      if (!stillNeeded()) return;
      final frame = await decodeFeedFrame(bytes, feedPhotoPreviewMaxDecodeSize);
      if (stillNeeded()) {
        setState(() => _frame = frame);
      } else {
        frame.dispose();
      }
    } on Exception {
      // The file may have expired or been removed since the details loaded.
    } on StateError {
      // No request is sent when the connection is unavailable.
    } finally {
      _loading = false;
      if (stillNeeded() && widget.verified) _loadAfterVerification();
    }
  }

  @override
  Widget build(BuildContext context) {
    final frame = _frame;
    return ClipRRect(
      borderRadius: BorderRadius.circular(feedPhotoPreviewRadius),
      child: frame == null
          ? const FeedPhotoPlaceholder()
          : feedPhotoFrame(
              frame,
              feedPhotoDisplayRatio(
                widget.photo.aspectRatio ?? frame.width / frame.height,
                MediaQuery.sizeOf(context),
                MediaQuery.devicePixelRatioOf(context),
              ),
              BoxFit.cover,
            ),
    );
  }

  @override
  void dispose() {
    _frame?.dispose();
    super.dispose();
  }
}
