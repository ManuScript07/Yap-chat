import 'feed_post.dart';

Map<String, Object?> encodeFeedComment(
  FeedComment comment, {
  bool includePreview = true,
}) => {
  'id': comment.id,
  'root_id': comment.rootId,
  if (comment.authorId != null)
    'author': {
      'id': comment.authorId,
      'display_name': comment.authorName,
      'username': comment.username,
      'avatar_url': comment.avatarUrl,
      'avatar_storage_path': comment.avatarPath,
      'avatar_updated_at': comment.avatarRevision,
    },
  'text': comment.text,
  if (comment.deleted) 'state': 'deleted',
  if (comment.keepPlaceholder) 'keep_placeholder': true,
  'created_at': comment.createdAt?.toIso8601String(),
  if (comment.replyTo case final target?)
    'reply_to': encodeFeedCommentReplyTarget(target),
  if (includePreview && comment.replyPreview != null)
    'reply_preview': encodeFeedComment(
      comment.replyPreview!,
      includePreview: false,
    ),
  'reply_count': comment.replyCount,
  'has_more_replies': ?comment.hasMoreReplies,
  'version': comment.commentVersion,
  'post_version': comment.postVersion,
  'action_version': comment.reaction.version,
  'liked': comment.reaction.liked,
  'like_count': comment.reaction.likes,
};

FeedComment decodeFeedComment(
  Map<String, dynamic> row, {
  bool includePreview = true,
}) {
  final author = row['author'] as Map<String, dynamic>?;
  final preview = row['reply_preview'] as Map<String, dynamic>?;
  return FeedComment(
    id: row['id'] as String,
    rootId: row['root_id'] as String?,
    authorId: author?['id'] as String?,
    authorName: (author?['display_name'] ?? author?['username']) as String?,
    username: author?['username'] as String?,
    avatarUrl: author?['avatar_url'] as String?,
    avatarPath: author?['avatar_storage_path'] as String?,
    avatarRevision: author?['avatar_updated_at'] as String?,
    text: row['text'] as String?,
    deleted: row['state'] == 'deleted',
    keepPlaceholder: row['keep_placeholder'] == true,
    createdAt: DateTime.tryParse(row['created_at'] as String? ?? ''),
    replyTo: decodeFeedCommentReplyTarget(row['reply_to']),
    replyPreview: preview == null || !includePreview
        ? null
        : decodeFeedComment(preview, includePreview: false),
    replyCount: row['reply_count'] as int? ?? 0,
    hasMoreReplies: row['has_more_replies'] as bool?,
    commentVersion: row['version'] as int? ?? 0,
    postVersion: row['post_version'] as int? ?? 0,
    reaction: (
      version: row['action_version'] as int? ?? 0,
      liked: row['liked'] == true,
      likes: row['like_count'] as int? ?? 0,
    ),
  );
}

Map<String, Object?> encodeFeedCommentReplyTarget(
  FeedCommentReplyTarget target,
) => {
  'comment_id': target.id,
  'username': target.username,
  'user_id': target.userId,
};

FeedCommentReplyTarget? decodeFeedCommentReplyTarget(Object? value) {
  if (value is! Map) return null;
  if (value
      case {'comment_id': final String id, 'username': final String username}
      when username.trim().isNotEmpty) {
    final userId = value['user_id'];
    return (
      id: id,
      username: username,
      userId: userId is String ? userId : null,
    );
  }
  return null;
}
