import 'package:flutter/material.dart';
import 'package:yap_chat/ui/ui.dart';

class FeedScreenHeader extends StatelessWidget {
  const FeedScreenHeader({
    super.key,
    required this.title,
    required this.onBack,
  });

  static const height = 64.0;
  final String title;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: Stack(
      alignment: Alignment.center,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: MediaGalleryHeader.buttonSize + 12,
          ),
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
        PositionedDirectional(
          start: 0,
          child: Tooltip(
            message: MaterialLocalizations.of(
              context,
            ).backButtonTooltip.toLowerCase(),
            child: MediaGalleryHeader.backButton(onBack),
          ),
        ),
      ],
    ),
  );
}
