import 'feed_post.dart';

enum FeedAttentionKind {
  impression('impression'),
  dwell('dwell'),
  openPost('open_post');

  const FeedAttentionKind(this.wireName);

  final String wireName;
}

class FeedAttentionEvent {
  const FeedAttentionEvent({
    required this.id,
    required this.delivery,
    required this.kind,
    this.visibleFraction,
    this.activeMs,
  });

  final String id;
  final FeedDelivery delivery;
  final FeedAttentionKind kind;
  final double? visibleFraction;
  final int? activeMs;

  Map<String, Object> toJson() => {
    'event_id': id,
    'delivery_id': delivery.id,
    'kind': kind.wireName,
    if (visibleFraction case final fraction?) ...{
      'visible_ms': 1000,
      'visible_fraction': fraction,
    },
    'active_ms': ?activeMs,
  };
}
