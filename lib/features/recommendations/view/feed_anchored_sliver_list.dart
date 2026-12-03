import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

typedef FeedScrollAnchor = ({int index, double offset});

/// Corrects the viewport during layout, before the reordered list is painted.
class FeedAnchoredSliverList extends SliverList {
  const FeedAnchoredSliverList({
    super.key,
    required super.delegate,
    this.anchor,
  });

  final FeedScrollAnchor? anchor;

  @override
  RenderSliverList createRenderObject(BuildContext context) =>
      _RenderFeedAnchoredSliverList(
        childManager: context as SliverMultiBoxAdaptorElement,
      )..anchor = anchor;

  @override
  void updateRenderObject(BuildContext context, RenderSliverList renderObject) {
    (renderObject as _RenderFeedAnchoredSliverList).anchor = anchor;
  }
}

class _RenderFeedAnchoredSliverList extends RenderSliverList {
  _RenderFeedAnchoredSliverList({required super.childManager});

  FeedScrollAnchor? _anchor;
  int _attempts = 0;

  set anchor(FeedScrollAnchor? value) {
    if (_anchor == value) return;
    _anchor = value;
    _attempts = 0;
    if (value != null) markNeedsLayout();
  }

  @override
  void performLayout() {
    super.performLayout();
    final target = _anchor;
    if (target == null || geometry!.scrollOffsetCorrection != null) return;
    if (++_attempts > 3 || firstChild == null) {
      _anchor = null;
      return;
    }

    double? actual;
    for (var row = firstChild; row != null; row = childAfter(row)) {
      if (indexOf(row) == target.index) {
        actual = childScrollOffset(row);
        break;
      }
    }
    if (actual != null) {
      _anchor = null;
    } else {
      // Re-ranking may move a retained row outside the current layout window.
      // Use the measured window to approach it without laying out all rows.
      final first = firstChild!;
      final last = lastChild!;
      final start = childScrollOffset(first)!;
      final span = childScrollOffset(last)! + paintExtentOf(last) - start;
      final mean = span / (indexOf(last) - indexOf(first) + 1);
      actual = (start + (target.index - indexOf(first)) * mean).clamp(
        0.0,
        geometry!.scrollExtent,
      );
    }

    final correction = actual - constraints.scrollOffset - target.offset;
    if (correction.abs() > 0.5 && correction.isFinite) {
      geometry = SliverGeometry(scrollOffsetCorrection: correction);
    }
  }
}
