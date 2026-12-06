import 'feed_formatting.dart';
import 'feed_post.dart';

enum FeedInboxKind {
  postLike('post_like'),
  postComment('post_comment'),
  postRepost('post_repost'),
  postQuote('post_quote'),
  commentLike('comment_like'),
  commentReply('comment_reply'),
  postModerated('post_moderated'),
  commentModerated('comment_moderated');

  const FeedInboxKind(this.wireValue);

  final String wireValue;

  bool get isModeration =>
      this == FeedInboxKind.postModerated ||
      this == FeedInboxKind.commentModerated;

  bool get targetsComment =>
      this == FeedInboxKind.postComment ||
      this == FeedInboxKind.commentLike ||
      this == FeedInboxKind.commentReply;

  static FeedInboxKind decode(String value) => values.firstWhere(
    (kind) => kind.wireValue == value,
    orElse: () => throw const FormatException('Invalid feed inbox kind'),
  );
}

class FeedInboxActor {
  FeedInboxActor.fromJson(Map<String, dynamic> json)
    : id = json['id'] as String,
      displayName = json['display_name'] as String?,
      username = json['username'] as String?,
      avatarUrl = json['avatar_url'] as String?,
      avatarPath = json['avatar_storage_path'] as String?,
      avatarRevision = json['avatar_updated_at'] as String?;

  final String id;
  final String? displayName;
  final String? username;
  final String? avatarUrl;
  final String? avatarPath;
  final String? avatarRevision;

  Map<String, Object?> toJson() => {
    'id': id,
    'display_name': displayName,
    'username': username,
    // A storage-backed avatar is resolved under the current session.
    'avatar_url':
        avatarPath == null && Uri.tryParse(avatarUrl ?? '')?.hasQuery == false
        ? avatarUrl
        : null,
    'avatar_storage_path': avatarPath,
    'avatar_updated_at': avatarRevision,
  };
}

class FeedInboxThumbnail {
  FeedInboxThumbnail.fromJson(Map<String, dynamic> json)
    : postId = json['post_id'] as String,
      authorId = json['author_id'] as String,
      friendsOnly = switch (json['audience']) {
        'public' => false,
        'friends' => true,
        _ => throw const FormatException('Invalid inbox thumbnail audience'),
      },
      photo = FeedPhoto(
        id: json['id'] as String,
        thumbnailPath: json['path'] as String,
        width: json['width'] as int?,
        height: json['height'] as int?,
      );

  final String postId;
  final String authorId;
  final bool friendsOnly;
  final FeedPhoto photo;

  Map<String, Object?> toJson() => {
    'post_id': postId,
    'author_id': authorId,
    'audience': friendsOnly ? 'friends' : 'public',
    'id': photo.id,
    'path': photo.thumbnailPath,
    'width': photo.width,
    'height': photo.height,
  };
}

class FeedInboxItem {
  factory FeedInboxItem.fromJson(Map<String, dynamic> json) {
    final kind = FeedInboxKind.decode(json['kind'] as String);
    final postId = json['post_id'] as String?;
    final commentId = json['comment_id'] as String?;
    final decisionId = json['decision_id'] as String?;
    if ((kind.isModeration ? decisionId == null : postId == null) ||
        (kind.targetsComment && commentId == null)) {
      throw const FormatException('Missing feed inbox destination');
    }
    final thumbnail = json['thumbnail'] as Map<String, dynamic>?;
    return FeedInboxItem._(
      id: json['id'] as String,
      kind: kind,
      occurredAt: DateTime.parse(json['occurred_at'] as String),
      unread: json['unread'] as bool,
      actors: kind.isModeration
          ? const []
          : List.unmodifiable([
              for (final actor in json['actors'] as List<dynamic>)
                FeedInboxActor.fromJson(actor as Map<String, dynamic>),
            ]),
      actorCount: kind.isModeration ? 0 : json['actor_count'] as int,
      actorCountIsLowerBound:
          !kind.isModeration && json['actor_count_is_lower_bound'] == true,
      postId: kind.isModeration ? null : postId,
      commentId: kind.isModeration ? null : commentId,
      commentPreview: kind.isModeration
          ? null
          : json['comment_preview'] as String?,
      thumbnail: kind.isModeration || thumbnail == null
          ? null
          : FeedInboxThumbnail.fromJson(thumbnail),
      decisionId: kind.isModeration ? decisionId : null,
    );
  }

  const FeedInboxItem._({
    required this.id,
    required this.kind,
    required this.occurredAt,
    required this.unread,
    required this.actors,
    required this.actorCount,
    required this.actorCountIsLowerBound,
    required this.postId,
    required this.commentId,
    required this.commentPreview,
    required this.thumbnail,
    required this.decisionId,
  });

  final String id;
  final FeedInboxKind kind;
  final DateTime occurredAt;
  final bool unread;
  final List<FeedInboxActor> actors;
  final int actorCount;
  final bool actorCountIsLowerBound;
  final String? postId;
  final String? commentId;
  final String? commentPreview;
  final FeedInboxThumbnail? thumbnail;
  final String? decisionId;

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.wireValue,
    'occurred_at': occurredAt.toIso8601String(),
    'unread': unread,
    'actors': [for (final actor in actors) actor.toJson()],
    'actor_count': actorCount,
    if (actorCountIsLowerBound) 'actor_count_is_lower_bound': true,
    'post_id': postId,
    'comment_id': commentId,
    'comment_preview': commentPreview,
    'thumbnail': thumbnail?.toJson(),
    'decision_id': decisionId,
  };

  bool matchesPost(String id) => postId == id || thumbnail?.postId == id;

  bool involvesAny(Set<String> users) =>
      users.contains(thumbnail?.authorId) ||
      actors.any((actor) => users.contains(actor.id));

  bool get isShare =>
      kind == FeedInboxKind.postRepost || kind == FeedInboxKind.postQuote;
}

class FeedInboxPage {
  FeedInboxPage.fromJson(Map<String, dynamic> json)
    : items = List.unmodifiable([
        for (final item in json['items'] as List<dynamic>)
          FeedInboxItem.fromJson(item as Map<String, dynamic>),
      ]),
      nextCursor = json['next_cursor'] as String?,
      readReceipt = json['read_receipt'] as String?,
      pageUnreadCount = json['page_unread_count'] as int;

  final List<FeedInboxItem> items;
  final String? nextCursor;
  final String? readReceipt;
  final int pageUnreadCount;
}

/// The count covers only this scan page. A remaining cursor can accompany zero.
typedef FeedInboxUnreadPage = ({int unreadCount, String? nextCursor});

enum FeedModerationMaterial { post, comment, repost, quote }

enum FeedModerationReason { rulesViolation, spam, harassment, privacy }

enum FeedModerationState { hidden, removed, restored }

class FeedInboxModerationDetails {
  static const decisionLifetime = Duration(days: 30);

  FeedInboxModerationDetails.fromJson(Map<String, dynamic> json)
    : materialId = json['material_id'] as String,
      material = FeedModerationMaterial.values.byName(
        json['material_kind'] as String,
      ),
      reason = switch (json['reason_code']) {
        'spam' => FeedModerationReason.spam,
        'harassment' => FeedModerationReason.harassment,
        'privacy' => FeedModerationReason.privacy,
        _ => FeedModerationReason.rulesViolation,
      },
      state = FeedModerationState.values.byName(json['state'] as String),
      decidedAt = DateTime.parse(json['decided_at'] as String),
      publishedAt = switch (json['published_at']) {
        final String value => DateTime.parse(value),
        _ => null,
      },
      photoCount = json['photo_count'] as int?,
      excerpt = json['excerpt'] as String?,
      author = switch (json['author']) {
        final Map<String, dynamic> value when value['id'] is String =>
          FeedInboxActor.fromJson(value),
        _ => null,
      },
      formatting = decodeFeedFormatting(
        json['excerpt'] as String? ?? '',
        json['formatting'],
      ),
      links = decodeFeedLinks(
        json['excerpt'] as String? ?? '',
        json['formatting'],
      ),
      reviewPhotos = _decodeReviewPhotos(json);

  final String materialId;
  final FeedModerationMaterial material;
  final FeedModerationReason reason;
  final FeedModerationState state;
  final DateTime decidedAt;
  DateTime get expiresAt => decidedAt.add(decisionLifetime);
  final DateTime? publishedAt;
  final int? photoCount;
  final String? excerpt;
  final FeedInboxActor? author;
  final List<FeedTextRange> formatting;
  final List<FeedLinkRange> links;
  final List<FeedPhoto> reviewPhotos;

  Map<String, Object?> toCacheJson() => {
    'material_id': materialId,
    'material_kind': material.name,
    'reason_code': reason == FeedModerationReason.rulesViolation
        ? 'rules_violation'
        : reason.name,
    'state': state.name,
    'decided_at': decidedAt.toIso8601String(),
    'published_at': publishedAt?.toIso8601String(),
    'photo_count': photoCount,
    'excerpt': ?excerpt,
    if (author case final author?) 'author': author.toJson(),
    if (formatting.isNotEmpty || links.isNotEmpty)
      'formatting': encodeFeedFormatting(formatting, links),
    if (reviewPhotos.isNotEmpty)
      'review_photos': [
        for (final photo in reviewPhotos)
          {
            'id': photo.id,
            'thumbnail_path': photo.thumbnailPath,
            'width': photo.width,
            'height': photo.height,
          },
      ],
  };
}

List<FeedPhoto> _decodeReviewPhotos(Map<String, dynamic> json) {
  final values = json['review_photos'];
  if (json['state'] != 'hidden' ||
      json['material_kind'] == 'comment' ||
      values is! List ||
      values.length > 3) {
    return const [];
  }
  return List.unmodifiable([
    for (final value in values)
      if (value
          case {
            'id': final String id,
            'thumbnail_path': final String path,
            'width': final int width,
            'height': final int height,
          }
          when path.isNotEmpty && width > 0 && height > 0)
        FeedPhoto(id: id, thumbnailPath: path, width: width, height: height),
  ]);
}
