import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:yap_chat/features/chat/data/message_text_entity.dart';
import 'package:yap_chat/repositories/feed/feed.dart';

typedef FeedTextLink = ({int start, int end, GestureRecognizer? recognizer});

List<int> feedUtf16Offsets(String text) {
  var offset = 0;
  return [0, for (final rune in text.runes) offset += rune > 0xffff ? 2 : 1];
}

List<MessageTextEntity> feedTextEntities(
  String text,
  List<FeedLinkRange> links,
) {
  final offsets = links.isEmpty ? const <int>[] : feedUtf16Offsets(text);
  final explicit = [
    for (final link in links)
      if (link.start >= 0 && link.end > link.start && link.end < offsets.length)
        MessageTextEntity(
          start: offsets[link.start],
          end: offsets[link.end],
          text: text.substring(offsets[link.start], offsets[link.end]),
          type: MessageTextEntityType.link,
          target: link.url.toString(),
        ),
  ];
  return [
    ...explicit,
    for (final entity in MessageTextParser.parse(text))
      if (entity.type != MessageTextEntityType.phone &&
          !explicit.any(
            (link) => link.start < entity.end && entity.start < link.end,
          ))
        entity,
  ];
}

TextSpan feedPostText(
  FeedPost post,
  TextStyle style, {
  List<FeedTextLink> links = const [],
  Color? linkColor,
}) => buildFeedTextSpan(
  post.text,
  style,
  post.formatting,
  links: links,
  linkColor: linkColor,
);

TextSpan buildFeedTextSpan(
  String text,
  TextStyle style,
  List<FeedTextRange> formatting, {
  List<FeedTextLink> links = const [],
  Color? linkColor,
  TextRange? composing,
}) {
  if (formatting.isEmpty && links.isEmpty && composing == null) {
    return TextSpan(text: text, style: style);
  }
  final starts = <int, List<FeedTextStyle>>{};
  final ends = <int, List<FeedTextStyle>>{};
  final offsets = feedUtf16Offsets(text);
  for (final range in formatting) {
    (starts[offsets[range.start]] ??= []).add(range.style);
    (ends[offsets[range.end]] ??= []).add(range.style);
  }

  final boundaries = {
    0,
    text.length,
    ...starts.keys,
    ...ends.keys,
    for (final link in links) ...[link.start, link.end],
    if (composing != null) ...[composing.start, composing.end],
  }.toList()..sort();
  final active = <FeedTextStyle>{};
  final children = <TextSpan>[];
  for (var index = 0; index + 1 < boundaries.length; index++) {
    final start = boundaries[index];
    GestureRecognizer? recognizer;
    var linked = false;
    for (final link in links) {
      if (start >= link.start && start < link.end) {
        recognizer = link.recognizer;
        linked = true;
        break;
      }
    }
    active.removeAll(ends[start] ?? const []);
    active.addAll(starts[start] ?? const []);
    final decorations = [
      if (active.contains(FeedTextStyle.underline) ||
          composing != null &&
              start >= composing.start &&
              start < composing.end)
        TextDecoration.underline,
      if (active.contains(FeedTextStyle.strikethrough))
        TextDecoration.lineThrough,
    ];
    children.add(
      TextSpan(
        text: text.substring(start, boundaries[index + 1]),
        recognizer: recognizer,
        style: TextStyle(
          color: linked ? linkColor : null,
          fontFamily: active.contains(FeedTextStyle.monospace)
              ? 'monospace'
              : null,
          fontWeight: active.contains(FeedTextStyle.bold)
              ? FontWeight.bold
              : null,
          fontStyle: active.contains(FeedTextStyle.italic)
              ? FontStyle.italic
              : null,
          decoration: decorations.isEmpty
              ? null
              : TextDecoration.combine(decorations),
        ),
      ),
    );
  }
  return TextSpan(style: style, children: children);
}
