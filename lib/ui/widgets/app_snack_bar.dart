import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:yap_chat/core/core.dart';

/// Тип уведомления для смены цвета иконки/акцента
enum SnackBarType { success, error, info }

/// Универсальная функция для показа кастомных SnackBar
void showAppSnackBar(
  BuildContext context, {
  required String message,
  SnackBarType type = SnackBarType.info,
  Duration duration = const Duration(seconds: 3),
  double bottomMargin = 12,
  DismissDirection? dismissDirection,
  bool? persist,
  String? actionLabel,
  VoidCallback? onActionPressed,
}) {
  final colorScheme = context.colorScheme;
  final systemPadding = MediaQuery.paddingOf(context);

  final scaffoldMessenger = ScaffoldMessenger.of(context);
  scaffoldMessenger.hideCurrentSnackBar();

  final (IconData icon, Color iconColor) = switch (type) {
    SnackBarType.success => (Icons.check_circle_rounded, colorScheme.primary),
    SnackBarType.error => (Icons.error_rounded, colorScheme.error),
    SnackBarType.info => (Icons.info_rounded, colorScheme.primary),
  };

  final hasAction = actionLabel != null && onActionPressed != null;
  final labelSize = context.textTheme.labelLarge?.fontSize ?? 14;
  final labelScale =
      MediaQuery.textScalerOf(context).scale(labelSize) / labelSize;
  scaffoldMessenger.showSnackBar(
    _AnimatedSnackBar(
      SnackBar(
        animation: const AlwaysStoppedAnimation(1.0),
        duration: duration,
        elevation: 6,
        behavior: SnackBarBehavior.floating,
        dismissDirection: dismissDirection,
        persist: persist,
        // Flutter measures the action at its base font size. Account for text
        // scaling so a long button can wrap below the message on small screens.
        actionOverflowThreshold: hasAction
            ? .25 / math.max(1, labelScale)
            : null,
        margin: EdgeInsets.only(
          left: systemPadding.left + 16,
          top: 12,
          right: systemPadding.right + 16,
          bottom: bottomMargin,
        ),
        padding: hasAction
            ? const EdgeInsetsDirectional.only(start: 16, end: 4)
            : const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(
            color: colorScheme.outline.withValues(alpha: 0.2),
            width: 1,
          ),
        ),
        content: _SnackBarMessage(
          message: message,
          icon: Icon(icon, color: iconColor, size: 22),
          hasAction: hasAction,
          textStyle: context.textTheme.bodyMedium?.copyWith(
            color: colorScheme.onSurface,
            fontWeight: FontWeight.w500,
          ),
        ),
        action: hasAction
            ? SnackBarAction(
                label: actionLabel,
                textColor: colorScheme.primary,
                onPressed: onActionPressed,
              )
            : null,
      ),
    ),
    snackBarAnimationStyle: const AnimationStyle(
      duration: Duration(milliseconds: 260),
      reverseDuration: Duration(milliseconds: 220),
    ),
  );
}

class _SnackBarMessage extends StatelessWidget {
  const _SnackBarMessage({
    required this.message,
    required this.icon,
    required this.hasAction,
    required this.textStyle,
  });

  final String message;
  final Icon icon;
  final bool hasAction;
  final TextStyle? textStyle;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final availableHeight =
        media.size.height - media.viewInsets.bottom - media.padding.vertical;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: hasAction ? 8 : 0),
      child: Row(
        children: [
          icon,
          const SizedBox(width: 12),
          Expanded(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: math.max(22, availableHeight / 3),
              ),
              child: SingleChildScrollView(
                primary: false,
                child: Text(message, style: textStyle),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Keeps ScaffoldMessenger's placement, timing and dismissal while replacing
/// the built-in transition, which changes opacity over a short interval.
class _AnimatedSnackBar extends SnackBar {
  _AnimatedSnackBar(this.display, {super.key, super.animation})
    : super(
        content: display.content,
        behavior: display.behavior,
        duration: display.duration,
        persist: display.persist,
        action: display.action,
      );

  final SnackBar display;

  @override
  SnackBar withAnimation(Animation<double> animation, {Key? fallbackKey}) =>
      _AnimatedSnackBar(display, key: key ?? fallbackKey, animation: animation);

  @override
  State<SnackBar> createState() => _AnimatedSnackBarState();
}

class _AnimatedSnackBarState extends State<_AnimatedSnackBar> {
  static final _movement = Tween(begin: const Offset(0, .16), end: Offset.zero);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final content = widget.action == null
        ? widget.display
        : Theme(
            data: theme.copyWith(
              textTheme: theme.textTheme.copyWith(
                labelLarge: theme.textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            child: widget.display,
          );
    if (MediaQuery.disableAnimationsOf(context) ||
        MediaQuery.accessibleNavigationOf(context)) {
      return content;
    }
    final progress = widget.animation!.drive(
      CurveTween(curve: Curves.easeInOutCubic),
    );
    return FadeTransition(
      opacity: progress,
      child: SlideTransition(
        position: progress.drive(_movement),
        child: content,
      ),
    );
  }
}
