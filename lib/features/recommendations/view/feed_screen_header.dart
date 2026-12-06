import 'dart:math' as math;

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
        padding: EdgeInsets.only(top: safe.top),
        child: SizedBox(height: _height, child: _content(context, safe)),
      ),
    );
  }

  Widget _content(BuildContext context, EdgeInsets safe) {
    const gutter = PrimaryHeaderGeometry.horizontalPadding;
    final titleInset = MediaGalleryHeader.buttonSize + gutter;
    final titlePadding = fitTitleOnOneLine
        ? EdgeInsets.symmetric(
            horizontal: math.max(safe.left, safe.right) + titleInset + 6,
          )
        : EdgeInsets.only(
            left: safe.left + titleInset + 12,
            right: safe.right + titleInset + 12,
          );
    final backInset = Directionality.of(context) == TextDirection.ltr
        ? safe.left + gutter
        : safe.right + gutter;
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
          padding: titlePadding,
          child: fitTitleOnOneLine
              ? FittedBox(fit: BoxFit.scaleDown, child: text)
              : text,
        ),
        PositionedDirectional(
          start: backInset,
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
