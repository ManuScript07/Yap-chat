import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:yap_chat/core/core.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/repositories/feed/feed.dart';
import 'package:yap_chat/ui/ui.dart';

import 'feed_post_card.dart';
import 'feed_post_details.dart';
import 'feed_attention_region.dart';

class FeedTabView extends StatefulWidget {
  const FeedTabView({
    super.key,
    required this.timeline,
    required this.controller,
    required this.headerExtent,
    required this.onHeaderScroll,
    required this.bottomPadding,
    required this.navigationHeight,
    required this.visibleHeaderHeight,
    required this.visible,
    required this.onUpdateLocation,
    this.locationPending = false,
    this.updatingLocation = false,
  });

  final FeedCubit timeline;
  final ScrollController controller;
  final double headerExtent;
  final void Function(double pixels, double delta) onHeaderScroll;
  final double bottomPadding;
  final double navigationHeight;
  final double Function() visibleHeaderHeight;
  final bool visible;
  final VoidCallback? onUpdateLocation;
  final bool locationPending;
  final bool updatingLocation;

  @override
  State<FeedTabView> createState() => _FeedTabViewState();
}

class _FeedTabViewState extends State<FeedTabView>
    with AutomaticKeepAliveClientMixin<FeedTabView> {
  bool _scrollingTowardEnd = false;
  late bool _visited = widget.visible;

  // Retain the visited viewport across horizontal swipes. Its vertical sliver
  // still disposes cards outside the viewport and scroll cache.
  @override
  bool get wantKeepAlive => _visited;

  @override
  void didUpdateWidget(covariant FeedTabView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_visited && widget.visible) {
      _visited = true;
      updateKeepAlive();
    }
  }

  void _onScroll(ScrollNotification notification) {
    if (!widget.visible ||
        notification.depth != 0 ||
        notification.metrics.axis != Axis.vertical) {
      return;
    }
    if (notification is ScrollStartNotification ||
        notification is ScrollEndNotification) {
      _scrollingTowardEnd = false;
    }
    if (notification case ScrollUpdateNotification(
      :final metrics,
      :final scrollDelta?,
    )) {
      // Overscroll and its rebound move the refresh content, not the header.
      final before = (metrics.pixels - scrollDelta).clamp(
        metrics.minScrollExtent,
        metrics.maxScrollExtent,
      );
      final after = metrics.pixels.clamp(
        metrics.minScrollExtent,
        metrics.maxScrollExtent,
      );
      widget.onHeaderScroll(after - metrics.minScrollExtent, after - before);
    }
    if (notification is ScrollUpdateNotification &&
        notification.dragDetails != null) {
      _scrollingTowardEnd = (notification.scrollDelta ?? 0) > 0;
    }
    if (notification is ScrollUpdateNotification &&
        _scrollingTowardEnd &&
        notification.metrics.extentAfter < 480) {
      final timeline = widget.timeline;
      final state = timeline.state;
      if (state.canContinue && !state.loading && state.failure == null) {
        _scrollingTowardEnd = false;
        // Scroll notifications arrive after layout. Start the request outside it.
        scheduleMicrotask(() {
          if (mounted && widget.visible) unawaited(timeline.loadMore());
        });
      }
    }
  }

  Future<void> _refreshHead() {
    final timeline = widget.timeline;
    final state = timeline.state;
    return timeline.refresh(
      force: state.rows.posts.isEmpty && state.failure != null,
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final timeline = widget.timeline;
    if (!timeline.locationBound) return _scroll();
    return BlocSelector<FeedCubit, FeedState, (bool, bool)>(
      bloc: timeline,
      selector: (state) => (
        state.failure == FeedFailure.locationRequired,
        !state.loaded && state.rows.posts.isEmpty && state.failure == null,
      ),
      builder: (context, status) {
        final (requiresLocation, waitingForFirstPage) = status;
        final pending = widget.locationPending;
        final showGate =
            widget.updatingLocation || requiresLocation && !pending;
        final showProgress = !showGate && (pending || waitingForFirstPage);
        final blocked = showGate || showProgress;
        return Stack(
          fit: StackFit.expand,
          children: [
            ExcludeFocus(
              excluding: blocked,
              child: ExcludeSemantics(
                excluding: blocked,
                child: AbsorbPointer(
                  absorbing: blocked,
                  child: Opacity(
                    opacity: pending ? 0 : 1,
                    child: _scroll(requiresLocation: blocked),
                  ),
                ),
              ),
            ),
            if (showProgress)
              Positioned(
                top:
                    widget
                        .visibleHeaderHeight()
                        .clamp(
                          MediaQuery.paddingOf(context).top,
                          double.infinity,
                        )
                        .toDouble() +
                    16,
                left: 0,
                right: 0,
                child: const IgnorePointer(
                  child: PullRefreshIndicator(
                    key: ValueKey('feed_nearby_location_check'),
                    opacity: 1,
                    progress: 1,
                    spinning: true,
                  ),
                ),
              )
            else if (showGate) ...[
              const ClipRect(child: LocationRequiredBackdrop()),
              LocationRequiredOverlay(
                bottomInset: widget.bottomPadding,
                onRetry: widget.onUpdateLocation,
                updatingLocation: widget.updatingLocation,
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _scroll({bool requiresLocation = false}) {
    final timeline = widget.timeline;
    return BlocSelector<FeedCubit, FeedState, bool>(
      bloc: timeline,
      selector: (state) =>
          widget.visible && !requiresLocation && state.refreshing,
      builder: (context, refreshing) => FeedAttentionRegion(
        actions: timeline.actions,
        visible: widget.visible && !requiresLocation,
        visibleBounds: (size) => Rect.fromLTRB(
          0,
          widget.visibleHeaderHeight(),
          size.width,
          size.height - widget.navigationHeight,
        ),
        child: PullRefresh(
          refreshing: refreshing,
          showExternalProgress: true,
          reserveExternalSpace: true,
          showIndicatorInGap: true,
          indicatorTop: widget.headerExtent,
          indicatorKey: const ValueKey('feed_pull_indicator'),
          useSliverInset: true,
          onRefresh: _refreshHead,
          onScroll: _onScroll,
          child: CustomScrollView(
            key: PageStorageKey((
              timeline.cacheKey,
              timeline.account.generation,
            )),
            controller: widget.controller,
            physics: PullRefresh.physics,
            scrollCacheExtent: const ScrollCacheExtent.pixels(160),
            slivers: [
              SliverToBoxAdapter(child: SizedBox(height: widget.headerExtent)),
              const SliverPullRefreshGap(preserveOffscreenPosition: true),
              _FeedRows(
                timeline: timeline,
                visible: widget.visible && !requiresLocation,
              ),
              BlocSelector<FeedCubit, FeedState, FeedFooter>(
                bloc: timeline,
                selector: (state) => state.footer,
                builder: _footer,
              ),
              SliverLayoutBuilder(
                builder: (context, constraints) {
                  // Even an empty tab must be able to scroll past the header.
                  final remaining =
                      constraints.viewportMainAxisExtent +
                      widget.headerExtent -
                      constraints.precedingScrollExtent;
                  return remaining > 0
                      ? SliverToBoxAdapter(child: SizedBox(height: remaining))
                      : const SliverToBoxAdapter();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _footer(BuildContext context, FeedFooter state) {
    final timeline = widget.timeline;
    final l10n = context.l10n;
    final failure = state.failure;
    final empty = state.empty;
    final retryingAppend = state.retryingAppend && !empty;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    if (failure == FeedFailure.locationRequired) {
      return const SliverToBoxAdapter();
    }
    Widget content = const SizedBox.shrink(key: ValueKey('feed_footer_idle'));
    // PullRefresh owns first-load feedback under the header.
    if (state.loading && !retryingAppend && (!empty || state.loaded)) {
      content = const Padding(
        key: ValueKey('feed_footer_loading'),
        padding: EdgeInsets.all(16),
        child: PullRefreshIndicator(
          opacity: 1,
          progress: 1,
          spinning: true,
          size: 24,
          strokeWidth: 3,
        ),
      );
    } else if (!state.refreshing &&
        !empty &&
        !state.canContinue &&
        failure == FeedFailure.sessionExpired) {
      content = EmptyChatState(
        key: const ValueKey('feed_footer_continuation_expired'),
        message: l10n.feedContinuationExpired,
        showImage: false,
      );
    } else if (!state.refreshing && (failure != null || retryingAppend)) {
      content = Column(
        key: const ValueKey('feed_footer_error'),
        mainAxisSize: MainAxisSize.min,
        children: [
          EmptyChatState(message: l10n.feedLoadFailed, showImage: false),
          if (empty || state.canContinue || retryingAppend) ...[
            const SizedBox(height: 8),
            Stack(
              alignment: Alignment.center,
              children: [
                IgnorePointer(
                  ignoring: retryingAppend,
                  child: ExcludeFocus(
                    excluding: retryingAppend,
                    child: AnimatedOpacity(
                      opacity: retryingAppend ? 0 : 1,
                      duration: duration,
                      child: RetryPillButton(
                        onPressed: timeline.retry,
                        label: l10n.feedRetry,
                      ),
                    ),
                  ),
                ),
                if (!empty)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: PullRefreshIndicator(
                        key: const ValueKey('feed_footer_retry_indicator'),
                        opacity: retryingAppend ? 1 : 0,
                        progress: 1,
                        spinning: retryingAppend,
                        size: 24,
                        strokeWidth: 3,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      );
    } else if (!state.refreshing &&
        empty &&
        state.loaded &&
        !state.canContinue) {
      content = EmptyChatState(
        key: const ValueKey('feed_footer_empty'),
        message: l10n.feedEmpty,
        showImage: false,
      );
    }

    final body = Padding(
      padding: EdgeInsets.fromLTRB(24, 12, 24, widget.bottomPadding),
      child: IgnorePointer(
        ignoring: state.refreshing,
        child: AnimatedStatusSwitcher(
          duration: duration,
          scaleTransition: false,
          child: content,
        ),
      ),
    );
    return empty
        ? SliverFillRemaining(hasScrollBody: false, child: body)
        : SliverToBoxAdapter(child: body);
  }
}

class _FeedRows extends StatefulWidget {
  const _FeedRows({required this.timeline, required this.visible});

  final FeedCubit timeline;
  final bool visible;

  @override
  State<_FeedRows> createState() => _FeedRowsState();
}

class _FeedRowsState extends State<_FeedRows> {
  // The delegate may revisit mounted children when its count changes.
  // Reuse their widget instances, while letting removed posts be collected.
  Expando<Widget> _cards = Expando();

  @override
  void didUpdateWidget(covariant _FeedRows oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible != widget.visible) _cards = Expando();
  }

  @override
  Widget build(BuildContext context) {
    final timeline = widget.timeline;
    return BlocSelector<FeedCubit, FeedState, FeedRows>(
      bloc: timeline,
      selector: (state) => state.rows,
      builder: (context, rows) => SliverList.builder(
        itemCount: rows.posts.length,
        addAutomaticKeepAlives: false,
        findChildIndexCallback: (key) =>
            rows.indexOf((key as ValueKey<String>).value),
        itemBuilder: (context, index) {
          final post = rows.posts[index];
          if (_cards[post] case final cached?) return cached;
          void open(String id, {bool comments = false}) {
            unawaited(
              openFeedPost(
                this.context,
                timeline,
                id,
                initial: post.id == id ? post : post.original,
                withFeedback: comments,
              ),
            );
          }

          return _cards[post] = FeedAttentionCard(
            key: ValueKey(post.id),
            post: post,
            child: FeedPostCard(
              post: post,
              timeline: timeline,
              visible: widget.visible,
              onOpenPost: open,
              onOpenComments: (id) => open(id, comments: true),
            ),
          );
        },
      ),
    );
  }
}
