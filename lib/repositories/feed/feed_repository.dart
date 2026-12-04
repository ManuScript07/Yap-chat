import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import 'package:yap_chat/core/services/services.dart';

import 'feed_attention_event.dart';
import 'feed_comment_projection.dart';
import 'feed_formatting.dart';
import 'feed_inbox.dart';
import 'feed_inbox_store.dart';
import 'feed_post.dart';
import 'feed_post_projection.dart';
import 'feed_submission.dart';

enum FeedTab {
  forYou('get_for_you_feed_v2'),
  nearby('get_nearby_feed'),
  friends('get_friends_feed');

  const FeedTab(this.rpc);

  final String rpc;
}

typedef FeedCursor = ({String sessionId, String? token, int? position});

class FeedPageResult {
  const FeedPageResult({required this.posts, this.nextCursor, this.expiresAt});

  final List<FeedPost> posts;
  final FeedCursor? nextCursor;
  final DateTime? expiresAt;
}

enum FeedFailure implements Exception {
  sessionExpired,
  sessionInvalidated,
  locationRequired,
  accessDenied,
}

abstract interface class IFeedPostRepository {
  Future<FeedPost?> getPost(String id, AccountSessionSnapshot account);
  Future<FeedFollowState> getFollow(
    String authorId,
    AccountSessionSnapshot account,
  );
  Future<FeedFollowState> setFollow(
    String authorId,
    FeedFollowState current,
    String requestId,
    AccountSessionSnapshot account,
  );
  Future<({int version, bool liked})> act(
    FeedDelivery delivery,
    FeedPostAction action,
    int version,
    String requestId,
    AccountSessionSnapshot account,
  );
  Future<void> report(
    String id,
    FeedReportReason reason,
    String requestId,
    AccountSessionSnapshot account,
  );
  Future<void> repost(
    String id,
    String requestId,
    AccountSessionSnapshot account,
  );
}

abstract interface class IFeedRepository {
  Future<FeedPageResult> fetch(
    FeedTab tab, {
    required AccountSessionSnapshot account,
    FeedCursor? cursor,
  });

  Future<Uint8List> downloadThumbnail(
    FeedPhoto photo, {
    required FeedPost post,
    required AccountSessionSnapshot account,
    required bool Function() stillNeeded,
  });
}

abstract interface class IFeedAttentionRepository {
  Future<Map<String, int>> recordAttention(
    List<FeedAttentionEvent> events,
    AccountSessionSnapshot account,
  );
}

abstract interface class IFeedPublicationRepository {
  Future<FeedCommentsPage> getComments(
    String id,
    AccountSessionSnapshot account, {
    FeedCommentsCursor? cursor,
    FeedCommentSort sort = FeedCommentSort.popular,
    String? rootId,
  });
  Future<FeedCommentCreation> createComment(
    String id,
    String requestId,
    String text,
    AccountSessionSnapshot account, {
    String? replyTo,
  });
  Future<FeedCommentLike> setCommentLiked(
    FeedComment comment,
    FeedReaction current,
    String requestId,
    AccountSessionSnapshot account,
  );
  Future<FeedCommentCount?> deleteComment(
    FeedComment comment,
    String requestId,
    AccountSessionSnapshot account,
  );
  Future<void> reportComment(
    String id,
    FeedReportReason reason,
    String requestId,
    AccountSessionSnapshot account,
  );
  Future<Uint8List> downloadPhoto(
    FeedPhoto photo, {
    required FeedPost post,
    required AccountSessionSnapshot account,
    required bool Function() stillNeeded,
  });
}

abstract interface class IFeedInboxRepository {
  Future<FeedInboxPage> getInbox(
    AccountSessionSnapshot account, {
    String? cursor,
    int limit = 20,
  });

  Future<FeedInboxUnreadPage> getInboxUnread(
    AccountSessionSnapshot account, {
    String? cursor,
  });

  Future<bool> markInboxRead(String receipt, AccountSessionSnapshot account);
}

abstract interface class IFeedCommentContextRepository {
  Future<FeedCommentContext?> getCommentContext(
    String postId,
    String commentId,
    AccountSessionSnapshot account,
  );
}

abstract interface class IFeedInboxModerationRepository {
  Future<FeedInboxModerationDetails?> getInboxModeration(
    String decisionId,
    AccountSessionSnapshot account,
  );
}

abstract interface class IFeedModerationMediaRepository {
  Future<Uint8List> downloadModerationThumbnail(
    FeedPhoto photo, {
    required String decisionId,
    required AccountSessionSnapshot account,
    required bool Function() stillNeeded,
    bool? Function()? networkAvailable,
  });
}

abstract interface class IFeedSubmissionRepository {
  Future<FeedPost> submitPost(
    FeedSubmission submission,
    File Function(FeedDraftPhoto) photoFile,
    AccountSessionSnapshot account, {
    void Function(FeedPublicationPhase)? onPhase,
  });

  Future<FeedSubmissionCancellation> cancelSubmission(
    String id,
    AccountSessionSnapshot account,
  );

  Future<void> deletePost(String id, AccountSessionSnapshot account);
}

class FeedRepository
    implements
        IFeedRepository,
        IFeedPostRepository,
        IFeedAttentionRepository,
        IFeedPublicationRepository,
        IFeedInboxRepository,
        IFeedInboxModerationRepository,
        IFeedModerationMediaRepository,
        IFeedCommentContextRepository,
        IFeedSubmissionRepository {
  FeedRepository({
    required this._client,
    required this._accounts,
    this._connection,
    this._diagnostics,
    this._mediaCache,
  });

  static const _timeout = Duration(seconds: 10);
  static const _mediaBucket = 'feed-media';
  static const _uploadBucket = 'feed-uploads';
  static const _maxThumbnailDownloads = 4;
  final SupabaseClient _client;
  final AccountSessionController _accounts;
  final AppConnectionStatus? _connection;
  final AppDiagnostics? _diagnostics;
  final MediaCacheService? _mediaCache;
  final _thumbnails = <(int, String, String?), Future<Uint8List>>{};
  final _photos = <(int, String, String?), Future<Uint8List>>{};
  final _mediaGroups = Expando<String>();

  @override
  Future<FeedPageResult> fetch(
    FeedTab tab, {
    required AccountSessionSnapshot account,
    FeedCursor? cursor,
  }) async {
    _ensureAccount(account);
    final personalized = tab == FeedTab.forYou;
    final sessionId =
        cursor?.sessionId ?? (personalized ? const Uuid().v4() : null);
    final params = <String, dynamic>{
      'requested_session': sessionId,
      'requested_limit': 20,
      if (personalized)
        'requested_cursor': cursor?.token
      else
        'after_position': cursor?.position ?? -1,
    };
    final Map<String, dynamic> response;
    try {
      response = await observeSupabaseRpc(
        _connection,
        _diagnostics,
        tab.rpc,
        () => _client
            .rpc<Map<String, dynamic>>(tab.rpc, params: params)
            .timeout(_timeout),
      );
    } on PostgrestException catch (error) {
      _ensureAccount(account);
      if (error.code == 'PT412' && tab == FeedTab.nearby) {
        throw FeedFailure.locationRequired;
      }
      if (cursor != null && error.code == 'PT409') {
        throw FeedFailure.sessionInvalidated;
      }
      if (cursor != null && const {'PT404', 'PT410'}.contains(error.code)) {
        throw FeedFailure.sessionExpired;
      }
      if (const {
        '42501',
        'PT401',
        'PT403',
        'PGRST301',
        'PGRST302',
      }.contains(error.code)) {
        throw FeedFailure.accessDenied;
      }
      rethrow;
    }
    _ensureAccount(account);
    return _decodePage(response, tab, sessionId);
  }

  FeedPageResult _decodePage(
    Map<String, dynamic> response,
    FeedTab tab,
    String? requestedSession,
  ) {
    final session = response['session_id'] as String;
    final rawCursor = response['next_cursor'];
    if (requestedSession != null && session != requestedSession) {
      throw const FormatException('Unexpected feed session');
    }
    final FeedCursor? next;
    if (rawCursor == null) {
      next = null;
    } else if (tab == FeedTab.forYou) {
      next = (sessionId: session, token: rawCursor as String, position: null);
    } else {
      final cursor = rawCursor as Map<String, dynamic>;
      if (cursor['session_id'] != session) {
        throw const FormatException(
          'Feed cursor belongs to a different session',
        );
      }
      next = (
        sessionId: session,
        token: null,
        position: cursor['after_position'] as int,
      );
    }
    return FeedPageResult(
      nextCursor: next,
      expiresAt: DateTime.parse(response['expires_at'] as String),
      posts: List.unmodifiable(
        (response['items'] as List<dynamic>).map(
          (item) => decodeFeedPost(
            item['post'] as Map<String, dynamic>,
            delivery: _delivery(item as Map<String, dynamic>),
          ),
        ),
      ),
    );
  }

  FeedDelivery? _delivery(Map<String, dynamic> row) {
    final id = row['delivery_id'];
    final expiresAt = DateTime.tryParse(
      row['delivery_expires_at'] as String? ?? '',
    );
    return id is String && expiresAt != null
        ? (id: id, expiresAt: expiresAt)
        : null;
  }

  Future<T> _postRpc<T>(
    String name,
    Map<String, dynamic> params,
    AccountSessionSnapshot account, {
    bool bindSession = false,
  }) async {
    _ensureAccount(account);
    final result = await observeSupabaseRpc(
      _connection,
      _diagnostics,
      name,
      () async {
        final session = bindSession
            ? await _client.auth.getSession().timeout(_timeout)
            : null;
        _ensureAccount(account);
        final request = _client.rpc<T>(name, params: params);
        if (bindSession) {
          if (session?.user.id != account.userId) {
            throw const StaleAccountSessionException();
          }
          // The SDK can resolve auth again while dispatching the HTTP request.
          // A queued mutation must keep the credential of its original account.
          return request
              .setHeader('Authorization', 'Bearer ${session!.accessToken}')
              .retry(enabled: false)
              .timeout(_timeout);
        }
        return request.retry(enabled: false).timeout(_timeout);
      },
    );
    _ensureAccount(account);
    return result;
  }

  @override
  Future<Map<String, int>> recordAttention(
    List<FeedAttentionEvent> events,
    AccountSessionSnapshot account,
  ) async {
    final response = await _postRpc<Map<String, dynamic>>(
      'record_feed_events',
      {'requested_events': events.map((event) => event.toJson()).toList()},
      account,
      bindSession: true,
    );
    final counts = response['view_counts'] as Map<String, dynamic>?;
    return {
      if (counts != null)
        for (final entry in counts.entries)
          if (entry.value case final int count when count >= 0)
            entry.key: count,
    };
  }

  @override
  Future<FeedPost?> getPost(String id, AccountSessionSnapshot account) async {
    final row = await _postRpc<Map<String, dynamic>?>('get_feed_post', {
      'requested_id': id,
    }, account);
    if (row == null) {
      unawaited(evictMedia(account, postId: id));
      return null;
    }
    return decodeFeedPost(row, delivery: _delivery(row));
  }

  @override
  Future<FeedFollowState> getFollow(
    String authorId,
    AccountSessionSnapshot account,
  ) async => decodeFeedFollowState(
    await _postRpc<Map<String, dynamic>>('get_feed_author_follow_state', {
      'requested_author': authorId,
    }, account),
  );

  @override
  Future<FeedFollowState> setFollow(
    String authorId,
    FeedFollowState current,
    String requestId,
    AccountSessionSnapshot account,
  ) async {
    final response = await _postRpc<Map<String, dynamic>>(
      'set_feed_author_followed',
      {
        'requested_id': requestId,
        'requested_author': authorId,
        'requested_following': !current.following,
        'expected_version': current.version,
      },
      account,
    );
    return (
      version: response['version'] as int,
      following: response['following'] as bool,
      canFollow: current.canFollow,
    );
  }

  @override
  Future<({int version, bool liked})> act(
    FeedDelivery delivery,
    FeedPostAction action,
    int version,
    String requestId,
    AccountSessionSnapshot account,
  ) async {
    final response = await _postRpc<Map<String, dynamic>>(
      'apply_feed_action',
      {
        'requested_id': requestId,
        'requested_delivery': delivery.id,
        'requested_action': action == FeedPostAction.lessSimilar
            ? 'less_similar'
            : action.name,
        'expected_version': version,
      },
      account,
      bindSession: true,
    );
    return (
      version: response['action_version'] as int,
      liked: response['liked'] as bool,
    );
  }

  @override
  Future<void> report(
    String id,
    FeedReportReason reason,
    String requestId,
    AccountSessionSnapshot account,
  ) async {
    await _postRpc<Object?>('submit_feed_content_report', {
      'requested_id': requestId,
      'requested_type': 'post',
      'requested_content': id,
      'requested_reason': reason.name,
    }, account);
  }

  Future<String?> loadAvatar(
    String path,
    AccountSessionSnapshot account,
  ) async {
    _ensureAccount(account);
    final result = await _mediaCache?.cacheStorageFile(
      ownerUserId: account.userId,
      bucket: 'avatars',
      storagePath: path,
      mimeType: 'image/jpeg',
    );
    _ensureAccount(account);
    return result;
  }

  @override
  Future<void> repost(
    String id,
    String requestId,
    AccountSessionSnapshot account,
  ) async {
    await _postRpc<Object?>('create_feed_repost', {
      'requested_id': requestId,
      'requested_original': id,
    }, account);
  }

  @override
  Future<FeedPost> submitPost(
    FeedSubmission submission,
    File Function(FeedDraftPhoto) photoFile,
    AccountSessionSnapshot account, {
    void Function(FeedPublicationPhase)? onPhase,
  }) async {
    final text = submission.text;
    final formatting = encodeFeedFormatting(
      submission.formatting,
      submission.links,
    );
    if (submission.editId case final id?) {
      onPhase?.call(FeedPublicationPhase.sending);
      try {
        return decodeFeedPost(
          await _postRpc<Map<String, dynamic>>(
            'edit_feed_post',
            {
              'requested_id': id,
              'expected_version': submission.expectedVersion,
              'requested_text': text,
              'requested_formatting': formatting,
            },
            account,
            bindSession: true,
          ),
        );
      } on PostgrestException catch (error) {
        if (error.code != '40001') rethrow;
        final current = await getPost(id, account);
        if (current != null &&
            current.text == text &&
            current.formatting.length == submission.formatting.length &&
            current.formatting.toSet().containsAll(submission.formatting) &&
            current.links.length == submission.links.length &&
            current.links.toSet().containsAll(submission.links)) {
          return current;
        }
        throw const FeedSubmissionRejected('post_version_conflict');
      }
    }

    onPhase?.call(
      submission.photos.isEmpty
          ? FeedPublicationPhase.sending
          : FeedPublicationPhase.processing,
    );
    if (await _previousIfLocationExpired(submission, account)
        case final previous?) {
      return previous;
    }
    final fields = <String, dynamic>{
      'requested_id': submission.id,
      'requested_text': text,
      'requested_audience': submission.friendsOnly ? 'friends' : 'public',
      'requested_language': submission.language,
      'requested_formatting': formatting,
      'requested_location': submission.locationJson == null
          ? null
          : {
              ...submission.locationJson!,
              'captured_at': submission.locationCapturedAt!
                  .toUtc()
                  .toIso8601String(),
            },
    };
    if (submission.originalId case final original?) {
      onPhase?.call(FeedPublicationPhase.sending);
      await _postRpc<Object?>(
        'create_feed_repost',
        {...fields, 'requested_original': original},
        account,
        bindSession: true,
      );
      return _readSubmittedPost(submission.id, account);
    }
    if (submission.photos.isNotEmpty) {
      final published = await _preparePostPhotos(
        submission,
        photoFile,
        account,
        onPhase,
      );
      if (published) return _readSubmittedPost(submission.id, account);
      if (await _previousIfLocationExpired(submission, account)
          case final previous?) {
        return previous;
      }
    }
    onPhase?.call(FeedPublicationPhase.sending);
    final row = await _postRpc<Map<String, dynamic>>(
      'publish_feed_post',
      {
        ...fields,
        'requested_photos': submission.photos
            .map((photo) => _remotePhotoId(submission, photo))
            .toList(),
      },
      account,
      bindSession: true,
    );
    return decodeFeedPost(row);
  }

  Future<FeedPost?> _previousIfLocationExpired(
    FeedSubmission submission,
    AccountSessionSnapshot account,
  ) async {
    if (submission.location == null ||
        submission.hasFreshLocation(DateTime.now())) {
      return null;
    }
    return await _readOwnPost(submission.id, account) ??
        (throw const FeedSubmissionRejected('post_location_expired'));
  }

  Future<FeedPost> _readSubmittedPost(
    String id,
    AccountSessionSnapshot account,
  ) async =>
      await _readOwnPost(id, account) ??
      (throw const FeedSubmissionRejected('post_not_found'));

  Future<bool> _preparePostPhotos(
    FeedSubmission submission,
    File Function(FeedDraftPhoto) photoFile,
    AccountSessionSnapshot account,
    void Function(FeedPublicationPhase)? onPhase,
  ) async {
    final draft = await _postPhotoStatus(submission.id, account);
    if (draft?['state'] == 'published') return true;
    if (draft?['state'] == 'cancelled') {
      throw const FeedSubmissionRejected('feed_submission_cancelled');
    }
    if (draft?['state'] == 'expired') {
      throw const FeedSubmissionRejected('photo_reservation_expired');
    }
    final states = <String, String>{
      for (final photo in draft?['photos'] as List<dynamic>? ?? const [])
        photo['id'] as String: photo['state'] as String,
    };
    for (final photo in submission.photos) {
      final id = _remotePhotoId(submission, photo);
      final state = states[id];
      if (state == 'rejected' || state == 'failed') {
        throw const FeedSubmissionRejected('photo_rejected');
      }
      if (state != null && state != 'waiting') continue;
      onPhase?.call(FeedPublicationPhase.uploading);
      final reservation = await _postRpc<Map<String, dynamic>>(
        'reserve_feed_photo',
        {
          'requested_post': submission.id,
          'requested_photo': id,
          'requested_bytes': photo.bytes,
          'requested_mime': photo.mime,
        },
        account,
        bindSession: true,
      );
      if (reservation['state'] != 'waiting') continue;
      final file = photoFile(photo);
      if (!await file.exists()) {
        throw const FeedSubmissionRejected('photo_missing');
      }
      onPhase?.call(FeedPublicationPhase.uploading);
      await _uploadPostPhoto(
        reservation['path'] as String,
        file,
        photo,
        account,
      );
      onPhase?.call(FeedPublicationPhase.uploading);
      await _postRpc<Object?>(
        'confirm_feed_photo',
        {'requested_photo': id},
        account,
        bindSession: true,
      );
    }
    if (submission.photos.any(
      (photo) => states[_remotePhotoId(submission, photo)] != 'ready',
    )) {
      throw const FeedPhotosProcessing();
    }
    return false;
  }

  static String _remotePhotoId(
    FeedSubmission submission,
    FeedDraftPhoto photo,
  ) => const Uuid().v5(submission.id, photo.id);

  @override
  Future<FeedSubmissionCancellation> cancelSubmission(
    String id,
    AccountSessionSnapshot account,
  ) async {
    final outcome = await _postRpc<String>(
      'cancel_feed_submission',
      {'requested_post': id},
      account,
      bindSession: true,
    );
    return switch (outcome) {
      'cancelled' => (wasPublished: false, post: null),
      'published' => (
        wasPublished: true,
        post: await _readOwnPost(id, account),
      ),
      _ => throw const FeedSubmissionRejected('cancellation_failed'),
    };
  }

  Future<FeedPost?> _readOwnPost(
    String id,
    AccountSessionSnapshot account,
  ) async {
    final row = await _postRpc<Map<String, dynamic>?>(
      'get_feed_post',
      {'requested_id': id},
      account,
      bindSession: true,
    );
    return row != null && row['author_id'] == account.userId
        ? decodeFeedPost(row, delivery: _delivery(row))
        : null;
  }

  Future<Map<String, dynamic>?> _postPhotoStatus(
    String id,
    AccountSessionSnapshot account,
  ) async {
    try {
      return await _postRpc<Map<String, dynamic>>(
        'get_feed_photo_status',
        {'requested_post': id},
        account,
        bindSession: true,
      );
    } on PostgrestException catch (error) {
      if (error.code == 'PT404' && error.message == 'draft_not_found') {
        return null;
      }
      rethrow;
    }
  }

  Future<void> _uploadPostPhoto(
    String path,
    File file,
    FeedDraftPhoto photo,
    AccountSessionSnapshot account,
  ) async {
    // Storage's File upload reads synchronously on the calling isolate.
    // Read at most the reserved size plus one byte to detect a changed file.
    final source = await file.open();
    final Uint8List bytes;
    try {
      bytes = await source.read(photo.bytes + 1);
    } finally {
      await source.close();
    }
    if (bytes.length != photo.bytes) {
      throw const FeedSubmissionRejected('photo_rejected');
    }
    _ensureAccount(account);
    final session = await _client.auth.getSession().timeout(_timeout);
    _ensureAccount(account);
    if (session?.user.id != account.userId ||
        !path.startsWith('${account.userId}/')) {
      throw const StaleAccountSessionException();
    }
    try {
      await measureRpc(
        _diagnostics,
        'upload_feed_photo',
        () => _client.storage
            .from(_uploadBucket)
            .uploadBinary(
              path,
              bytes,
              retryAttempts: 0,
              fileOptions: FileOptions(
                upsert: false,
                contentType: photo.mime,
                headers: {'Authorization': 'Bearer ${session!.accessToken}'},
              ),
            )
            .timeout(const Duration(seconds: 30)),
      );
    } on StorageException catch (error) {
      // An earlier attempt might have uploaded the same immutable object.
      // Confirmation checks the owner, size and media type before accepting it.
      if (error.statusCode != '409' && error.error != 'Duplicate') rethrow;
    }
    _ensureAccount(account);
  }

  @override
  Future<void> deletePost(String id, AccountSessionSnapshot account) async {
    await _postRpc<Object?>(
      'delete_feed_post',
      {'requested_id': id},
      account,
      bindSession: true,
    );
    unawaited(evictMedia(account, postId: id));
  }

  @override
  Future<Uint8List> downloadThumbnail(
    FeedPhoto photo, {
    required FeedPost post,
    required AccountSessionSnapshot account,
    required bool Function() stillNeeded,
  }) => _downloadMedia(
    photo.thumbnailPath,
    post,
    account,
    stillNeeded,
    _thumbnails,
    limit: _maxThumbnailDownloads,
    metric: 'feed_thumbnail',
  );

  @override
  Future<Uint8List> downloadPhoto(
    FeedPhoto photo, {
    required FeedPost post,
    required AccountSessionSnapshot account,
    required bool Function() stillNeeded,
  }) => _downloadMedia(
    photo.path ?? photo.thumbnailPath,
    post,
    account,
    stillNeeded,
    _photos,
    limit: 1,
    metric: 'feed_photo',
  );

  Future<Uint8List> downloadInboxThumbnail(
    FeedInboxThumbnail thumbnail, {
    required AccountSessionSnapshot account,
    required bool Function() stillNeeded,
    bool? Function()? networkAvailable,
  }) => _downloadMedia(
    thumbnail.photo.thumbnailPath,
    FeedPost(
      id: thumbnail.postId,
      authorId: thumbnail.authorId,
      authorName: null,
      text: '',
      createdAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      friendsOnly: thumbnail.friendsOnly,
    ),
    account,
    stillNeeded,
    _thumbnails,
    limit: _maxThumbnailDownloads,
    metric: 'feed_thumbnail',
    networkAvailable: networkAvailable,
  );

  @override
  Future<Uint8List> downloadModerationThumbnail(
    FeedPhoto photo, {
    required String decisionId,
    required AccountSessionSnapshot account,
    required bool Function() stillNeeded,
    bool? Function()? networkAvailable,
  }) => _downloadMedia(
    photo.thumbnailPath,
    null,
    account,
    stillNeeded,
    _thumbnails,
    limit: _maxThumbnailDownloads,
    metric: 'feed_moderation_thumbnail',
    networkAvailable: networkAvailable,
    moderation: (decisionId: decisionId, photoId: photo.id),
  );

  Future<Uint8List> _downloadMedia(
    String path,
    FeedPost? post,
    AccountSessionSnapshot account,
    bool Function() stillNeeded,
    Map<(int, String, String?), Future<Uint8List>> inFlight, {
    required int limit,
    required String metric,
    bool? Function()? networkAvailable,
    ({String decisionId, String photoId})? moderation,
  }) async {
    final group = _mediaCache == null || kIsWeb
        ? null
        : moderation?.decisionId ??
              (post == null
                  ? null
                  : _mediaGroups[post] ??= _feedMediaGroup(post));
    final key = (
      account.generation,
      path,
      moderation == null ? group : 'moderation:${moderation.decisionId}',
    );
    while (stillNeeded() &&
        !inFlight.containsKey(key) &&
        inFlight.length >= limit) {
      await Future.any(
        inFlight.values.map(
          (download) => download.then<void>((_) {}, onError: (Object _) {}),
        ),
      );
    }
    if (!stillNeeded()) throw const StaleAccountSessionException();
    _ensureAccount(account);
    final pending = inFlight[key];
    if (pending != null) {
      final bytes = await pending;
      _ensureAccount(account);
      if (!stillNeeded()) throw const StaleAccountSessionException();
      return bytes;
    }
    final download = _download(
      path,
      group,
      account,
      metric,
      stillNeeded,
      networkAvailable,
      moderation,
    );
    inFlight[key] = download;
    try {
      final bytes = await download;
      _ensureAccount(account);
      if (!stillNeeded()) throw const StaleAccountSessionException();
      return bytes;
    } finally {
      inFlight.remove(key);
    }
  }

  Future<Uint8List> _download(
    String path,
    String? group,
    AccountSessionSnapshot account,
    String metric,
    bool Function() stillNeeded,
    bool? Function()? networkAvailable,
    ({String decisionId, String photoId})? moderation,
  ) async {
    final cache = _mediaCache;
    final bucket = moderation == null
        ? _mediaBucket
        : FeedInboxStore.moderationMediaCacheBucket;
    if (cache != null && group != null) {
      try {
        final local = await cache.findStorageFile(
          ownerUserId: account.userId,
          bucket: bucket,
          storagePath: path,
          mimeType: 'image/jpeg',
          cacheGroup: group,
        );
        if (local != null) {
          final bytes = await File(local).readAsBytes();
          _ensureAccount(account);
          if (bytes.isNotEmpty) return bytes;
        }
        if (moderation == null && stillNeeded()) {
          final legacy = await cache.findStorageFile(
            ownerUserId: account.userId,
            bucket: _mediaBucket,
            storagePath: path,
            mimeType: 'image/jpeg',
          );
          if (legacy != null) {
            final bytes = await File(legacy).readAsBytes();
            if (bytes.isNotEmpty) {
              await _storeMedia(
                cache,
                account,
                bucket,
                group,
                path,
                bytes,
                stillNeeded,
              );
              _ensureAccount(account);
              return bytes;
            }
          }
        }
      } on StaleAccountSessionException {
        rethrow;
      } catch (_) {
        // A missing or evicted file is a cache miss.
      }
    }
    _ensureAccount(account);
    if (networkAvailable != null && !stillNeeded()) {
      throw const StaleAccountSessionException();
    }
    if (networkAvailable?.call() == false) {
      throw StateError('Feed thumbnail is not available offline');
    }
    final bytes = await measureRpc(
      _diagnostics,
      metric,
      () => moderation == null
          ? _client.storage.from(bucket).download(path).timeout(_timeout)
          : _fetchModerationThumbnail(
              moderation.decisionId,
              moderation.photoId,
            ),
    );
    _ensureAccount(account);
    if (cache != null && group != null && stillNeeded()) {
      await _storeMedia(
        cache,
        account,
        bucket,
        group,
        path,
        bytes,
        stillNeeded,
      );
    }
    _ensureAccount(account);
    return bytes;
  }

  Future<Uint8List> _fetchModerationThumbnail(
    String decisionId,
    String photoId,
  ) async {
    final abort = Completer<void>();
    final timeout = Timer(_timeout, abort.complete);
    try {
      final response = await _client.functions.invoke(
        'feed-moderation-thumbnail',
        body: {'decision_id': decisionId, 'photo_id': photoId},
        abortSignal: abort.future,
      );
      final data = response.data;
      if (data is! Uint8List || data.isEmpty) {
        throw const FormatException('Invalid feed moderation thumbnail');
      }
      return data;
    } finally {
      timeout.cancel();
    }
  }

  Future<void> _storeMedia(
    MediaCacheService cache,
    AccountSessionSnapshot account,
    String bucket,
    String group,
    String path,
    Uint8List bytes,
    bool Function() stillNeeded,
  ) async {
    try {
      await _accounts.commit(account, () async {
        if (!stillNeeded()) return;
        await cache.storeBytes(
          ownerUserId: account.userId,
          bucket: bucket,
          storagePath: path,
          mimeType: 'image/jpeg',
          bytes: bytes,
          cacheGroup: group,
        );
      });
    } on StaleAccountSessionException {
      rethrow;
    } catch (_) {
      // The authorized bytes remain usable without a disk write.
    }
  }

  Future<Set<String>> cachedMediaFriends(AccountSessionSnapshot account) async {
    final cache = _mediaCache;
    if (cache == null || !_accounts.isCurrent(account)) return {};
    try {
      final groups = await cache.storageGroups(
        ownerUserId: account.userId,
        bucket: _mediaBucket,
      );
      if (!_accounts.isCurrent(account)) return {};
      return {
        for (final group in groups)
          if (_readFeedMediaGroup(group) case final scope?)
            for (final entry in scope.authors.entries)
              if (entry.value && entry.key != account.userId) entry.key,
      };
    } catch (_) {
      return {};
    }
  }

  Future<void> evictMedia(
    AccountSessionSnapshot account, {
    String? postId,
    Set<String> blocked = const {},
    Set<String> removedFriends = const {},
  }) async {
    final cache = _mediaCache;
    if (cache == null) return;
    try {
      await _accounts.commit(
        account,
        () => cache.removeStorageGroups(
          ownerUserId: account.userId,
          bucket: _mediaBucket,
          removeUngrouped: true,
          matches: (group) {
            final scope = _readFeedMediaGroup(group);
            return scope == null ||
                scope.postId == postId ||
                scope.authors.keys.any(blocked.contains) ||
                removedFriends.any((id) => scope.authors[id] == true);
          },
        ),
      );
    } catch (_) {
      // Access is checked separately from the file and logout clears the scope.
    }
  }

  @override
  Future<FeedInboxPage> getInbox(
    AccountSessionSnapshot account, {
    String? cursor,
    int limit = 20,
  }) async => FeedInboxPage.fromJson(
    await _postRpc<Map<String, dynamic>>(
      'get_feed_inbox',
      {'requested_cursor': ?cursor, 'requested_limit': limit},
      account,
      bindSession: true,
    ),
  );

  @override
  Future<FeedInboxUnreadPage> getInboxUnread(
    AccountSessionSnapshot account, {
    String? cursor,
  }) async {
    final result = await _postRpc<Map<String, dynamic>>(
      'get_feed_inbox_unread',
      {'requested_cursor': ?cursor},
      account,
      bindSession: true,
    );
    return (
      unreadCount: result['unread_count'] as int,
      nextCursor: result['next_cursor'] as String?,
    );
  }

  @override
  Future<FeedInboxModerationDetails?> getInboxModeration(
    String decisionId,
    AccountSessionSnapshot account,
  ) async {
    final result = await _postRpc<Map<String, dynamic>?>(
      'get_feed_inbox_moderation',
      {'requested_decision': decisionId},
      account,
      bindSession: true,
    );
    return result == null ? null : FeedInboxModerationDetails.fromJson(result);
  }

  @override
  Future<bool> markInboxRead(String receipt, AccountSessionSnapshot account) =>
      _postRpc<bool>(
        'mark_feed_inbox_read',
        {'requested_receipt': receipt},
        account,
        bindSession: true,
      );

  @override
  Future<FeedCommentContext?> getCommentContext(
    String postId,
    String commentId,
    AccountSessionSnapshot account,
  ) async {
    final result = await _postRpc<Map<String, dynamic>?>(
      'get_feed_comment_context',
      {'requested_post': postId, 'requested_comment': commentId},
      account,
      bindSession: true,
    );
    if (result == null) return null;
    if (result['post_unavailable'] == true) {
      throw const PostgrestException(message: 'post_not_found', code: 'PT404');
    }
    final root = decodeFeedComment(result['root']);
    final reply = result['reply'] == null
        ? null
        : decodeFeedComment(result['reply']);
    final target = reply ?? root;
    if (root.threadId != root.id ||
        target.threadId != root.id ||
        target.id != commentId ||
        !target.available) {
      throw const FormatException('Invalid feed comment context');
    }
    return (root: root, reply: reply);
  }

  @override
  Future<FeedCommentsPage> getComments(
    String id,
    AccountSessionSnapshot account, {
    FeedCommentsCursor? cursor,
    FeedCommentSort sort = FeedCommentSort.popular,
    String? rootId,
  }) async {
    final result = await _postRpc<Map<String, dynamic>>(
      rootId == null ? 'get_feed_comments' : 'get_feed_comment_replies',
      {
        'requested_post': id,
        'requested_root': ?rootId,
        if (rootId == null && sort != FeedCommentSort.popular)
          'requested_sort': sort == FeedCommentSort.newFirst ? 'new' : 'old',
        if (cursor != null) 'requested_session': cursor.sessionId,
        if (cursor != null) 'after_position': cursor.position,
        'requested_limit': 20,
      },
      account,
    );
    final next = result['next_cursor'] as Map<String, dynamic>?;
    return (
      comments: [
        for (final row in result['items'] as List<dynamic>)
          decodeFeedComment(row),
      ],
      next: next == null
          ? null
          : (
              sessionId: next['session_id'] as String,
              position: next['after_position'] as int,
            ),
    );
  }

  @override
  Future<FeedCommentCreation> createComment(
    String id,
    String requestId,
    String text,
    AccountSessionSnapshot account, {
    String? replyTo,
  }) async {
    final row = await _postRpc<Map<String, dynamic>>(
      'create_feed_comment',
      {
        'requested_id': requestId,
        'requested_post': id,
        'requested_text': text,
        'requested_reply_to': ?replyTo,
      },
      account,
      bindSession: true,
    );
    return (comment: decodeFeedComment(row), postCount: _commentCount(row));
  }

  @override
  Future<FeedCommentCount?> deleteComment(
    FeedComment comment,
    String requestId,
    AccountSessionSnapshot account,
  ) async {
    final row = await _postRpc<Map<String, dynamic>>(
      'delete_feed_comment',
      {
        'requested_id': requestId,
        'requested_comment': comment.id,
        'expected_version': comment.commentVersion,
      },
      account,
      bindSession: true,
    );
    if (row['id'] != comment.id || row['deleted'] != true) {
      throw const FormatException('Invalid comment deletion receipt');
    }
    return _commentCount(row);
  }

  FeedCommentCount? _commentCount(Map<String, dynamic> row) {
    final count = row['post_comment_count'];
    final revision = row['post_comment_count_revision'];
    return count is int && revision is int && count >= 0 && revision >= 0
        ? (count: count, revision: revision)
        : null;
  }

  @override
  Future<FeedCommentLike> setCommentLiked(
    FeedComment comment,
    FeedReaction current,
    String requestId,
    AccountSessionSnapshot account,
  ) async {
    final row = await _postRpc<Map<String, dynamic>>(
      'set_feed_comment_liked',
      {
        'requested_id': requestId,
        'requested_comment': comment.id,
        'requested_liked': !current.liked,
        'expected_version': current.version,
        'expected_comment_version': comment.commentVersion,
        'expected_post_version': comment.postVersion,
      },
      account,
      bindSession: true,
    );
    return (
      version: row['action_version'] as int,
      liked: row['liked'] as bool,
      changed: row['changed'] == true,
    );
  }

  @override
  Future<void> reportComment(
    String id,
    FeedReportReason reason,
    String requestId,
    AccountSessionSnapshot account,
  ) async {
    await _postRpc<Object?>('submit_feed_content_report', {
      'requested_id': requestId,
      'requested_type': 'comment',
      'requested_content': id,
      'requested_reason': reason.name,
    }, account);
  }

  void _ensureAccount(AccountSessionSnapshot account) {
    _accounts.ensureCurrent(account);
    if (_client.auth.currentUser?.id != account.userId) {
      throw const StaleAccountSessionException();
    }
  }
}

String _feedMediaGroup(FeedPost post) {
  final authors = <String, bool>{};
  for (FeedPost? item = post; item != null; item = item.original) {
    authors[item.authorId] = item.friendsOnly || authors[item.authorId] == true;
  }
  final scope = [
    _packMediaId(post.id),
    for (final entry in authors.entries)
      '${entry.value ? 'f' : 'p'}${_packMediaId(entry.key)}',
  ];
  return _unpaddedBase64(utf8.encode(jsonEncode(scope)));
}

typedef _MediaScope = ({String postId, Map<String, bool> authors});

_MediaScope? _readFeedMediaGroup(String group) {
  try {
    final bytes = base64Url.decode(base64Url.normalize(group));
    final data = jsonDecode(utf8.decode(bytes));
    if (data case [final String postId, ...final authors]) {
      return (
        postId: _unpackMediaId(postId),
        authors: {
          for (final author in authors.cast<String>())
            _unpackMediaId(author.substring(1)): switch (author[0]) {
              'f' => true,
              'p' => false,
              _ => throw const FormatException('Unknown media access'),
            },
        },
      );
    }
  } catch (_) {
    // Unknown or damaged groups cannot be matched to an access scope.
  }
  return null;
}

final _mediaUuid = RegExp(
  r'^[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}$',
  caseSensitive: false,
);

// Six 16-byte IDs fit in one cache directory name even at maximum quote depth.
String _packMediaId(String id) => _mediaUuid.hasMatch(id)
    ? _unpaddedBase64(Uuid.parse(id, validate: false))
    : '~$id';

String _unpackMediaId(String id) => id.startsWith('~')
    ? id.substring(1)
    : Uuid.unparse(base64Url.decode(base64Url.normalize(id)));

String _unpaddedBase64(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');

class MockFeedRepository implements IFeedRepository {
  const MockFeedRepository();

  @override
  Future<FeedPageResult> fetch(
    FeedTab tab, {
    required AccountSessionSnapshot account,
    FeedCursor? cursor,
  }) async => const FeedPageResult(posts: []);

  @override
  Future<Uint8List> downloadThumbnail(
    FeedPhoto photo, {
    required FeedPost post,
    required AccountSessionSnapshot account,
    required bool Function() stillNeeded,
  }) async => throw StateError('The mock feed has no photos');
}
