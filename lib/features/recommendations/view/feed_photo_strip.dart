import 'package:flutter/material.dart';
import 'package:yap_chat/core/core.dart';
import 'package:yap_chat/repositories/feed/feed.dart';

import 'feed_photo_preview_layout.dart';

class FeedPhotoStrip extends StatelessWidget {
  const FeedPhotoStrip({
    super.key,
    required this.photos,
    required this.itemBuilder,
    this.scrollKey,
    this.padding = EdgeInsets.zero,
    this.leadingInset = 0,
    this.compact = false,
  });

  final List<FeedPhoto> photos;
  final Widget Function(BuildContext, int index, int decodeSize) itemBuilder;
  final Key? scrollKey;
  final EdgeInsets padding;
  final double leadingInset;
  final bool compact;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final layout = FeedPhotoPreviewLayout(
        media: MediaQuery.of(context),
        contentWidth: constraints.maxWidth - padding.horizontal - leadingInset,
        aspectRatios: photos.map((photo) => photo.aspectRatio),
        compact: compact,
      );
      return SizedBox(
        height: layout.height,
        child: ListView.separated(
          key: scrollKey,
          primary: false,
          scrollDirection: Axis.horizontal,
          padding: padding.add(EdgeInsetsDirectional.only(start: leadingInset)),
          itemCount: photos.length,
          separatorBuilder: (_, _) =>
              const SizedBox(width: feedPhotoPreviewGap),
          itemBuilder: (context, index) => SizedBox(
            width: layout.widths[index],
            child: itemBuilder(context, index, layout.decodeSizeAt(index)),
          ),
        ),
      );
    },
  );
}

class FeedPhotoPlaceholder extends StatelessWidget {
  const FeedPhotoPlaceholder({super.key});

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: context.colorScheme.onSurface.withValues(alpha: .08),
    child: const Center(child: Icon(Icons.image_outlined)),
  );
}
