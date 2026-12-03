import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:yap_chat/core/core.dart';
import 'package:yap_chat/features/auth/bloc/bloc.dart';
import 'package:yap_chat/features/profile/data/data.dart';
import 'package:yap_chat/features/profile/view/view.dart';
import 'package:yap_chat/features/profile/widgets/widgets.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/repositories/feed/feed.dart';
import 'package:yap_chat/ui/ui.dart';

import 'feed_anchored_sliver_list.dart';
import 'feed_post_controls.dart';
import 'feed_comment_motion.dart';
import 'feed_comment_delivery_status.dart';

typedef _CommentListItem = ({
  Key key,
  Widget Function() build,
  String? expandedThread,
  FeedComment? comment,
});

class FeedCommentsSliver extends StatefulWidget {
  const FeedCommentsSliver({
    super.key,
    required this.comments,
    required this.timeline,
    required this.onReply,
    required this.onRetryPublication,
    required this.refreshing,
    required this.postFailed,
    required this.viewport,
    required this.highlight,
  });

  final FeedCommentsCubit comments;
  final FeedCubit timeline;
  final ValueChanged<FeedComment> onReply;
  final VoidCallback onRetryPublication;
  final bool refreshing;
  final bool postFailed;
  final Rect? Function() viewport;
  final ValueListenable<String?> highlight;

  @override
  State<FeedCommentsSliver> createState() => FeedCommentsSliverState();
}

class FeedCommentsSliverState extends State<FeedCommentsSliver> {
  final _list = GlobalKey();
  final _start = GlobalKey();
  List<_CommentListItem> _rows = const [];
  final _entering = <Key, bool>{};
  final _exiting = <Key, ({Key? before, double height})>{};
  Timer? _entryWindow;
  Timer? _exitWindow;
  int _deletionsSeen = 0;
  FeedCommentSort? _presentedSort;
  bool _presentedHead = false;

  RenderBox? get renderedStart {
    final box = _start.currentContext?.findRenderObject();
    return box is RenderBox && box.attached && box.hasSize ? box : null;
  }

  RenderBox? renderedComment(String id) {
    final list = _list.currentContext?.findRenderObject();
    if (list is! RenderSliverMultiBoxAdaptor || !list.attached) return null;
    for (var row = list.firstChild; row != null; row = list.childAfter(row)) {
      final index = list.indexOf(row);
      if (index < _rows.length &&
          row.hasSize &&
          _rows[index].comment?.id == id) {
        return row;
      }
    }
    return null;
  }

  Iterable<(_CommentListItem, double)> _visibleRows(
    double top,
    double bottom,
  ) sync* {
    final list = _list.currentContext?.findRenderObject();
    if (list is! RenderSliverMultiBoxAdaptor || !list.attached) return;
    for (var row = list.firstChild; row != null; row = list.childAfter(row)) {
      final index = list.indexOf(row);
      if (index >= _rows.length || !row.hasSize) continue;
      final start = row.localToGlobal(Offset.zero).dy;
      final offset = list.childScrollOffset(row);
      if (offset != null && start < bottom && start + row.size.height > top) {
        yield (_rows[index], offset - list.constraints.scrollOffset);
      }
    }
  }

  Set<String> visibleThreads({required double top, required double bottom}) => {
    for (final (row, _) in _visibleRows(top, bottom)) ?row.expandedThread,
  };

  Map<String?, String> visibleAnchors() {
    final viewport = widget.viewport();
    if (viewport == null) return {};
    final anchors = <String?, String>{};
    for (final (row, _) in _visibleRows(viewport.top, viewport.bottom)) {
      final comment = row.comment;
      if (comment == null) continue;
      anchors.putIfAbsent(null, () => comment.threadId);
      if (comment.id != comment.threadId) {
        anchors.putIfAbsent(comment.threadId, () => comment.id);
      }
    }
    return anchors;
  }

  List<_CommentListItem> _withExits(
    List<_CommentListItem> rows,
    FeedCommentSort sort,
  ) {
    final deletions = widget.comments.actions.commentDeletionCount;
    final changed = deletions != _deletionsSeen;
    _deletionsSeen = deletions;
    if (_presentedSort != sort || MediaQuery.disableAnimationsOf(context)) {
      _exitWindow?.cancel();
      _exiting.clear();
      return rows;
    }
    if (!changed && _exiting.isEmpty) return rows;
    final retained = {for (final row in rows) row.key};
    final removesComment =
        changed &&
        _rows.any((row) {
          final comment = row.comment;
          return comment != null &&
              !retained.contains(row.key) &&
              widget.comments.actions.commentDeleted(comment.id);
        });
    final list = _list.currentContext?.findRenderObject();
    if (removesComment &&
        list is RenderSliverMultiBoxAdaptor &&
        list.attached) {
      final heights = <Key, double>{};
      for (var box = list.firstChild; box != null; box = list.childAfter(box)) {
        final index = list.indexOf(box);
        if (index >= _rows.length || !box.hasSize) continue;
        final key = _rows[index].key;
        if (!retained.contains(key) && box.size.height > 0) {
          heights[key] = box.size.height;
        }
      }
      if (heights.isNotEmpty) {
        Key? next;
        for (final row in _rows.reversed) {
          if (retained.contains(row.key)) {
            next = row.key;
          } else if (heights[row.key] case final height?) {
            _exiting.putIfAbsent(row.key, () => (before: next, height: height));
          }
        }
        _exitWindow?.cancel();
        _exitWindow = Timer(feedCommentMotionDuration, () {
          if (mounted) setState(_exiting.clear);
        });
      }
    }
    if (_exiting.isEmpty) return rows;
    final gaps = <Key?, List<_CommentListItem>>{};
    for (final entry in _exiting.entries.toList().reversed) {
      final before = entry.value.before;
      gaps.putIfAbsent(retained.contains(before) ? before : null, () => []).add(
        (
          key: entry.key,
          build: () => FeedCommentExit(height: entry.value.height),
          expandedThread: null,
          comment: null,
        ),
      );
    }
    return [
      for (final row in rows) ...[...?gaps[row.key], row],
      ...?gaps[null],
    ];
  }

  FeedScrollAnchor? _updateRows(
    List<_CommentListItem> rows,
    Map<Key, int> positions,
    FeedCommentsState state,
  ) {
    final sameSort = _presentedSort == state.sort;
    final changed =
        rows.length != _rows.length ||
        rows.indexed.any((item) => item.$2.key != _rows[item.$1].key);
    FeedScrollAnchor? anchor;
    if (sameSort && changed) {
      final viewport = widget.viewport();
      if (viewport != null) {
        for (final (row, offset) in _visibleRows(
          viewport.top,
          viewport.bottom,
        )) {
          if (row.comment == null) continue;
          if (positions[row.key] case final index?) {
            anchor = (index: index, offset: offset);
            break;
          }
        }
      }
      if (!MediaQuery.disableAnimationsOf(context)) {
        final previous = {for (final item in _rows) item.key};
        for (final (index, row) in rows.indexed) {
          final comment = row.comment;
          if (comment == null || previous.contains(row.key)) continue;
          final local = widget.comments.isLocalInsertion(comment);
          if (!_presentedHead && !local) continue;
          // Rows ahead of the reading anchor keep their final height so
          // viewport correction can happen before any frame is painted.
          _entering[row.key] =
              local && (anchor == null || index > anchor.index);
        }
        if (_entering.isNotEmpty) {
          _entryWindow?.cancel();
          _entryWindow = Timer(feedCommentMotionDuration, _entering.clear);
        }
      }
    } else if (!sameSort) {
      _entering.clear();
    }
    _presentedSort = state.sort;
    _presentedHead = state.loaded;
    _rows = rows;
    return anchor;
  }

  @override
  void dispose() {
    _entryWindow?.cancel();
    _exitWindow?.cancel();
    super.dispose();
  }

  @override
  Widget build(
    BuildContext context,
  ) => BlocBuilder<FeedCommentsCubit, FeedCommentsState>(
    bloc: widget.comments,
    builder: (context, state) {
      final comments = widget.comments;
      if (!comments.canDisplay) return const SliverToBoxAdapter();
      final profile = context.select((AuthBloc? auth) => auth?.state.profile);
      final ownProfile = profile?.id == comments.actions.account.userId
          ? profile
          : null;
      final l10n = context.l10n;
      final padding = MediaQuery.paddingOf(context);
      final locale = Localizations.localeOf(context).toString();
      final compactCount = NumberFormat.compact(locale: locale);
      final fullCount = NumberFormat.decimalPattern(locale);
      final commentsAndDividers = <_CommentListItem>[];
      for (final (index, root) in state.rows.indexed) {
        final replies = comments.replies(root);
        final status = comments.threadStatus(root.id);
        final expanded = status.loaded || status.loading || status.failed;
        final hasBranch =
            replies.isNotEmpty ||
            status.hasNext ||
            !status.loaded &&
                root.replyCount > 0 &&
                root.hasMoreReplies != false;
        void add(
          FeedComment comment, {
          required bool before,
          required bool after,
        }) {
          commentsAndDividers.add((
            key: ValueKey(comment.id),
            build: () {
              Widget row = _CommentRow(
                comment: comment,
                comments: comments,
                timeline: widget.timeline,
                onReply: widget.onReply,
                ownProfile: comment.authorId == ownProfile?.id
                    ? ownProfile
                    : null,
                compactCount: compactCount,
                fullCount: fullCount,
                before: before,
                after: after,
              );
              if (comment.id == state.focusedId) {
                row = ValueListenableBuilder(
                  valueListenable: widget.highlight,
                  child: row,
                  builder: (context, highlighted, child) => AnimatedContainer(
                    key: ValueKey(('comment-highlight', comment.id)),
                    width: double.infinity,
                    duration: MediaQuery.disableAnimationsOf(context)
                        ? Duration.zero
                        : const Duration(milliseconds: 280),
                    color: context.colorScheme.primary.withValues(
                      alpha: highlighted == comment.id ? .14 : 0,
                    ),
                    child: child,
                  ),
                );
              }
              return before || MediaQuery.disableAnimationsOf(context)
                  ? row
                  : AnimatedSize(
                      alignment: Alignment.topCenter,
                      duration: feedCommentMotionDuration,
                      curve: Curves.easeInOutCubic,
                      child: row,
                    );
            },
            expandedThread: expanded ? root.id : null,
            comment: comment,
          ));
        }

        add(root, before: false, after: hasBranch);
        for (final reply in replies) {
          add(reply, before: true, after: reply != replies.last);
        }
        final canExpand =
            !status.loaded && comments.canOpenReplies(root, replies);
        if (canExpand || expanded) {
          commentsAndDividers.add((
            key: ValueKey(('thread', root.id)),
            build: () => Padding(
              padding: EdgeInsetsDirectional.only(
                start:
                    (Directionality.of(context) == TextDirection.ltr
                        ? padding.left
                        : padding.right) +
                    _CommentRow.contentInset,
              ),
              child: _ThreadFeedback(
                loading: expanded && status.loading && !widget.refreshing,
                retry:
                    expanded &&
                        !status.loading &&
                        status.failed &&
                        !widget.refreshing &&
                        !widget.postFailed
                    ? RetryPillButton(
                        label: l10n.feedRetry,
                        onPressed: comments.canReadPages
                            ? () => comments.nextReplies(root.id)
                            : widget.onRetryPublication,
                      )
                    : null,
                action:
                    !status.loading &&
                        !status.failed &&
                        !widget.refreshing &&
                        (canExpand || status.hasNext)
                    ? _ThreadAction(
                        label: status.hasNext
                            ? l10n.feedLoadMore
                            : l10n.feedShowReplies,
                        onPressed: status.hasNext
                            ? () => comments.nextReplies(root.id)
                            : () => comments.expand(root.id),
                      )
                    : null,
              ),
            ),
            expandedThread: expanded ? root.id : null,
            comment: null,
          ));
        }
        if (index + 1 < state.rows.length) {
          commentsAndDividers.add((
            key: ValueKey(('divider', root.id)),
            build: FeedDivider.new,
            expandedThread: null,
            comment: null,
          ));
        }
      }
      for (final entry in comments.detachedFailedReplies) {
        commentsAndDividers.add((
          key: ValueKey(('failed-comment', entry.id)),
          build: () => Padding(
            padding: EdgeInsets.fromLTRB(
              padding.left + _CommentRow.contentInset,
              FeedDivider.spacing,
              padding.right + PrimaryHeaderGeometry.horizontalPadding,
              FeedDivider.spacing,
            ),
            child: FeedCommentDeliveryStatus(
              entry: entry,
              actions: comments.actions,
              showText: true,
            ),
          ),
          expandedThread: null,
          comment: null,
        ));
      }
      final rows = _withExits(commentsAndDividers, state.sort);
      final positions = {for (final (i, row) in rows.indexed) row.key: i};
      final anchor = _updateRows(rows, positions, state);
      return _CommentRefreshScope(
        refreshing: widget.refreshing,
        child: SliverMainAxisGroup(
          slivers: [
            SliverToBoxAdapter(
              child: Padding(
                key: _start,
                padding: EdgeInsets.only(
                  left: padding.left + PrimaryHeaderGeometry.horizontalPadding,
                  right:
                      padding.right + PrimaryHeaderGeometry.horizontalPadding,
                ),
                child: Row(
                  children: [
                    Flexible(
                      child: _CommentSortMenu(
                        selected: state.sort,
                        onSelected: comments.selectSort,
                      ),
                    ),
                    if (state.pendingSort != null)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(start: 8),
                        child: TweenAnimationBuilder<double>(
                          tween: Tween(begin: 0, end: 1),
                          duration: MediaQuery.disableAnimationsOf(context)
                              ? Duration.zero
                              : const Duration(milliseconds: 220),
                          curve: const Interval(.65, 1, curve: Curves.easeOut),
                          child: const _CommentProgress(),
                          builder: (_, opacity, child) =>
                              Opacity(opacity: opacity, child: child),
                        ),
                      ),
                    if (state.failedSort case final sort?) ...[
                      Flexible(
                        child: Padding(
                          padding: const EdgeInsetsDirectional.only(start: 8),
                          child: Text(
                            l10n.feedCommentsLoadFailed,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.textTheme.bodySmall,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: l10n.feedRetry,
                        onPressed: () => comments.selectSort(sort),
                        icon: const Icon(Icons.refresh_rounded, size: 18),
                        constraints: const BoxConstraints.tightFor(
                          width: 36,
                          height: 36,
                        ),
                        padding: EdgeInsets.zero,
                        style: const ButtonStyle(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            FeedAnchoredSliverList(
              key: _list,
              anchor: anchor,
              delegate: SliverChildBuilderDelegate(
                (_, index) {
                  final row = rows[index];
                  final grow = _entering.remove(row.key);
                  return row.comment == null
                      ? KeyedSubtree(key: row.key, child: row.build())
                      : FeedCommentEntrance(
                          key: row.key,
                          animate: grow != null,
                          grow: grow ?? false,
                          child: row.build(),
                        );
                },
                childCount: rows.length,
                findChildIndexCallback: (key) => positions[key],
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  padding.left + PrimaryHeaderGeometry.horizontalPadding,
                  12,
                  padding.right + PrimaryHeaderGeometry.horizontalPadding,
                  12,
                ),
                child: _CommentLoadFeedback(
                  state: state,
                  refreshing: widget.refreshing,
                  postFailed: widget.postFailed,
                  onRequest: state.failed && comments.retryNeedsPublication
                      ? widget.onRetryPublication
                      : comments.next,
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _ThreadAction extends StatelessWidget {
  const _ThreadAction({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onPressed,
    style: FeedActionButton.style(AlignmentDirectional.centerStart).copyWith(
      textStyle: WidgetStatePropertyAll(
        context.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700),
      ),
    ),
    child: Text(label),
  );
}

class _ThreadFeedback extends StatelessWidget {
  const _ThreadFeedback({required this.loading, this.action, this.retry});

  final bool loading;
  final Widget? action;
  final Widget? retry;

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : feedCommentMotionDuration;
    return IgnorePointer(
      ignoring: loading,
      child: AnimatedSize(
        duration: duration,
        alignment: AlignmentDirectional.topStart,
        curve: Curves.easeOutCubic,
        child: AnimatedStatusSwitcher(
          duration: duration,
          alignment: AlignmentDirectional.topStart,
          scaleTransition: false,
          child: switch ((loading, retry, action)) {
            (true, _, _) => const SizedBox(
              key: ValueKey('thread_loading'),
              height: FeedActionButton.buttonHeight,
              width: double.infinity,
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: _CommentProgress(),
              ),
            ),
            (false, final button?, _) => KeyedSubtree(
              key: const ValueKey('thread_retry'),
              child: button,
            ),
            (false, null, final button?) => KeyedSubtree(
              key: const ValueKey('thread_action'),
              child: button,
            ),
            _ => const SizedBox.shrink(key: ValueKey('thread_idle')),
          },
        ),
      ),
    );
  }
}

class _CommentSortMenu extends StatefulWidget {
  const _CommentSortMenu({required this.selected, required this.onSelected});

  final FeedCommentSort selected;
  final ValueChanged<FeedCommentSort> onSelected;

  @override
  State<_CommentSortMenu> createState() => _CommentSortMenuState();
}

class _CommentSortMenuState extends State<_CommentSortMenu> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final colors = context.colorScheme;
    final textStyle = AppTextStyles.chatName.copyWith(fontSize: 15);
    const panelInset = 4.0;
    final animate = !MediaQuery.disableAnimationsOf(context);
    final panelColor = Color.alphaBlend(
      colors.onSurface.withValues(alpha: .08),
      context.scaffoldBackgroundColor,
    );
    String label(FeedCommentSort sort) => switch (sort) {
      FeedCommentSort.popular => l10n.feedCommentsPopular,
      FeedCommentSort.newFirst => l10n.feedCommentsNew,
      FeedCommentSort.old => l10n.feedCommentsOld,
    };

    return MenuAnchor(
      animated: animate,
      clipBehavior: Clip.antiAlias,
      crossAxisUnconstrained: false,
      onAnimationStatusChanged: (status) {
        final open = status.isForwardOrCompleted;
        if (_open != open) setState(() => _open = open);
      },
      style: MenuStyle(
        alignment: AlignmentDirectional.bottomStart,
        backgroundColor: WidgetStatePropertyAll(panelColor),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(panelInset)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        ),
      ),
      menuChildren: [
        for (final sort in FeedCommentSort.values)
          MenuItemButton(
            key: ValueKey(sort),
            clipBehavior: Clip.antiAlias,
            style:
                MenuItemButton.styleFrom(
                  foregroundColor: sort == widget.selected
                      ? colors.primary
                      : colors.onSurface,
                  textStyle: textStyle,
                  minimumSize: const Size(0, 36),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 4,
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  visualDensity: VisualDensity.standard,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ).copyWith(
                  overlayColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.pressed)) {
                      return Colors.transparent;
                    }
                    return states.contains(WidgetState.focused) ||
                            states.contains(WidgetState.hovered)
                        ? colors.onSurface.withValues(alpha: .08)
                        : Colors.transparent;
                  }),
                ),
            onPressed: () => widget.onSelected(sort),
            child: Semantics(
              selected: sort == widget.selected,
              child: Text(label(sort)),
            ),
          ),
      ],
      builder: (context, controller, _) => Tooltip(
        message: l10n.feedCommentsSort,
        child: TextButton(
          style: TextButton.styleFrom(
            foregroundColor: colors.onSurface,
            padding: EdgeInsets.zero,
            minimumSize: const Size(0, 36),
            visualDensity: VisualDensity.standard,
            overlayColor: Colors.transparent,
            textStyle: textStyle,
          ),
          onPressed: () => _open ? controller.close() : controller.open(),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  label(widget.selected),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 4),
              Transform.translate(
                offset: const Offset(0, 2),
                child: AnimatedRotation(
                  turns: _open ? .5 : 0,
                  duration: animate
                      ? const Duration(milliseconds: 180)
                      : Duration.zero,
                  curve: Curves.easeOutCubic,
                  child: const Icon(Icons.expand_more_rounded, size: 18),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CommentLoadFeedback extends StatefulWidget {
  const _CommentLoadFeedback({
    required this.state,
    required this.onRequest,
    required this.refreshing,
    required this.postFailed,
  });

  final FeedCommentsState state;
  final VoidCallback onRequest;
  final bool refreshing;
  final bool postFailed;

  @override
  State<_CommentLoadFeedback> createState() => _CommentLoadFeedbackState();
}

class _CommentLoadFeedbackState extends State<_CommentLoadFeedback> {
  Timer? _progressDelay;
  bool _showProgress = false;

  @override
  void initState() {
    super.initState();
    _updateProgress();
  }

  @override
  void didUpdateWidget(covariant _CommentLoadFeedback oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state.loading != widget.state.loading ||
        oldWidget.refreshing != widget.refreshing ||
        oldWidget.state.sort != widget.state.sort) {
      _updateProgress();
    }
  }

  void _updateProgress() {
    _progressDelay?.cancel();
    _showProgress = false;
    if (widget.state.loading && !widget.refreshing) {
      _progressDelay = Timer(const Duration(milliseconds: 180), () {
        setState(() => _showProgress = true);
      });
    }
  }

  @override
  void dispose() {
    _progressDelay?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final l10n = context.l10n;
    final Widget content;
    if (widget.refreshing) {
      content = const SizedBox(height: 22, key: ValueKey('waiting'));
    } else if (state.loading) {
      content = _showProgress
          ? const _CommentProgress(key: ValueKey('loading'))
          : const SizedBox(height: 22, key: ValueKey('waiting'));
    } else if (state.failed) {
      content = Column(
        key: const ValueKey('failed'),
        mainAxisSize: MainAxisSize.min,
        children: [
          if (state.rows.isEmpty) ...[
            EmptyChatState(
              message: l10n.feedCommentsLoadFailed,
              showImage: false,
            ),
            if (!widget.postFailed) const SizedBox(height: 24),
          ],
          if (!widget.postFailed)
            RetryPillButton(label: l10n.feedRetry, onPressed: widget.onRequest),
        ],
      );
    } else if (!state.loaded) {
      content = const SizedBox.shrink(key: ValueKey('pending_head'));
    } else if (state.hasMore) {
      content = TextButton(
        key: const ValueKey('more'),
        onPressed: widget.onRequest,
        child: Text(l10n.feedLoadMore),
      );
    } else if (state.rows.isEmpty) {
      content = EmptyChatState(
        key: const ValueKey('empty'),
        message: l10n.feedNoComments,
        showImage: false,
      );
    } else {
      content = const SizedBox.shrink(key: ValueKey('finished'));
    }
    return ExcludeSemantics(
      excluding: widget.refreshing,
      child: IgnorePointer(
        ignoring: widget.refreshing,
        child: AnimatedStatusSwitcher(
          alignment: Alignment.topCenter,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          scaleTransition: false,
          child: content,
        ),
      ),
    );
  }
}

class _CommentRefreshScope extends InheritedWidget {
  const _CommentRefreshScope({required this.refreshing, required super.child});

  final bool refreshing;

  @override
  bool updateShouldNotify(_CommentRefreshScope oldWidget) =>
      refreshing != oldWidget.refreshing;
}

class _CommentProgress extends StatelessWidget {
  const _CommentProgress({super.key});

  @override
  Widget build(BuildContext context) {
    if (context
            .dependOnInheritedWidgetOfExactType<_CommentRefreshScope>()
            ?.refreshing ==
        true) {
      return const SizedBox.square(dimension: 22);
    }
    return const PullRefreshIndicator(
      opacity: 1,
      progress: 1,
      spinning: true,
      size: 22,
      strokeWidth: 2.5,
    );
  }
}

class _CommentRow extends StatefulWidget {
  const _CommentRow({
    required this.comment,
    required this.comments,
    required this.timeline,
    required this.onReply,
    required this.ownProfile,
    required this.before,
    required this.after,
    required this.compactCount,
    required this.fullCount,
  });

  final FeedComment comment;
  final FeedCommentsCubit comments;
  final FeedCubit timeline;
  final ValueChanged<FeedComment> onReply;
  final UserProfile? ownProfile;
  final bool before, after;
  final NumberFormat compactCount;
  final NumberFormat fullCount;
  static const avatarSize = 36.0;
  static const avatarGap = 10.0;
  static const contentInset =
      PrimaryHeaderGeometry.horizontalPadding + avatarSize + avatarGap;

  @override
  State<_CommentRow> createState() => _CommentRowState();
}

class _CommentRowState extends State<_CommentRow> {
  bool _flying = false;
  bool _menuOpen = false;
  TapGestureRecognizer? _mentionTap;

  Future<void> _openMention() async {
    final item = widget.comment;
    final target = item.replyTo;
    final actions = widget.comments.actions;
    final id = target?.userId;
    if (target == null ||
        id == null ||
        id == actions.account.userId ||
        !_current(item, includePending: true) ||
        actions.commentHidden(target.id) ||
        actions.state.blocked.contains(id) ||
        ModalRoute.isCurrentOf(context) == false ||
        !actions.beginProfile()) {
      return;
    }
    try {
      await openViewedProfile(context, userId: id, waitForClose: true);
    } finally {
      actions.endProfile();
    }
  }

  @override
  void dispose() {
    _mentionTap?.dispose();
    super.dispose();
  }

  bool _current(FeedComment item, {bool includePending = false}) =>
      mounted &&
      widget.comment.id == item.id &&
      widget.timeline.isCurrentAccount() &&
      (widget.comments.available(item) ||
          includePending && widget.comments.pendingEntry(item) != null);

  Future<void> _openProfile() async {
    final item = widget.comment;
    final id = item.authorId;
    final actions = widget.comments.actions;
    if (id == null ||
        id == actions.account.userId ||
        !_current(item) ||
        ModalRoute.isCurrentOf(context) == false ||
        !actions.beginProfile()) {
      return;
    }
    setState(() => _flying = true);
    try {
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted ||
          !_current(item) ||
          ModalRoute.isCurrentOf(context) == false) {
        return;
      }
      await openViewedProfile(context, userId: id, waitForClose: true);
      await WidgetsBinding.instance.endOfFrame;
    } finally {
      actions.endProfile();
      if (mounted) setState(() => _flying = false);
    }
  }

  Future<void> _perform(Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (mounted && widget.timeline.isCurrentAccount()) {
        showAppSnackBar(
          context,
          message: context.l10n.feedActionFailed,
          type: SnackBarType.error,
        );
      }
    }
  }

  Future<void> _showMenu() async {
    final item = widget.comment;
    if (_menuOpen || !_current(item)) return;
    _menuOpen = true;
    try {
      final l10n = context.l10n;
      final own = item.authorId == widget.comments.actions.account.userId;
      final selected = await showProfileActionSheet<bool>(
        context,
        builder: (context) => ProfileActionSheetContent(
          children: [
            ListTile(
              leading: Icon(
                own ? Icons.delete_outline_rounded : Icons.flag_rounded,
              ),
              title: Text(own ? l10n.feedCommentDelete : l10n.feedReport),
              onTap: () => Navigator.pop(context, true),
            ),
          ],
        ),
      );
      if (!mounted || selected != true || !_current(item)) return;
      if (own) {
        final confirmed = await showConfirmationDialog(
          context,
          title: l10n.feedCommentDeleteTitle,
          content: l10n.feedCommentConfirmDelete,
          confirmLabel: l10n.feedCommentDelete,
          cancelLabel: l10n.cancel.toLowerCase(),
        );
        if (confirmed == true && _current(item)) {
          await _perform(() => widget.comments.delete(item));
        }
        return;
      }
      final reason = await showFeedReportReason(
        context,
        () => _current(item),
        comment: true,
      );
      if (reason != null && _current(item)) {
        await _perform(() => widget.comments.report(item, reason));
      }
    } finally {
      _menuOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.comment;
    final comments = widget.comments;
    final padding = MediaQuery.paddingOf(context);
    final colors = context.colorScheme;
    final l10n = context.l10n;
    final available = comments.available(item);
    final pending = comments.pendingEntry(item);
    final showContent = available || pending != null;
    final date = item.createdAt;
    final ownProfile = showContent ? widget.ownProfile : null;
    final ownPhoto = ownProfile?.primaryPhoto;
    final ownBytes = ownPhoto?.bytes;
    final author =
        ownProfile?.displayName ?? item.authorName ?? l10n.feedUnknownAuthor;
    final actions = comments.actions;
    final canOpen = available && item.authorId != actions.account.userId;
    final hasMenu = available && (canOpen || item.commentVersion > 0);
    final canAct = available && comments.canMutate && !comments.busy(item);
    final target = item.replyTo;
    final mention =
        showContent &&
            target != null &&
            !actions.commentHidden(target.id) &&
            !actions.state.blocked.contains(target.userId)
        ? target
        : null;
    final mentionOpensProfile =
        mention?.userId != null && mention!.userId != actions.account.userId;
    const avatar = _CommentRow.avatarSize;
    const gutter = PrimaryHeaderGeometry.horizontalPadding;
    const actionInset =
        (FeedActionButton.buttonHeight - FeedActionButton.iconSize) / 2;
    return Padding(
      padding: EdgeInsets.only(
        left: padding.left + gutter,
        right: padding.right + gutter,
      ),
      child: Stack(
        children: [
          if (widget.before || widget.after)
            PositionedDirectional(
              start: avatar / 2 - 1,
              width: 2,
              top: widget.before ? 0 : 24,
              bottom: widget.after ? 0 : null,
              height: widget.after ? null : 24,
              child: ColoredBox(color: colors.outline.withValues(alpha: .4)),
            ),
          Padding(
            padding: EdgeInsets.only(
              top: FeedDivider.spacing,
              bottom: showContent
                  ? FeedDivider.spacing - actionInset
                  : FeedDivider.spacing,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FeedAuthorAvatar(
                  authorId: showContent ? item.authorId : null,
                  avatarUrl: ownProfile == null
                      ? (available ? item.avatarUrl : null)
                      : ownPhoto?.avatarUrl,
                  avatarPath: ownProfile == null
                      ? (available ? item.avatarPath : null)
                      : ownPhoto?.storagePath,
                  avatarRevision: ownProfile == null
                      ? (available ? item.avatarRevision : null)
                      : ownPhoto?.updatedAt?.toIso8601String(),
                  avatarImage: ownBytes == null
                      ? null
                      : ResizeImage.resizeIfNeeded(
                          (avatar * MediaQuery.devicePixelRatioOf(context))
                              .ceil(),
                          null,
                          MemoryImage(ownBytes),
                        ),
                  timeline: widget.timeline,
                  size: avatar,
                  heroEnabled: _flying && available,
                  onOpenProfile: canOpen ? _openProfile : null,
                ),
                const SizedBox(width: _CommentRow.avatarGap),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (showContent)
                        Stack(
                          alignment: AlignmentDirectional.topStart,
                          children: [
                            if (hasMenu) const SizedBox(height: 28),
                            Padding(
                              padding: EdgeInsetsDirectional.only(
                                end: hasMenu ? 36 : 0,
                              ),
                              child: LayoutBuilder(
                                builder: (context, constraints) => Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.baseline,
                                  textBaseline: TextBaseline.alphabetic,
                                  children: [
                                    Flexible(
                                      child: GestureDetector(
                                        onTap: canOpen ? _openProfile : null,
                                        child: Text(
                                          author,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: AppTextStyles.chatName
                                              .copyWith(
                                                fontSize: 16,
                                                color: colors.onSurface,
                                              ),
                                        ),
                                      ),
                                    ),
                                    if (date != null) ...[
                                      const SizedBox(width: 6),
                                      FeedTimestamp(
                                        timestamp: feedRelativeTime(
                                          context,
                                          date,
                                        ),
                                        maxWidth: constraints.maxWidth * .55,
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                            if (hasMenu)
                              PositionedDirectional(
                                top: 0,
                                end: 0,
                                child: IconButton(
                                  tooltip: l10n.feedCommentMenu,
                                  iconSize: 20,
                                  alignment: AlignmentDirectional.topEnd,
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints.tightFor(
                                    width: 36,
                                    height: 28,
                                  ),
                                  style: const ButtonStyle(
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                  onPressed: canAct ? _showMenu : null,
                                  icon: Icon(
                                    Icons.more_vert,
                                    color: colors.outline,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      Text.rich(
                        TextSpan(
                          children: [
                            if (mention != null)
                              TextSpan(
                                text: '@${mention.username}',
                                recognizer: mentionOpensProfile
                                    ? (_mentionTap ??= TapGestureRecognizer()
                                        ..onTap = _openMention)
                                    : null,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: mentionOpensProfile
                                      ? colors.primary
                                      : null,
                                ),
                              ),
                            TextSpan(
                              text: showContent
                                  ? '${mention == null ? '' : ' '}${item.text!}'
                                  : item.deleted
                                  ? l10n.feedCommentDeleted
                                  : l10n.feedCommentUnavailable,
                            ),
                          ],
                        ),
                        style: context.textTheme.bodyMedium?.copyWith(
                          color: showContent
                              ? colors.onSurface
                              : colors.outline,
                        ),
                      ),
                      if (pending != null)
                        ConstrainedBox(
                          constraints: const BoxConstraints(
                            minHeight: FeedActionButton.buttonHeight,
                          ),
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            heightFactor: 1,
                            child: FeedCommentDeliveryStatus(
                              entry: pending,
                              actions: actions,
                            ),
                          ),
                        ),
                      if (available)
                        Row(
                          children: [
                            Expanded(
                              child: Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: TextButton(
                                  style:
                                      FeedActionButton.style(
                                        AlignmentDirectional.centerStart,
                                      ).copyWith(
                                        foregroundColor: WidgetStatePropertyAll(
                                          colors.outline,
                                        ),
                                        textStyle: WidgetStatePropertyAll(
                                          AppTextStyles.metadata.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                  onPressed: () => widget.onReply(item),
                                  child: Text(l10n.feedReplyComment),
                                ),
                              ),
                            ),
                            Expanded(
                              child: Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child:
                                    BlocSelector<
                                      FeedActionsCubit,
                                      FeedActionsState,
                                      (FeedReaction, bool)
                                    >(
                                      bloc: actions,
                                      selector: (_) => (
                                        actions.displayCommentReactionFor(item),
                                        comments.canMutate &&
                                            !comments.busy(item),
                                      ),
                                      builder: (context, value) {
                                        final (reaction, enabled) = value;
                                        return FeedActionButton(
                                          icon: reaction.liked
                                              ? Icons.favorite
                                              : Icons.favorite_border,
                                          label: reaction.liked
                                              ? l10n.feedUnlike
                                              : l10n.feedLike,
                                          count: reaction.likes,
                                          active: reaction.liked,
                                          alignment:
                                              AlignmentDirectional.centerEnd,
                                          compact: widget.compactCount,
                                          complete: widget.fullCount,
                                          animateCount: true,
                                          onLike: enabled
                                              ? (accepted) => unawaited(
                                                  _perform(
                                                    () => comments.toggleLike(
                                                      item,
                                                      onAccepted: accepted,
                                                    ),
                                                  ),
                                                )
                                              : null,
                                        );
                                      },
                                    ),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
