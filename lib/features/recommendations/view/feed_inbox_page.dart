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

import 'feed_inbox_row.dart';
import 'feed_screen_header.dart';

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
  const _InboxContent({super.key, required this.inbox, required this.actions});

  final FeedInboxCubit inbox;
  final FeedActionsCubit? actions;

  @override
  State<_InboxContent> createState() => _InboxContentState();
}

class _InboxContentState extends State<_InboxContent>
    with WidgetsBindingObserver {
  final _list = GlobalKey();
  List<FeedInboxEntry> _renderedEntries = const [];
  ModalRoute<dynamic>? _route;
  late bool _foreground;
  bool _paintCheckScheduled = false;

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
    unawaited(_inbox.open());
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
      if (visible && _inbox.reads.needsPaintSample) _reportVisibleRows();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _reportVisibleRows() {
    final entries = _renderedEntries;
    if (!identical(entries, _inbox.state.entries)) return;
    final list = _list.currentContext?.findRenderObject();
    if (list is! RenderSliverMultiBoxAdaptor || !list.attached) return;
    final top = FeedScreenHeader.extentOf(context);
    final bottom =
        MediaQuery.sizeOf(context).height -
        MediaQuery.paddingOf(context).bottom;
    final visible = <FeedInboxItem>{};
    for (var row = list.firstChild; row != null; row = list.childAfter(row)) {
      final index = list.indexOf(row);
      if (index >= entries.length ||
          !row.hasSize ||
          row.size.height <= 0 ||
          !entries[index].item.unread) {
        continue;
      }
      final start = row.localToGlobal(Offset.zero).dy;
      final height = row.size.height;
      final required = height.clamp(0.0, 48.0);
      if (start + height >= top + required &&
          start <= bottom - required &&
          bottom - top >= required) {
        visible.add(entries[index].item);
      }
    }
    if (visible.isNotEmpty) _inbox.reads.reportPainted(visible);
  }

  void _onScroll(ScrollNotification notification) {
    if (_inbox.reads.needsPaintSample) _schedulePaintCheck();
    if (notification is ScrollUpdateNotification &&
        notification.metrics.extentAfter < 220 &&
        (notification.scrollDelta ?? 0) > 0 &&
        _inbox.state.status == FeedInboxStatus.ready) {
      unawaited(_inbox.loadMore());
    }
  }

  Future<void> _openPost(FeedInboxItem item) async {
    final id = item.postId;
    if (id == null ||
        !_inbox.active ||
        ModalRoute.isCurrentOf(context) == false ||
        !_inbox.state.entries.any((entry) => identical(entry.item, item)) ||
        widget.actions?.beginDetail() == false) {
      return;
    }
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
        _renderedEntries = entries;
        _schedulePaintCheck();
        final indices = {
          for (var index = 0; index < entries.length; index++)
            entries[index].item.id: index,
        };
        return PullRefresh(
          indicatorTop: header,
          refreshing: refreshing,
          onRefresh: _inbox.refresh,
          onScroll: _onScroll,
          useSliverInset: true,
          showExternalProgress: true,
          reserveExternalSpace: true,
          showIndicatorInGap: true,
          child: CustomScrollView(
            physics: PullRefresh.physics,
            scrollCacheExtent: const ScrollCacheExtent.pixels(160),
            slivers: [
              SliverToBoxAdapter(child: SizedBox(height: header)),
              const SliverPullRefreshGap(preserveOffscreenPosition: true),
              SliverList(
                key: _list,
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final item = entries[index].item;
                    return Column(
                      key: ValueKey(item.id),
                      children: [
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            safe.left + gutter,
                            0,
                            safe.right + gutter,
                            0,
                          ),
                          child: FeedInboxRow(
                            item: item,
                            inbox: _inbox,
                            actions: widget.actions,
                            onOpenPost: _openPost,
                          ),
                        ),
                        if (index < entries.length - 1)
                          const Divider(height: 1, thickness: 1),
                      ],
                    );
                  },
                  childCount: entries.length,
                  findChildIndexCallback: (key) =>
                      indices[(key as ValueKey<String>).value],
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
        );
      },
    );
  }

  Widget _footer(BuildContext context, FeedInboxState state) {
    final l10n = context.l10n;
    final empty = state.entries.isEmpty;
    final showRetry =
        state.status == FeedInboxStatus.refreshFailed ||
        state.status == FeedInboxStatus.pageFailed;
    final paging = state.status == FeedInboxStatus.paging;
    final next = state.status == FeedInboxStatus.ready && state.cursor != null;
    final showEmpty = empty && !next && state.status == FeedInboxStatus.ready;
    return AnimatedSize(
      duration: const Duration(milliseconds: 180),
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 160),
        child: showRetry
            ? Padding(
                key: const ValueKey('retry'),
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    EmptyChatState(
                      message: l10n.feedInboxFailed,
                      showImage: false,
                    ),
                    const SizedBox(height: 8),
                    RetryPillButton(
                      label: l10n.feedRetry,
                      onPressed: state.status == FeedInboxStatus.pageFailed
                          ? () => _inbox.loadMore(
                              offlineFeedback:
                                  PullRefresh.minimumFeedbackDuration,
                            )
                          : () => _inbox.refresh(
                              offlineFeedback:
                                  PullRefresh.minimumFeedbackDuration,
                            ),
                    ),
                  ],
                ),
              )
            : paging || next
            ? SizedBox(
                key: ValueKey(paging),
                height: 56,
                child: Center(
                  child: paging
                      ? const PullRefreshIndicator(
                          opacity: 1,
                          progress: 1,
                          spinning: true,
                          size: 24,
                        )
                      : TextButton(
                          onPressed: _inbox.loadMore,
                          child: Text(l10n.feedLoadMore),
                        ),
                ),
              )
            : showEmpty
            ? EmptyChatState(
                key: const ValueKey('empty'),
                message: l10n.feedInboxEmpty,
                showImage: false,
              )
            : const SizedBox.shrink(),
      ),
    );
  }
}
