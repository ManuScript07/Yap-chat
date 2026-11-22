import 'dart:async';

import 'package:flutter/material.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/repositories/feed/feed.dart';

/// Measures only mounted cards, using one sampler for the active viewport.
class FeedAttentionRegion extends StatefulWidget {
  const FeedAttentionRegion({
    super.key,
    required this.actions,
    required this.visible,
    required this.visibleBounds,
    this.elapsedMilliseconds,
    required this.child,
  });

  final FeedActionsCubit? actions;
  final bool visible;
  final Rect Function(Size) visibleBounds;
  final int Function()? elapsedMilliseconds;
  final Widget child;

  @override
  State<FeedAttentionRegion> createState() => _FeedAttentionRegionState();
}

class _FeedAttentionRegionState extends State<FeedAttentionRegion>
    with WidgetsBindingObserver {
  final _cards = <_FeedAttentionCardState>{};
  final _clock = Stopwatch()..start();
  Timer? _timer;
  bool _routeCurrent = false;
  bool _scheduled = false;
  late bool _foreground;
  Size _screen = Size.zero;

  bool get _active =>
      mounted &&
      widget.visible &&
      _routeCurrent &&
      _foreground &&
      _cards.isNotEmpty &&
      widget.actions?.attention != null;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    final lifecycle = binding.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    binding.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _sync();
  }

  void _register(_FeedAttentionCardState card) {
    _cards.add(card);
    _sync();
  }

  void _unregister(_FeedAttentionCardState card) {
    _cards.remove(card);
    card._stop();
    _sync();
  }

  void _sync() {
    if (!_active) {
      _timer?.cancel();
      _timer = null;
      for (final card in _cards) {
        card._stop();
      }
      return;
    }
    _timer ??= Timer.periodic(
      const Duration(milliseconds: 200),
      (_) => _sample(),
    );
    _scheduleSample();
  }

  void _scheduleSample() {
    if (_scheduled || !_active) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      _sample();
    });
  }

  void _sample() {
    if (!_active) return;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final screen = Rect.fromPoints(
      box.globalToLocal(Offset.zero),
      box.globalToLocal(_screen.bottomRight(Offset.zero)),
    );
    final visible = widget
        .visibleBounds(box.size)
        .intersect(Offset.zero & box.size)
        .intersect(screen);
    final now =
        widget.elapsedMilliseconds?.call() ?? _clock.elapsedMilliseconds;
    for (final card in _cards) {
      card._sample(now, box, visible);
    }
  }

  @override
  Widget build(BuildContext context) {
    _screen = MediaQuery.sizeOf(context);
    _routeCurrent = ModalRoute.isCurrentOf(context) != false;
    _sync();
    final actions = widget.actions;
    if (actions == null || actions.attention == null) return widget.child;
    return _AttentionScope(
      region: this,
      actions: actions,
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification.depth == 0) _scheduleSample();
          return false;
        },
        child: widget.child,
      ),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    for (final card in _cards) {
      card._stop();
    }
    _cards.clear();
    super.dispose();
  }
}

class _AttentionScope extends InheritedWidget {
  const _AttentionScope({
    required this.region,
    required this.actions,
    required super.child,
  });

  final _FeedAttentionRegionState region;
  final FeedActionsCubit actions;

  @override
  bool updateShouldNotify(_AttentionScope oldWidget) =>
      region != oldWidget.region || actions != oldWidget.actions;
}

class FeedAttentionCard extends StatefulWidget {
  const FeedAttentionCard({
    super.key,
    required this.post,
    this.opened = false,
    required this.child,
  });

  final FeedPost post;
  final bool opened;
  final Widget child;

  @override
  State<FeedAttentionCard> createState() => _FeedAttentionCardState();
}

class _FeedAttentionCardState extends State<FeedAttentionCard> {
  _AttentionScope? _scope;
  FeedAttentionVisit? _visit;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = context.dependOnInheritedWidgetOfExactType<_AttentionScope>();
    if (scope?.region == _scope?.region && scope?.actions == _scope?.actions) {
      return;
    }
    _scope?.region._unregister(this);
    _scope = scope;
    _visit = null;
    _scope?.region._register(this);
  }

  @override
  void didUpdateWidget(covariant FeedAttentionCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.post.delivery != widget.post.delivery ||
        oldWidget.opened != widget.opened) {
      _stop();
      _visit = null;
    }
    _scope?.region._scheduleSample();
  }

  void _sample(int now, RenderBox viewport, Rect visible) {
    final actions = _scope?.actions;
    final delivery = widget.post.delivery;
    if (!mounted || delivery == null || actions?.canShow(widget.post) != true) {
      _stop();
      return;
    }
    final box = context.findRenderObject();
    if (box is! RenderBox ||
        !box.attached ||
        !box.hasSize ||
        box.size.isEmpty) {
      _stop();
      return;
    }
    final bounds = MatrixUtils.transformRect(
      box.getTransformTo(viewport),
      Offset.zero & box.size,
    );
    final intersection = bounds.intersect(visible);
    final fraction = intersection.isEmpty || bounds.isEmpty
        ? 0.0
        : (intersection.width *
                  intersection.height /
                  (bounds.width * bounds.height))
              .clamp(0.0, 1.0);
    final visit = _visit ??= actions!.attention!.visit(
      delivery,
      opened: widget.opened,
    );
    visit.sample(now, fraction);
  }

  void _stop() => _visit?.stop();

  @override
  Widget build(BuildContext context) => widget.child;

  @override
  void dispose() {
    _scope?.region._unregister(this);
    super.dispose();
  }
}
