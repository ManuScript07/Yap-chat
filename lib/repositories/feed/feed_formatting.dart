enum FeedTextStyle { bold, italic, underline, strikethrough, monospace }

typedef FeedTextRange = ({int start, int end, FeedTextStyle style});
typedef FeedLinkRange = ({int start, int end, Uri url});

const feedPostTextLimit = 1000;
const feedFormattingSpanLimit = 128;
const feedLinkLengthLimit = 2048;

Uri? parseFeedLink(String value) {
  final address = value.trim();
  if (address.isEmpty ||
      address.length > feedLinkLengthLimit ||
      RegExp(r'[\s\x00-\x1f\x7f\\]').hasMatch(address)) {
    return null;
  }
  final parsed = Uri.tryParse(address);
  final uri = parsed != null && parsed.hasScheme
      ? parsed
      : Uri.tryParse('https://$address');
  if (uri == null ||
      !{'http', 'https'}.contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  return uri;
}

/// Offsets count Unicode code points in the exact text received from the API.
List<FeedTextRange> decodeFeedFormatting(String text, Object? value) {
  if (value is! Map || value['version'] != 1) return const [];
  final spans = value['spans'];
  if (spans is! List ||
      spans.isEmpty ||
      spans.length > feedFormattingSpanLimit) {
    return const [];
  }
  final length = text.runes.length;
  final ranges = <FeedTextRange>[];
  final lastEnd = <FeedTextStyle, int>{};
  final styles = FeedTextStyle.values.asNameMap();
  for (final span in spans) {
    if (span is! Map ||
        span['start'] is! int ||
        span['end'] is! int ||
        span['style'] is! String) {
      return const [];
    }
    if (span['style'] == 'link') continue;
    final start = span['start'] as int;
    final end = span['end'] as int;
    final style = styles[span['style']];
    if (style == null ||
        start < (lastEnd[style] ?? 0) ||
        end <= start ||
        end > length) {
      return const [];
    }
    lastEnd[style] = end;
    ranges.add((start: start, end: end, style: style));
  }
  return List.unmodifiable(ranges);
}

List<FeedLinkRange> decodeFeedLinks(String text, Object? value) {
  if (value is! Map || value['version'] != 1) return const [];
  final spans = value['spans'];
  if (spans is! List || spans.length > feedFormattingSpanLimit) return const [];
  final length = text.runes.length;
  final links = <FeedLinkRange>[];
  var lastEnd = 0;
  for (final span in spans) {
    if (span is! Map || span['style'] != 'link') continue;
    final start = span['start'];
    final end = span['end'];
    final address = span['url'];
    if (start is! int ||
        end is! int ||
        address is! String ||
        start < lastEnd ||
        end <= start ||
        end > length) {
      return const [];
    }
    final url = parseFeedLink(address);
    if (url == null) return const [];
    links.add((start: start, end: end, url: url));
    lastEnd = end;
  }
  return List.unmodifiable(links);
}

Map<String, Object?> encodeFeedFormatting(
  Iterable<FeedTextRange> styles,
  Iterable<FeedLinkRange> links,
) => {
  'version': 1,
  'spans': <Map<String, Object>>[
    for (final range in styles)
      {'start': range.start, 'end': range.end, 'style': range.style.name},
    for (final link in links)
      {
        'start': link.start,
        'end': link.end,
        'style': 'link',
        'url': link.url.toString(),
      },
  ]..sort((a, b) => (a['start']! as int).compareTo(b['start']! as int)),
};
