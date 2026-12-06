import 'package:flutter/material.dart';
import 'package:yap_chat/core/core.dart';
import 'package:yap_chat/ui/ui.dart';

class FeedScreenHeader extends StatelessWidget {
  const FeedScreenHeader({
    super.key,
    required this.title,
    required this.onBack,
    this.fitTitleOnOneLine = false,
  });

  static const _height = 64.0;
  static double extentOf(BuildContext context) =>
      MediaQuery.paddingOf(context).top + _height;
  final String title;
  final VoidCallback onBack;
  final bool fitTitleOnOneLine;

  @override
  Widget build(BuildContext context) {
    final safe = MediaQuery.paddingOf(context);
    final background = context.scaffoldBackgroundColor;
    const gutter = PrimaryHeaderGeometry.horizontalPadding;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            background.withValues(alpha: .88),
            background.withValues(alpha: 0),
          ],
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          safe.left + gutter,
          safe.top,
          safe.right + gutter,
          0,
        ),
        child: SizedBox(height: _height, child: _content(context)),
      ),
    );
  }

  Widget _content(BuildContext context) {
    final text = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.center,
      style: context.textTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w700,
      ),
    );
    return Stack(
      alignment: Alignment.center,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(
            horizontal:
                MediaGalleryHeader.buttonSize + (fitTitleOnOneLine ? 6 : 12),
          ),
          child: fitTitleOnOneLine
              ? FittedBox(fit: BoxFit.scaleDown, child: text)
              : text,
        ),
        PositionedDirectional(
          start: 0,
          child: Tooltip(
            message: MaterialLocalizations.of(context).backButtonTooltip
                .toLowerCase(),
            child: MediaGalleryHeader.backButton(onBack),
          ),
        ),
      ],
    );
  }
}
