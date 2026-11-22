import 'package:flutter/material.dart';
import 'package:yap_chat/features/chat/data/message_text_entity.dart';
import 'package:yap_chat/repositories/feed/feed.dart';

import 'feed_post_text.dart';

class FeedComposerTextController extends TextEditingController {
  List<FeedTextRange> styles = const [];
  List<FeedLinkRange> links = const [];
  Color? linkColor;
  List<MessageTextEntity>? _entities;

  void restore(
    String text,
    List<FeedTextRange> styles,
    List<FeedLinkRange> links,
  ) {
    this.styles = styles;
    this.links = links;
    _entities = null;
    super.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  @override
  set value(TextEditingValue next) {
    final previous = super.value;
    if (next.text != previous.text && (styles.isNotEmpty || links.isNotEmpty)) {
      final before = previous.text.runes.toList();
      final after = next.text.runes.toList();
      var start = 0;
      var oldEnd = before.length;
      var newEnd = after.length;
      while (start < oldEnd &&
          start < newEnd &&
          before[start] == after[start]) {
        start++;
      }
      while (oldEnd > start &&
          newEnd > start &&
          before[oldEnd - 1] == after[newEnd - 1]) {
        oldEnd--;
        newEnd--;
      }
      TextRange shift(int left, int right) {
        if (right <= start) return TextRange(start: left, end: right);
        if (left >= oldEnd) {
          final delta = newEnd - oldEnd;
          return TextRange(start: left + delta, end: right + delta);
        }
        if (left >= start && right <= oldEnd) return TextRange.empty;
        return TextRange(
          start: left < start ? left : newEnd,
          end: right <= oldEnd ? start : right + newEnd - oldEnd,
        );
      }

      styles = _sortStyles([
        for (final span in styles)
          if (shift(span.start, span.end) case final mapped
              when mapped.start >= 0 && mapped.end > mapped.start)
            (start: mapped.start, end: mapped.end, style: span.style),
      ]);
      links = [
        for (final span in links)
          if (shift(span.start, span.end) case final mapped
              when mapped.start >= 0 && mapped.end > mapped.start)
            (start: mapped.start, end: mapped.end, url: span.url),
      ];
    }
    if (next.text != previous.text) _entities = null;
    super.value = next;
  }

  ({int start, int end})? get selectedCodePoints {
    if (!selection.isValid ||
        selection.isCollapsed ||
        selection.end > text.length) {
      return null;
    }
    final offsets = feedUtf16Offsets(text);
    final start = offsets.indexWhere((offset) => offset >= selection.start);
    final end = offsets.indexWhere((offset) => offset >= selection.end);
    return end > start ? (start: start, end: end) : null;
  }

  bool toggle(FeedTextStyle style) {
    final selected = selectedCodePoints;
    if (selected == null) return false;
    var coveredUntil = selected.start;
    for (final span in styles.where((span) => span.style == style)) {
      if (span.start <= coveredUntil && span.end > coveredUntil) {
        coveredUntil = span.end;
      }
    }
    final remove = coveredUntil >= selected.end;
    final next = <FeedTextRange>[];
    var start = selected.start;
    var end = selected.end;
    for (final span in styles) {
      if (span.style != style ||
          span.end < selected.start ||
          span.start > selected.end) {
        next.add(span);
      } else if (remove) {
        if (span.start < start) {
          next.add((start: span.start, end: start, style: style));
        }
        if (span.end > end) next.add((start: end, end: span.end, style: style));
      } else {
        if (span.start < start) start = span.start;
        if (span.end > end) end = span.end;
      }
    }
    if (!remove) next.add((start: start, end: end, style: style));
    if (next.length + links.length > feedFormattingSpanLimit) return false;
    styles = _sortStyles(next);
    notifyListeners();
    return true;
  }

  bool setLink(Uri? url, ({int start, int end}) range) {
    final next = <FeedLinkRange>[];
    for (final link in links) {
      if (link.end <= range.start || link.start >= range.end) {
        next.add(link);
      } else {
        if (link.start < range.start) {
          next.add((start: link.start, end: range.start, url: link.url));
        }
        if (link.end > range.end) {
          next.add((start: range.end, end: link.end, url: link.url));
        }
      }
    }
    if (url != null) next.add((start: range.start, end: range.end, url: url));
    if (next.length + styles.length > feedFormattingSpanLimit) return false;
    links = next..sort((a, b) => a.start.compareTo(b.start));
    _entities = null;
    notifyListeners();
    return true;
  }

  List<MessageTextEntity> get entities =>
      _entities ??= feedTextEntities(text, links);

  Uri? linkAt(int offset, {bool includeEnd = false}) {
    for (final entity in entities) {
      if (entity.type == MessageTextEntityType.link &&
          offset >= entity.start &&
          (offset < entity.end || includeEnd && offset == entity.end)) {
        return Uri.tryParse(entity.target);
      }
    }
    return null;
  }

  FeedLinkRange? get explicitLinkAtSelection {
    if (links.isEmpty || !selection.isValid) return null;
    final offsets = feedUtf16Offsets(text);
    for (final link in links) {
      if (selection.start >= offsets[link.start] &&
          selection.start < offsets[link.end] &&
          selection.end <= offsets[link.end]) {
        return link;
      }
    }
    return null;
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) => buildFeedTextSpan(
    text,
    style ?? const TextStyle(),
    styles,
    composing:
        withComposing &&
            value.isComposingRangeValid &&
            !value.composing.isCollapsed
        ? value.composing
        : null,
    links: [
      for (final entity in entities)
        if (entity.type == MessageTextEntityType.link)
          (start: entity.start, end: entity.end, recognizer: null),
    ],
    linkColor: linkColor,
  );

  static List<FeedTextRange> _sortStyles(List<FeedTextRange> ranges) =>
      ranges..sort((a, b) => a.start.compareTo(b.start));
}
