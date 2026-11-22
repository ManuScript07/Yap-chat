import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'native_android_selection_menu.dart';
import 'selection_menu_label.dart';

Widget buildAppTextSelectionToolbar(
  BuildContext context,
  EditableTextState field, {
  List<ContextMenuButtonItem> actions = const [],
}) {
  // EditableText adds Android PROCESS_TEXT handlers as custom items. App
  // actions come through a separate argument, independently of installed apps.
  final editing = field.contextMenuButtonItems
      .where(
        (item) => switch (item.type) {
          ContextMenuButtonType.cut ||
          ContextMenuButtonType.copy ||
          ContextMenuButtonType.paste ||
          ContextMenuButtonType.selectAll ||
          ContextMenuButtonType.delete => true,
          _ => false,
        },
      )
      .toList();
  if (editing.isEmpty && actions.isEmpty) {
    return const SizedBox.shrink();
  }
  return _AppTextSelectionToolbar(
    field: field,
    anchors: field.contextMenuAnchors,
    editing: editing,
    actions: actions,
  );
}

class _AppTextSelectionToolbar extends StatefulWidget {
  const _AppTextSelectionToolbar({
    required this.field,
    required this.anchors,
    required this.editing,
    required this.actions,
  });

  final EditableTextState field;
  final TextSelectionToolbarAnchors anchors;
  final List<ContextMenuButtonItem> editing, actions;

  @override
  State<_AppTextSelectionToolbar> createState() =>
      _AppTextSelectionToolbarState();
}

class _AppTextSelectionToolbarState extends State<_AppTextSelectionToolbar> {
  static const _nativeEnabled = bool.fromEnvironment(
    'YAP_NATIVE_SELECTION_MENU',
    defaultValue: true,
  );
  static const _rowHeight = 48.0;
  bool _showMore = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final background = Color.alphaBlend(
      colors.onSurface.withValues(alpha: .22),
      theme.scaffoldBackgroundColor,
    );
    final l10n = MaterialLocalizations.of(context);
    final items = [...widget.editing, ...widget.actions];
    if (theme.platform != TargetPlatform.android) {
      return Theme(
        data: theme.copyWith(colorScheme: colors.copyWith(surface: background)),
        child: AdaptiveTextSelectionToolbar.buttonItems(
          anchors: widget.anchors,
          buttonItems: items,
        ),
      );
    }

    final primary = widget.editing.take(2);
    final overflow = [...widget.actions, ...widget.editing.skip(2)];
    final content = _showMore && overflow.isNotEmpty
        ? SizedBox(
            width: 272,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: _rowHeight,
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: IconButton(
                      tooltip: l10n.backButtonTooltip.toLowerCase(),
                      onPressed: () => setState(() => _showMore = false),
                      icon: const BackButtonIcon(),
                    ),
                  ),
                ),
                Flexible(
                  child: SingleChildScrollView(
                    primary: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final item in overflow)
                          _command(context, item, expanded: true),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final item in primary)
                Flexible(child: _command(context, item)),
              if (overflow.isNotEmpty)
                IconButton(
                  tooltip: l10n.moreButtonTooltip.toLowerCase(),
                  onPressed: () => setState(() => _showMore = true),
                  icon: const Icon(Icons.more_vert),
                ),
            ],
          );
    final padding = MediaQuery.viewPaddingOf(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    const margin = 8.0;
    final fallback = LayoutBuilder(
      builder: (context, constraints) {
        final bounds = Rect.fromLTRB(
          padding.left + margin,
          padding.top + margin,
          constraints.maxWidth - padding.right - margin,
          constraints.maxHeight - math.max(padding.bottom, keyboard) - margin,
        );
        if (bounds.width < _rowHeight || bounds.height < _rowHeight) {
          return const SizedBox.shrink();
        }
        return CustomSingleChildLayout(
          delegate: _ToolbarPlacement(bounds, widget.anchors),
          child: Material(
            color: background,
            elevation: 3,
            borderRadius: BorderRadius.circular(24),
            clipBehavior: Clip.antiAlias,
            child: content,
          ),
        );
      },
    );
    if (!_nativeEnabled ||
        kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android) {
      return fallback;
    }
    return NativeAndroidSelectionMenu(
      key: ObjectKey(widget.field),
      field: widget.field,
      anchors: widget.anchors,
      items: items,
      fallback: fallback,
    );
  }

  Widget _command(
    BuildContext context,
    ContextMenuButtonItem item, {
    bool expanded = false,
  }) => TextButton(
    onPressed: item.onPressed,
    style: TextButton.styleFrom(
      foregroundColor: Theme.of(context).colorScheme.onSurface,
      minimumSize: const Size(48, _rowHeight),
      alignment: expanded ? AlignmentDirectional.centerStart : Alignment.center,
      padding: EdgeInsets.symmetric(
        horizontal: expanded ? 16 : 10,
        vertical: 6,
      ),
    ),
    child: Text(
      AdaptiveTextSelectionToolbar.getButtonLabel(context, item).toLowerCase(),
      style: item is StyledSelectionMenuItem ? item.labelStyle.textStyle : null,
      maxLines: expanded ? 2 : 1,
      overflow: TextOverflow.ellipsis,
    ),
  );
}

class _ToolbarPlacement extends SingleChildLayoutDelegate {
  const _ToolbarPlacement(this.bounds, this.anchors);

  final Rect bounds;
  final TextSelectionToolbarAnchors anchors;
  static const _selectionGap = 8.0;

  double get _above => (anchors.primaryAnchor.dy - _selectionGap).clamp(
    bounds.top,
    bounds.bottom,
  );
  double get _below =>
      ((anchors.secondaryAnchor ?? anchors.primaryAnchor).dy + _selectionGap)
          .clamp(bounds.top, bounds.bottom);

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final available = math.max(_above - bounds.top, bounds.bottom - _below);
    return BoxConstraints(
      maxWidth: math.min(bounds.width, 304),
      maxHeight: math.min(320, available >= 144 ? available : bounds.height),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final x = (anchors.primaryAnchor.dx - childSize.width / 2).clamp(
      bounds.left,
      bounds.right - childSize.width,
    );
    final y = _above - bounds.top >= childSize.height
        ? _above - childSize.height
        : _below.clamp(bounds.top, bounds.bottom - childSize.height);
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_ToolbarPlacement oldDelegate) =>
      bounds != oldDelegate.bounds || anchors != oldDelegate.anchors;
}
