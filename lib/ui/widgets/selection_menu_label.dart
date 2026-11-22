import 'package:flutter/material.dart';

enum SelectionMenuLabelStyle {
  bold,
  italic,
  underline,
  strikethrough,
  monospace;

  TextStyle get textStyle => switch (this) {
    bold => const TextStyle(fontWeight: FontWeight.bold),
    italic => const TextStyle(fontStyle: FontStyle.italic),
    underline => const TextStyle(decoration: TextDecoration.underline),
    strikethrough => const TextStyle(decoration: TextDecoration.lineThrough),
    monospace => const TextStyle(fontFamily: 'monospace'),
  };
}

class StyledSelectionMenuItem extends ContextMenuButtonItem {
  const StyledSelectionMenuItem({
    required String super.label,
    required super.onPressed,
    required this.labelStyle,
  });

  final SelectionMenuLabelStyle labelStyle;
}
