import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yap_chat/features/recommendations/view/feed_composer_text.dart';
import 'package:yap_chat/repositories/feed/feed.dart';

void main() {
  test(
    'styles and links follow Unicode edit offsets and preserve selection',
    () {
      final controller = FeedComposerTextController();
      addTearDown(controller.dispose);
      controller.text = '😀hello';
      const selection = TextSelection(baseOffset: 2, extentOffset: 7);
      controller.selection = selection;
      expect(controller.toggle(FeedTextStyle.monospace), isTrue);
      expect(controller.selection, selection);
      final target = Uri.parse('https://example.com');
      expect(
        controller.setLink(target, controller.selectedCodePoints!),
        isTrue,
      );
      expect(controller.styles.single, (
        start: 1,
        end: 6,
        style: FeedTextStyle.monospace,
      ));
      expect(controller.linkAt(2), target);

      controller.text = 'prefix 😀hello';
      expect(controller.styles.single.start, 8);
      expect(controller.links.single.start, 8);
      expect(controller.linkAt(9), target);
      final payload = encodeFeedFormatting(controller.styles, controller.links);
      expect(decodeFeedFormatting(controller.text, payload), controller.styles);
      expect(decodeFeedLinks(controller.text, payload), controller.links);
      controller.text = 'prefix 😀';
      expect(controller.styles, isEmpty);
      expect(controller.links, isEmpty);
    },
  );

  test('only usable web links are accepted in the link dialog', () {
    expect(
      parseFeedLink('example.com/path'),
      Uri.parse('https://example.com/path'),
    );
    expect(parseFeedLink('javascript:alert(1)'), isNull);
    expect(parseFeedLink('https://user@example.com'), isNull);
    expect(parseFeedLink('https://example.com/example path'), isNull);
  });
}
