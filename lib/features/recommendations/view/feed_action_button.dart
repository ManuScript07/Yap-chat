import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:yap_chat/core/core.dart';
import 'package:yap_chat/ui/ui.dart';

class FeedActionButton extends StatefulWidget {
  const FeedActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.count,
    required this.compact,
    required this.complete,
    this.onPressed,
    this.onLike,
    this.alignment,
    this.stacked = false,
    this.active = false,
    this.readOnly = false,
    this.reserveTap = false,
    this.animateCount = false,
  }) : assert(onPressed == null || onLike == null);

  final IconData icon;
  final String label;
  final int? count;
  final VoidCallback? onPressed;
  final ValueChanged<VoidCallback>? onLike;
  final NumberFormat compact;
  final NumberFormat complete;
  final AlignmentGeometry? alignment;
  final bool stacked;
  final bool active;
  final bool readOnly;
  final bool reserveTap;
  final bool animateCount;

  static const buttonHeight = 44.0;
  static const iconSize = 22.0;
  static const counterSize = 14.0;
  static const counterGap = 5.0;
  static final _thousandsSuffix = RegExp(r'[\s\u00a0]*тыс\.?$');

  static ButtonStyle style(AlignmentGeometry alignment) => TextButton.styleFrom(
    alignment: alignment,
    minimumSize: const Size(0, buttonHeight),
    padding: EdgeInsets.zero,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    overlayColor: Colors.transparent,
  );

  static void feedback() => unawaited(HapticFeedback.lightImpact());

  @override
  State<FeedActionButton> createState() => _FeedActionButtonState();
}

class _FeedActionButtonState extends State<FeedActionButton>
    with SingleTickerProviderStateMixin {
  AnimationController? _pulse;

  void _likeAccepted() {
    if (!mounted) return;
    FeedActionButton.feedback();
    if (MediaQuery.disableAnimationsOf(context)) return;
    if (_pulse == null) {
      setState(() {
        _pulse = AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 210),
        );
      });
    }
    unawaited(_pulse!.forward(from: 0));
  }

  @override
  void dispose() {
    _pulse?.dispose();
    super.dispose();
  }

  Widget _glyph(Color color, Color accent) {
    final icon = Icon(
      widget.icon,
      size: FeedActionButton.iconSize,
      color: color,
    );
    final pulse = _pulse;
    if (pulse == null || MediaQuery.disableAnimationsOf(context)) return icon;
    return AnimatedBuilder(
      animation: pulse,
      child: icon,
      builder: (context, child) {
        final value = pulse.value;
        if (value >= 1) return child!;
        final scale = value <= .35
            ? 1 + .24 * Curves.easeOutCubic.transform(value / .35)
            : 1 +
                  .24 *
                      (1 - Curves.easeOutCubic.transform((value - .35) / .65));
        return Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            if (widget.active)
              Transform.scale(
                scale: 1 + .55 * value,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: .22 * (1 - value)),
                    shape: BoxShape.circle,
                  ),
                  child: const SizedBox.square(
                    dimension: FeedActionButton.iconSize,
                  ),
                ),
              ),
            Transform.scale(scale: scale, child: child),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    final count = widget.count;
    final color = widget.active ? colors.primary : colors.outline;
    final align =
        widget.alignment ??
        (count == null
            ? AlignmentDirectional.centerEnd
            : AlignmentDirectional.centerStart);
    final glyph = _glyph(color, colors.primary);
    final counter = count == null
        ? null
        : _FeedActionCount(
            count: count,
            label: widget.compact
                .format(count)
                .toLowerCase()
                .replaceFirst(FeedActionButton._thousandsSuffix, 'к'),
            animate:
                widget.animateCount && !MediaQuery.disableAnimationsOf(context),
            alignment: align == AlignmentDirectional.centerEnd
                ? AlignmentDirectional.centerEnd
                : AlignmentDirectional.centerStart,
            style: AppTextStyles.metadata.copyWith(
              fontSize: FeedActionButton.counterSize,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
              color: color,
            ),
          );
    final content = counter == null
        ? glyph
        : widget.stacked
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [glyph, counter],
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              glyph,
              const SizedBox(width: FeedActionButton.counterGap),
              Flexible(child: counter),
            ],
          );
    final onLike = widget.onLike;
    final onPressed = onLike == null
        ? widget.onPressed
        : () => onLike(_likeAccepted);
    final button = Semantics(
      label: widget.label,
      value: count == null ? null : widget.complete.format(count),
      child: Tooltip(
        excludeFromSemantics: true,
        message: widget.label,
        child: widget.readOnly
            ? Align(
                alignment: align,
                child: ExcludeSemantics(child: content),
              )
            : TextButton(
                style: FeedActionButton.style(align),
                onPressed: onPressed,
                child: ExcludeSemantics(child: content),
              ),
      ),
    );
    return widget.reserveTap && !widget.readOnly
        ? GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: onPressed == null ? () {} : null,
            child: button,
          )
        : button;
  }
}

class _FeedActionCount extends StatefulWidget {
  const _FeedActionCount({
    required this.count,
    required this.label,
    required this.animate,
    required this.alignment,
    required this.style,
  });

  final int count;
  final String label;
  final bool animate;
  final AlignmentGeometry alignment;
  final TextStyle style;

  @override
  State<_FeedActionCount> createState() => _FeedActionCountState();
}

class _FeedActionCountState extends State<_FeedActionCount>
    with SingleTickerProviderStateMixin {
  AnimationController? _roll;
  String? _outgoing;
  double _direction = 1;

  @override
  void didUpdateWidget(covariant _FeedActionCount oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.animate) {
      _roll?.stop();
      _outgoing = null;
    } else if (oldWidget.count != widget.count &&
        oldWidget.label != widget.label) {
      _outgoing = oldWidget.label;
      _direction = widget.count > oldWidget.count ? 1 : -1;
      _roll ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 180),
      );
      unawaited(_roll!.forward(from: 0));
    }
  }

  Text _text(String label) => Text(
    label,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: widget.style,
  );

  @override
  Widget build(BuildContext context) {
    final current = _text(widget.label);
    final roll = _roll;
    final outgoing = _outgoing;
    if (roll == null || outgoing == null) return current;
    final previous = _text(outgoing);
    return AnimatedBuilder(
      animation: roll,
      child: current,
      builder: (context, child) {
        if (roll.isCompleted) return child!;
        final progress = Curves.easeOutCubic.transform(roll.value);
        return ClipRect(
          child: Stack(
            alignment: widget.alignment,
            children: [
              FractionalTranslation(
                translation: Offset(0, -progress * _direction),
                child: Opacity(opacity: 1 - progress, child: previous),
              ),
              FractionalTranslation(
                translation: Offset(0, (1 - progress) * _direction),
                child: Opacity(opacity: progress, child: child),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _roll?.dispose();
    super.dispose();
  }
}
