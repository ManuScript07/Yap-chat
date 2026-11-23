import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:native_adaptive_toolbox/native_adaptive_toolbox.dart';

import 'selection_menu_label.dart';

/// Bridges one Flutter selection overlay to Android's floating ActionMode.
class NativeAndroidSelectionMenu extends StatefulWidget {
  const NativeAndroidSelectionMenu({
    super.key,
    required this.field,
    required this.anchors,
    required this.items,
    required this.fallback,
  });

  final EditableTextState field;
  final TextSelectionToolbarAnchors anchors;
  final List<ContextMenuButtonItem> items;
  final Widget fallback;

  @override
  State<NativeAndroidSelectionMenu> createState() =>
      _NativeAndroidSelectionMenuState();
}

class _NativeAndroidSelectionMenuState extends State<NativeAndroidSelectionMenu>
    with WidgetsBindingObserver {
  // The package publishes index-only events and exposes a single native menu.
  // Finish an older menu before handing the channel to a new field.
  static Future<void>? _queue;
  static _NativeAndroidSelectionMenuState? _owner;
  static const _styledChannel = MethodChannel('com.yapchat.app/selection_menu');
  static int _nextStyledRequest = 0;

  StreamSubscription<int>? _actions;
  StreamSubscription<void>? _dismissals;
  bool _requested = false;
  bool _fallback = false;
  bool _handled = false;
  bool _cancelled = false;
  bool _usesStyledMenu = false;
  late final FocusNode _focus = widget.field.widget.focusNode;

  static void _serialize(Future<void> Function() operation) {
    final pending = _queue;
    final next = pending == null
        ? Future<void>.sync(operation)
        : pending.then((_) => operation());
    _queue = next;
    unawaited(
      next.whenComplete(() {
        if (identical(_queue, next)) _queue = null;
      }),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _focus.addListener(_focusChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_requested) return;
    _requested = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _serialize(_show);
    });
  }

  Future<void> _show() async {
    if (!mounted || _cancelled) return;
    await _owner?._dismiss();
    if (!mounted || _cancelled) return;
    final field = widget.field;
    if (!field.mounted || !_focus.hasFocus) return;
    final controller = field.widget.controller;
    final value = controller.value;
    final items = widget.items;
    final media = MediaQuery.of(context);
    final bottom =
        media.size.height -
        math.max(media.viewPadding.bottom, media.viewInsets.bottom);
    final bounds = Rect.fromLTRB(
      media.viewPadding.left,
      media.viewPadding.top,
      media.size.width - media.viewPadding.right,
      bottom,
    );
    if (bounds.width <= 1 || bounds.height <= 1) {
      setState(() => _fallback = true);
      return;
    }
    final anchors = widget.anchors;
    final upper = bounds.topLeft;
    final lower = bounds.bottomRight - const Offset(1, 1);
    final start = anchors.primaryAnchor;
    final end = anchors.secondaryAnchor ?? start;
    final y = math.min(start.dy, end.dy).clamp(upper.dy, lower.dy);
    final yEnd = math.max(start.dy, end.dy).clamp(y + 1, bounds.bottom);
    final anchor = Rect.fromLTRB(
      start.dx.clamp(upper.dx, lower.dx),
      y,
      start.dx.clamp(upper.dx, lower.dx) + 1,
      yEnd,
    );
    _owner = this;
    void onAction(int index) {
      if (!mounted ||
          _owner != this ||
          _handled ||
          _cancelled ||
          !field.mounted ||
          !_focus.hasFocus ||
          controller.value.text != value.text ||
          index < 0 ||
          index >= items.length) {
        return;
      }
      final selection = controller.selection;
      if (selection != value.selection) {
        final original = value.selection;
        final sameRange =
            selection.start == original.start && selection.end == original.end;
        final collapsedAtEdge =
            !original.isCollapsed &&
            selection.isCollapsed &&
            (selection.start == original.start ||
                selection.start == original.end);
        // Android can move the caret to an edge when its floating menu closes.
        if (!_usesStyledMenu || (!sameRange && !collapsedAtEdge)) return;
        controller.selection = original;
      }
      _handled = true;
      field.hideToolbar(false);
      items[index].onPressed?.call();
    }

    void onDismiss() {
      if (_owner != this) return;
      _release();
      if (mounted && !_handled && field.mounted) field.hideToolbar(false);
    }

    final labels = [
      for (final item in items)
        AdaptiveTextSelectionToolbar.getButtonLabel(
          context,
          item,
        ).toLowerCase(),
    ];
    _usesStyledMenu = items.any((item) => item is StyledSelectionMenuItem);
    final bool shown;
    if (_usesStyledMenu) {
      final requestId = ++_nextStyledRequest;
      _styledChannel.setMethodCallHandler((call) async {
        if (call.method != 'onMenuClosed') return;
        if (call.arguments
            case {'requestId': final int source, 'index': final int? index}
            when source == requestId) {
          if (index != null) onAction(index);
          onDismiss();
        }
      });
      final dpr = View.of(context).devicePixelRatio;
      shown = await _showStyledMenu({
        'requestId': requestId,
        'rect': [
          (anchor.left * dpr).round(),
          (anchor.top * dpr).round(),
          (anchor.right * dpr).round(),
          (anchor.bottom * dpr).round(),
        ],
        'items': [
          for (final (index, item) in items.indexed)
            {
              'label': labels[index],
              if (item is StyledSelectionMenuItem)
                'style': item.labelStyle.name,
            },
        ],
      });
    } else {
      _actions = NativeToolboxMenu.onAction.listen(onAction);
      _dismissals = NativeToolboxMenu.onDismiss.listen((_) => onDismiss());
      shown = await NativeToolboxMenu.showMenu(
        anchorRect: anchor,
        actions: [
          for (final (index, label) in labels.indexed)
            NativeToolboxAction(id: 'selection-$index', label: label),
        ],
        selectionMode: true,
      );
    }
    if (!shown) {
      _release();
      if (mounted && !_cancelled) setState(() => _fallback = true);
    } else if (!mounted || _cancelled) {
      await _dismiss();
    }
  }

  Future<bool> _showStyledMenu(Map<String, Object> arguments) async {
    try {
      return await _styledChannel.invokeMethod<bool>('showMenu', arguments) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  void _release() {
    if (_owner == this) {
      _owner = null;
      if (_usesStyledMenu) _styledChannel.setMethodCallHandler(null);
    }
    unawaited(_actions?.cancel());
    unawaited(_dismissals?.cancel());
    _actions = null;
    _dismissals = null;
  }

  Future<void> _dismiss() async {
    if (_owner != this) return;
    _release();
    try {
      if (_usesStyledMenu) {
        await _styledChannel.invokeMethod<void>('dismissMenu');
      } else {
        await NativeToolboxMenu.dismissMenu();
      }
    } on PlatformException {
      // The activity may have been detached.
    } on MissingPluginException {
      // The engine may already have shut down.
    }
  }

  void _cancel() {
    _cancelled = true;
    if (_owner == this) _serialize(_dismiss);
  }

  void _focusChanged() {
    if (_focus.hasFocus) return;
    _cancel();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      _cancel();
      if (widget.field.mounted) widget.field.hideToolbar(false);
    }
  }

  @override
  Widget build(BuildContext context) =>
      _fallback ? widget.fallback : const SizedBox.shrink();

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focus.removeListener(_focusChanged);
    _cancel();
    super.dispose();
  }
}
