import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show RenderSliverMultiBoxAdaptor, ScrollCacheExtent;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:yap_chat/core/core.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/repositories/feed/feed.dart';
import 'package:yap_chat/router/feed_post_route_navigation.dart';
import 'package:yap_chat/ui/ui.dart';

import 'feed_anchored_sliver_list.dart';
import 'feed_comment_motion.dart';
import 'feed_inbox_row.dart';
import 'feed_inbox_moderation_sheet.dart';
import 'feed_pagination_retry.dart';
import 'feed_screen_header.dart';

typedef _VisibleInboxRow = ({
  FeedInboxItem item,
  double offset,
  double height,
  double visibleHeight,
  double remainingExtent,
});

@RoutePage()
class FeedInboxScreen extends StatelessWidget {
  const FeedInboxScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final accounts = context.read<AccountSessionController?>();
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          if (accounts != null)
            ValueListenableBuilder(
              valueListenable: accounts.generationChanges,
              builder: (context, generation, _) {
                if (accounts.userId == null) return const SizedBox.shrink();
                final account = accounts.capture();
                final scope = context.read<FeedAccountScope?>();
                final inbox = scope?.inboxFor(account);
                if (inbox == null) return const SizedBox.shrink();
                return _InboxContent(
                  key: ValueKey(generation),
                  accounts: accounts,
                  inbox: inbox,
                  actions: scope?.actionsFor(account),
                );
              },
            ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: FeedScreenHeader(
              title: context.l10n.feedInbox,
              onBack: () => context.router.maybePop(),
            ),
          ),
        ],
      ),
    );
  }
}

class _InboxContent extends StatefulWidget {
  const _InboxContent({
    super.key,
    required this.accounts,
    required this.inbox,
    required this.actions,
  });

  final AccountSessionController accounts;
  final FeedInboxCubit inbox;
  final FeedActionsCubit? actions;

  @override
  State<_InboxContent> createState() => _InboxContentState();
}

class _InboxContentState extends State<_InboxContent>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  static const _paginationHeight = 56.0;
  final _list = GlobalKey();
  final _thumbnailsReady = ValueNotifier(false);
  late final _olderMotion = AnimationController(
    vsync: this,
    duration: feedCommentMotionDuration,
  )..addStatusListener(_onOlderMotion);
  late final _olderReveal = _olderMotion.drive(
    CurveTween(curve: Curves.easeInOutCubic),
  );
  String? _shownOlderBefore;
  String? _wantedOlderBefore;
  bool? _animateRows;
  final _entering = <String>{};
  Timer? _entranceWindow;
  List<FeedInboxEntry> _renderedEntries = const [];
  ModalRoute<dynamic>? _route;
  late bool _foreground;
  bool _paintCheckScheduled = false;
  bool _opened = false;
  bool _moderationOpen = false;
  bool _contentFits = false;
  int _renderedRecoveryRevision = 0;
  int? _olderIndex;
  EdgeInsets? _rowInsets;
  SliverList? _rows;

  FeedInboxCubit get _inbox => widget.inbox;
  bool get _canSeeList =>
      _foreground &&
      _route?.isCurrent != false &&
      _route?.animation?.isCompleted != false;

  @override
  void initState() {
    super.initState();
    final binding = WidgetsBinding.instance;
    final lifecycle = binding.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    binding.addObserver(this);
    _inbox.pruneExpired();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != _route) {
      _route?.animation?.removeStatusListener(_routeChanged);
      _route = route;
      route?.animation?.addStatusListener(_routeChanged);
    }
    if (!_canSeeList) _inbox.reads.setListVisible(false);
    _schedulePaintCheck();
  }

  void _routeChanged(AnimationStatus _) {
    if (!_canSeeList) _inbox.reads.setListVisible(false);
    _schedulePaintCheck();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (_foreground) {
      _inbox.pruneExpired();
      _schedulePaintCheck();
    } else {
      _inbox.reads.setListVisible(false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _route?.animation?.removeStatusListener(_routeChanged);
    _inbox.reads.setListVisible(false);
    _inbox.reads.clearPages();
    _thumbnailsReady.dispose();
    _olderMotion.dispose();
    _entranceWindow?.cancel();
    super.dispose();
  }

  void _schedulePaintCheck() {
    if (_paintCheckScheduled) return;
    _paintCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _paintCheckScheduled = false;
      if (!mounted) return;
      final visible = _canSeeList && _inbox.active;
      _inbox.reads.setListVisible(visible);
      if (!visible) return;
      if (!_opened) {
        _opened = true;
        _thumbnailsReady.value = true;
        // Start cache and network work after the route has painted its last
        // transition frame. A warm list is already available in the cubit.
        unawaited(_inbox.open());
      }
      if (_inbox.reads.needsPaintSample) _reportVisibleRows();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _reportVisibleRows() {
    if (!identical(_renderedEntries, _inbox.state.entries)) return;
    final visible = <FeedInboxItem>{
      for (final row in _visibleRows())
        if (row.item.unread &&
            !_entering.contains(row.item.id) &&
            row.visibleHeight >= row.height.clamp(0.0, 48.0))
          row.item,
    };
    if (visible.isNotEmpty) _inbox.reads.reportPainted(visible);
  }

  Iterable<_VisibleInboxRow> _visibleRows() sync* {
    final list = _list.currentContext?.findRenderObject();
    if (list is! RenderSliverMultiBoxAdaptor || !list.attached) return;
    final top = FeedScreenHeader.extentOf(context);
    final bottom =
        MediaQuery.sizeOf(context).height -
        MediaQuery.paddingOf(context).bottom;
    if (bottom <= top) return;
    for (var row = list.firstChild; row != null; row = list.childAfter(row)) {
      var index = list.indexOf(row);
      if (_olderIndex case final boundary?) {
        if (index == boundary) continue;
        if (index > boundary) index--;
      }
      final offset = list.childScrollOffset(row);
      if (index >= _renderedEntries.length || !row.hasSize || offset == null) {
        continue;
      }
      final start = row.localToGlobal(Offset.zero).dy;
      final height = row.size.height;
      if (start < bottom && start + height > top && height > 0) {
        final visibleHeight =
            height -
            (top - start).clamp(0, height) -
            (start + height - bottom).clamp(0, height);
        yield (
          item: _renderedEntries[index].item,
          offset: offset - list.constraints.scrollOffset,
          height: height,
          visibleHeight: visibleHeight,
          remainingExtent: bottom - start,
        );
      }
    }
  }

  Future<void> _loadMore({Duration offlineFeedback = Duration.zero}) =>
      _inbox.loadMore(
        offlineFeedback: offlineFeedback,
        viewportRows: () => {
          if (mounted && _canSeeList)
            for (final row in _visibleRows())
              row.item.id: (row.remainingExtent / FeedInboxRow.minimumHeight)
                  .ceil(),
        },
      );

  void _onScroll(ScrollNotification notification) {
    if (_inbox.reads.needsPaintSample) _schedulePaintCheck();
    if (_canSeeList &&
        notification is ScrollUpdateNotification &&
        notification.metrics.extentAfter < 220 &&
        (notification.scrollDelta ?? 0) > 0 &&
        _inbox.state.status == FeedInboxStatus.ready) {
      unawaited(_loadMore());
    }
  }

  bool _onScrollMetrics(ScrollMetricsNotification notification) {
    if (notification.depth != 0) return false;
    final metrics = notification.metrics;
    // The reserved footer can itself make a short list scrollable.
    final fits =
        metrics.maxScrollExtent - metrics.minScrollExtent <= _paginationHeight;
    if (fits != _contentFits) setState(() => _contentFits = fits);
    return false;
  }

  void _onOlderMotion(AnimationStatus status) {
    if (status != AnimationStatus.dismissed) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_olderMotion.isDismissed ||
          _shownOlderBefore == _wantedOlderBefore) {
        return;
      }
      setState(() {
        _shownOlderBefore = null;
        _rows = null;
      });
    });
  }

  int? _olderMarkerIndex(List<FeedInboxEntry> entries, bool animate) {
    final lastUnread = entries.lastIndexWhere((entry) => entry.item.unread);
    final target = lastUnread >= 0 && lastUnread < entries.length - 1
        ? lastUnread + 1
        : null;
    final wanted = target == null ? null : entries[target].item.id;
    _wantedOlderBefore = wanted;
    final shown = entries.indexWhere(
      (entry) => entry.item.id == _shownOlderBefore,
    );
    if (!animate || shown < 0 || _olderMotion.isDismissed) {
      _shownOlderBefore = wanted;
      if (animate && target != null && _renderedEntries.isNotEmpty) {
        _olderMotion.forward(from: 0);
      } else {
        _olderMotion.value = target == null ? 0 : 1;
      }
      return target;
    }
    if (_shownOlderBefore != wanted) {
      if (_olderMotion.status != AnimationStatus.reverse) {
        _olderMotion.reverse();
      }
    } else if (_olderMotion.status == AnimationStatus.reverse) {
      _olderMotion.forward();
    }
    return shown;
  }

  void _animateHead(List<FeedInboxEntry> entries, Set<String> previousIds) {
    _entering.addAll(
      entries
          .map((entry) => entry.item.id)
          .takeWhile((id) => !previousIds.contains(id)),
    );
    if (_entering.isEmpty) return;
    _entranceWindow?.cancel();
    _entranceWindow = Timer(feedCommentMotionDuration, () {
      _entering.clear();
      if (_inbox.reads.needsPaintSample) _schedulePaintCheck();
    });
  }

  SliverList _listFor(FeedInboxState state, EdgeInsets insets) {
    final entries = state.entries;
    final animate = !MediaQuery.disableAnimationsOf(context);
    if (_rows case final rows?
        when identical(_renderedEntries, entries) &&
            _rowInsets == insets &&
            _animateRows == animate) {
      return rows;
    }
    final olderIndex = _olderMarkerIndex(entries, animate);
    const olderKey = ValueKey<int>(0);
    final indices = {
      for (final (index, entry) in entries.indexed)
        ValueKey(entry.item.id): olderIndex != null && index >= olderIndex
            ? index + 1
            : index,
      olderKey: ?olderIndex,
    };
    FeedScrollAnchor? anchor;
    final recovered = _renderedRecoveryRevision != state.recoveryRevision;
    final ids = {for (final entry in _renderedEntries) entry.item.id};
    final prepended =
        entries.isNotEmpty &&
        ids.isNotEmpty &&
        !ids.contains(entries.first.item.id);
    final list = _list.currentContext?.findRenderObject();
    final scrolled =
        list is RenderSliverMultiBoxAdaptor &&
        list.geometry != null &&
        list.constraints.scrollOffset > 0.5;
    if (recovered || prepended && scrolled) {
      for (final row in _visibleRows()) {
        if (indices[ValueKey(row.item.id)] case final index?) {
          anchor = (index: index, offset: row.offset);
          break;
        }
      }
    } else if (prepended && animate) {
      _animateHead(entries, ids);
    }
    _renderedRecoveryRevision = state.recoveryRevision;
    _renderedEntries = entries;
    _rowInsets = insets;
    _olderIndex = olderIndex;
    _animateRows = animate;
    return _rows = FeedAnchoredSliverList(
      key: _list,
      anchor: anchor,
      delegate: SliverChildBuilderDelegate(
        (context, index) {
          if (index == olderIndex) {
            return SizeTransition(
              key: olderKey,
              sizeFactor: _olderReveal,
              child: FadeTransition(
                opacity: _olderReveal,
                child: Padding(
                  padding: insets.add(const EdgeInsets.symmetric(vertical: 8)),
                  child: Center(
                    child: Semantics(
                      header: true,
                      child: Text(
                        context.l10n.feedInboxOlder,
                        style: feedPaginationLabelStyle(context).copyWith(
                          color: context.colorScheme.onSurface,
                          fontSize: 16,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ),
              ),
            );
          }
          final item =
              entries[olderIndex != null && index > olderIndex
                      ? index - 1
                      : index]
                  .item;
          return FeedRowEntrance(
            key: ValueKey(item.id),
            animate: _entering.contains(item.id),
            grow: true,
            child: FeedInboxRow(
              item: item,
              insets: insets,
              inbox: _inbox,
              actions: widget.actions,
              onOpen: _openItem,
              thumbnailsReady: _thumbnailsReady,
            ),
          );
        },
        childCount: indices.length,
        addAutomaticKeepAlives: false,
        findChildIndexCallback: (key) => indices[key],
      ),
    );
  }

  Future<void> _openItem(FeedInboxItem item) async {
    if (!_inbox.active ||
        ModalRoute.isCurrentOf(context) == false ||
        !_inbox.state.entries.any((entry) => identical(entry.item, item))) {
      return;
    }
    final repository = _inbox.repository;
    if (item.decisionId case final decisionId?
        when repository is IFeedInboxModerationRepository && !_moderationOpen) {
      _moderationOpen = true;
      try {
        await showFeedInboxModeration(
          context,
          notice: item,
          decisionId: decisionId,
          accounts: widget.accounts,
          inbox: _inbox,
        );
      } finally {
        _moderationOpen = false;
      }
      return;
    }
    final id = item.postId;
    if (id == null || widget.actions?.beginDetail() == false) return;
    try {
      await openFeedPostRoute(context.router, id, commentId: item.commentId);
    } finally {
      widget.actions?.endDetail();
    }
  }

  @override
  Widget build(BuildContext context) {
    final header = FeedScreenHeader.extentOf(context);
    final safe = MediaQuery.paddingOf(context);
    const gutter = PrimaryHeaderGeometry.horizontalPadding;
    return BlocBuilder<FeedInboxCubit, FeedInboxState>(
      bloc: _inbox,
      builder: (context, state) {
        final refreshing = state.status == FeedInboxStatus.refreshing;
        final entries = state.entries;
        if (!_opened || _inbox.reads.needsPaintSample) _schedulePaintCheck();
        return PullRefresh(
          indicatorTop: header,
          refreshing:
              refreshing || state.status == FeedInboxStatus.retryingHead,
          onRefresh: _inbox.refresh,
          onScroll: _onScroll,
          useSliverInset: true,
          showExternalProgress: refreshing,
          reserveExternalSpace: true,
          showIndicatorInGap: true,
          child: NotificationListener<ScrollMetricsNotification>(
            onNotification: _onScrollMetrics,
            child: CustomScrollView(
              physics: PullRefresh.physics,
              scrollCacheExtent: const ScrollCacheExtent.pixels(160),
              slivers: [
                SliverToBoxAdapter(child: SizedBox(height: header)),
                const SliverPullRefreshGap(preserveOffscreenPosition: true),
                _listFor(
                  state,
                  EdgeInsets.only(
                    left: safe.left + gutter,
                    right: safe.right + gutter,
                  ),
                ),
                if (entries.isEmpty && state.cursor == null)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Padding(
                      padding: EdgeInsets.only(bottom: safe.bottom),
                      child: Center(child: _footer(context, state)),
                    ),
                  )
                else
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.only(bottom: safe.bottom),
                      child: _footer(context, state),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _footer(BuildContext context, FeedInboxState state) {
    final l10n = context.l10n;
    final empty = state.entries.isEmpty;
    final status = state.status;
    final refreshing = status == FeedInboxStatus.refreshing;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    final content = switch (status) {
      FeedInboxStatus.pageFailed ||
      FeedInboxStatus.retryingPage ||
      FeedInboxStatus.retryingHead ||
      FeedInboxStatus.refreshFailed => Padding(
        key: const ValueKey('inbox_retry'),
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            EmptyChatState(message: l10n.feedInboxFailed, showImage: false),
            const SizedBox(height: 8),
            FeedPaginationRetry(
              label: l10n.feedRetry,
              retrying:
                  status == FeedInboxStatus.retryingPage ||
                  status == FeedInboxStatus.retryingHead,
              onPressed: status == FeedInboxStatus.refreshFailed
                  ? () => _inbox.retryHead(
                      minimumFeedback: PullRefresh.minimumFeedbackDuration,
                    )
                  : () => _loadMore(
                      offlineFeedback: PullRefresh.minimumFeedbackDuration,
                    ),
            ),
          ],
        ),
      ),
      FeedInboxStatus.paging ||
      FeedInboxStatus.ready ||
      FeedInboxStatus.continuationPaused ||
      FeedInboxStatus.refreshingCached when state.cursor != null => SizedBox(
        key: const ValueKey('inbox_pagination'),
        height: _paginationHeight,
        child: Center(
          key: status == FeedInboxStatus.paging
              ? const ValueKey('inbox_paging')
              : null,
          child: switch (status) {
            FeedInboxStatus.paging => feedPaginationIndicator(),
            FeedInboxStatus.continuationPaused => FeedPaginationAction(
              label: l10n.feedLoadMore,
              onPressed: _loadMore,
            ),
            FeedInboxStatus.ready when _contentFits => FeedPaginationAction(
              label: l10n.feedLoadMore,
              onPressed: _loadMore,
            ),
            _ => null,
          },
        ),
      ),
      FeedInboxStatus.ready when empty => EmptyChatState(
        key: const ValueKey('inbox_empty'),
        message: l10n.feedInboxEmpty,
        showImage: false,
      ),
      _ => const SizedBox.shrink(key: ValueKey('inbox_idle')),
    };
    return IgnorePointer(
      ignoring: refreshing || status == FeedInboxStatus.paging,
      child: AnimatedStatusSwitcher(
        duration: duration,
        scaleTransition: false,
        child: content,
      ),
    );
  }
}
