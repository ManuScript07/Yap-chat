import 'dart:async';
import 'dart:math' as math;

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart'
    show RenderAbstractViewport, RenderBox, ScrollDirection;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:yap_chat/core/core.dart';
import 'package:yap_chat/features/chat/widgets/widgets.dart' show SizeReporter;
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/repositories/feed/feed.dart';
import 'package:yap_chat/router/router.gr.dart';
import 'package:yap_chat/ui/ui.dart';

import 'feed_action_button.dart';
import 'feed_post_card.dart';
import 'feed_screen_header.dart';
import 'feed_attention_region.dart';
import 'feed_comments_sliver.dart';
import 'feed_comment_delivery_status.dart';

Future<void> openFeedPost(
  BuildContext context,
  FeedCubit timeline,
  String id, {
  bool fromDetail = false,
  FeedPost? initial,
  bool withFeedback = false,
}) async {
  final actions = timeline.actions;
  final router = StackRouterScope.of(context)?.controller.root
      .innerRouterOf<StackRouter>(AuthGateRoute.name);
  if (actions == null ||
      !actions.active ||
      router == null ||
      router.current.name == FeedPostDetailsRoute.name &&
          router.current.argsAs<FeedPostDetailsRouteArgs>().id == id ||
      ModalRoute.of(context)?.isCurrent == false) {
    return;
  }
  if (!fromDetail && !actions.beginDetail()) return;
  try {
    if (withFeedback) FeedActionButton.feedback();
    final preview =
        initial != null && initial.id == id && actions.canShow(initial)
        ? FeedPostDetailsPreview(initial, timeline.account)
        : null;
    await router.push<void>(FeedPostDetailsRoute(id: id, preview: preview));
  } finally {
    if (!fromDetail) actions.endDetail();
  }
}

@immutable
class FeedPostDetailsPreview {
  const FeedPostDetailsPreview(this.post, this.account);
  final FeedPost post;
  final AccountSessionSnapshot account;
}

@RoutePage()
class FeedPostDetailsPage extends StatefulWidget {
  const FeedPostDetailsPage({
    super.key,
    @PathParam('id') required this.id,
    this.preview,
    this.commentId,
  });

  final String id;
  final FeedPostDetailsPreview? preview;
  final String? commentId;

  @override
  State<FeedPostDetailsPage> createState() => _FeedPostDetailsPageState();
}

class _FeedPostDetailsPageState extends State<FeedPostDetailsPage> {
  FeedCubit? _timeline;
  late final AccountSessionController? _accounts;
  FeedPostDetailsCubit? _details;
  StreamSubscription<FeedPostDelivery>? _publicationChanges;
  final _publication = GlobalKey<_PublicationState>();

  Future<void> _refresh() => _details!.load(
    visibleThreads: _publication.currentState?.visibleThreads() ?? const {},
  );

  @override
  void initState() {
    super.initState();
    _accounts = context.read<AccountSessionController?>();
    final accounts = _accounts;
    final repository = context.read<IFeedRepository?>();
    final scope = context.read<FeedAccountScope?>();
    if (accounts == null ||
        accounts.userId == null ||
        repository == null ||
        scope == null ||
        !FeedPostLink.isValidId(widget.id)) {
      return;
    }
    final account = accounts.capture();
    final actions = scope.actionsFor(account);
    if (actions == null) return;
    _timeline = FeedCubit(
      tab: FeedTab.forYou,
      repository: repository,
      isCurrentAccount: () => accounts.isCurrent(account),
      account: account,
      actions: actions,
    );
    final preview = widget.preview;
    final initial =
        preview != null &&
            accounts.isCurrent(preview.account) &&
            preview.post.id == widget.id &&
            actions.canShow(preview.post)
        ? preview.post
        : null;
    final details = _details = FeedPostDetailsCubit(
      widget.id,
      actions,
      initial,
      commentId: switch (widget.commentId) {
        final String id when FeedPostLink.isValidId(id) => id,
        _ => null,
      },
      publicationRepository: repository is IFeedPublicationRepository
          ? repository as IFeedPublicationRepository
          : null,
      networkAvailability: context
          .read<AppConnectionStatus?>()
          ?.networkAvailability,
    );
    _publicationChanges = context.read<FeedPostPublisher?>()?.deliveries.listen(
      (event) {
        if (accounts.isCurrent(account) &&
            event.submission.isEditable &&
            event.post != null) {
          details.applyEditedPost(event.post!);
        }
      },
    );
    unawaited(details.load());
  }

  @override
  Widget build(BuildContext context) {
    final accounts = _accounts;
    final top = FeedScreenHeader.extentOf(context);
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: Stack(
        fit: StackFit.expand,
        children: [
          accounts == null
              ? _unavailable(context)
              : ValueListenableBuilder(
                  valueListenable: accounts.generationChanges,
                  builder: (context, _, _) => _body(context, top),
                ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: FeedScreenHeader(
              title: context.l10n.feedPublication,
              onBack: () => Navigator.of(context).maybePop(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _unavailable(BuildContext context) => EmptyChatState(
    message: context.l10n.feedPostUnavailable,
    showImage: false,
  );

  Widget _body(BuildContext context, double top) {
    final timeline = _timeline;
    final actions = timeline?.actions;
    if (timeline == null || actions == null || !actions.active) {
      return _unavailable(context);
    }
    final details = _details!;
    return BlocBuilder<FeedActionsCubit, FeedActionsState>(
      bloc: actions,
      buildWhen: (previous, current) =>
          previous.blocked != current.blocked ||
          previous.accessVersion != current.accessVersion ||
          previous.hidden.length != current.hidden.length,
      builder: (context, _) =>
          BlocBuilder<FeedPostDetailsCubit, FeedPostDetailsState>(
            bloc: details,
            builder: (context, state) => ValueListenableBuilder(
              valueListenable: details.refreshProgress,
              builder: (context, refreshing, _) {
                Widget body;
                final post = state.post;
                if (post != null && actions.canShow(post)) {
                  body = _Publication(
                    key: _publication,
                    post: post,
                    timeline: timeline,
                    actions: actions,
                    comments: details.comments,
                    confirmed: state.confirmed,
                    failed: state.failed,
                    onRetry: _refresh,
                    refreshing: refreshing,
                    headerHeight: top,
                  );
                } else if (state.loading || state.failed) {
                  final safe = MediaQuery.paddingOf(context);
                  body = CustomScrollView(
                    physics: PullRefresh.physics,
                    slivers: [
                      SliverToBoxAdapter(child: SizedBox(height: top)),
                      const SliverPullRefreshGap(),
                      if (state.failed)
                        SliverFillRemaining(
                          hasScrollBody: false,
                          child: Center(
                            child: _PublicationRetry(
                              refreshing: refreshing,
                              onPressed: _refresh,
                            ),
                          ),
                        )
                      else
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            safe.left + PrimaryHeaderGeometry.horizontalPadding,
                            PrimaryHeaderGeometry.horizontalPadding,
                            safe.right +
                                PrimaryHeaderGeometry.horizontalPadding,
                            0,
                          ),
                          sliver: const SliverToBoxAdapter(
                            child: _PublicationPlaceholder(),
                          ),
                        ),
                    ],
                  );
                } else {
                  final outbox = actions.outbox;
                  return outbox == null
                      ? _unavailable(context)
                      : _UnavailablePublication(
                          postId: widget.id,
                          actions: actions,
                          headerHeight: top,
                          outbox: outbox,
                        );
                }
                return PullRefresh(
                  indicatorTop: top,
                  onRefresh: _refresh,
                  refreshing: refreshing,
                  useSliverInset: true,
                  showExternalProgress: true,
                  reserveExternalSpace: true,
                  child: body,
                );
              },
            ),
          ),
    );
  }

  @override
  void dispose() {
    unawaited(_publicationChanges?.cancel());
    unawaited(_timeline?.close());
    unawaited(_details?.close());
    super.dispose();
  }
}

class _UnavailablePublication extends StatefulWidget {
  const _UnavailablePublication({
    required this.postId,
    required this.actions,
    required this.headerHeight,
    required this.outbox,
  });

  final String postId;
  final FeedActionsCubit actions;
  final double headerHeight;
  final FeedCommentOutbox outbox;

  @override
  State<_UnavailablePublication> createState() =>
      _UnavailablePublicationState();
}

class _UnavailablePublicationState extends State<_UnavailablePublication> {
  late final _entries = widget.outbox.watch(
    widget.actions.account,
    widget.postId,
  );

  @override
  Widget build(BuildContext context) => StreamBuilder(
    stream: _entries,
    builder: (context, snapshot) {
      final failed = [
        if (widget.actions.active)
          for (final entry in snapshot.data ?? const <FeedCommentOutboxEntry>[])
            if (entry.failure != null) entry,
      ];
      final message = context.l10n.feedPostUnavailable;
      if (failed.isEmpty) {
        return EmptyChatState(message: message, showImage: false);
      }
      final safe = MediaQuery.paddingOf(context);
      const gutter = PrimaryHeaderGeometry.horizontalPadding;
      return ListView(
        padding: EdgeInsets.fromLTRB(
          safe.left + gutter,
          widget.headerHeight + gutter,
          safe.right + gutter,
          safe.bottom + gutter,
        ),
        children: [
          Text(message, style: context.textTheme.titleMedium),
          for (final entry in failed)
            Padding(
              key: ValueKey(entry.id),
              padding: const EdgeInsets.only(top: 12),
              child: FeedCommentDeliveryStatus(
                entry: entry,
                actions: widget.actions,
                showText: true,
              ),
            ),
        ],
      );
    },
  );
}

class _Publication extends StatefulWidget {
  const _Publication({
    super.key,
    required this.post,
    required this.timeline,
    required this.actions,
    required this.confirmed,
    required this.failed,
    required this.onRetry,
    required this.headerHeight,
    required this.comments,
    required this.refreshing,
  });

  final FeedPost post;
  final FeedCubit timeline;
  final FeedActionsCubit actions;
  final bool confirmed;
  final bool failed;
  final bool refreshing;
  final FeedCommentsCubit? comments;
  final VoidCallback onRetry;
  final double headerHeight;

  @override
  State<_Publication> createState() => _PublicationState();
}

class _PublicationState extends State<_Publication> {
  final _controller = ScrollController();
  final _focus = FocusNode();
  final _composerHeight = ValueNotifier<double?>(null);
  final _commentList = GlobalKey<FeedCommentsSliverState>();
  final _highlight = ValueNotifier<String?>(null);
  Timer? _highlightTimer;
  String? _presentedFocus;
  FeedCommentFocusStatus? _reportedFocusFailure;
  bool _focusCheckScheduled = false;
  bool _seekingFocus = false;
  StreamSubscription<({String postId, String id})>? _commentDeletions;
  StreamSubscription<FeedCommentDelivery>? _commentDeliveries;
  FeedCommentsCubit? get _comments => widget.comments;
  String? _submitError;
  FeedComment? _replyTo;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_maybeLoadMore);
    _comments?.visibleAnchors = _visibleAnchors;
    _listenForCommentChanges();
    _scheduleCommentFocus();
  }

  @override
  void didUpdateWidget(covariant _Publication oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.comments != _comments) {
      oldWidget.comments?.visibleAnchors = null;
      _comments?.visibleAnchors = _visibleAnchors;
      _scheduleCommentFocus();
    }
    if (oldWidget.actions != widget.actions) _listenForCommentChanges();
    if (oldWidget.refreshing && !widget.refreshing) _scheduleCommentFocus();
  }

  void _listenForCommentChanges() {
    unawaited(_commentDeletions?.cancel());
    unawaited(_commentDeliveries?.cancel());
    _commentDeletions = widget.actions.commentDeletions.listen((deletion) {
      if (deletion.postId == widget.post.id && _replyTo?.id == deletion.id) {
        setState(() => _replyTo = null);
      }
    });
    final actions = widget.actions;
    _commentDeliveries = actions.outbox?.deliveries.listen((delivery) {
      if (!mounted ||
          widget.actions != actions ||
          delivery.receipt?.comment.available != true ||
          delivery.postId != widget.post.id ||
          delivery.account.userId != actions.account.userId ||
          delivery.account.generation != actions.account.generation ||
          !actions.canShow(widget.post) ||
          ModalRoute.isCurrentOf(context) == false) {
        return;
      }
      showAppSnackBar(
        context,
        message: context.l10n.feedCommentPublished,
        type: SnackBarType.success,
      );
    });
  }

  Map<String?, String> _visibleAnchors() => mounted
      ? _commentList.currentState?.visibleAnchors() ?? const {}
      : const {};

  Rect _commentBounds() {
    final media = MediaQuery.of(context);
    final bottom =
        media.size.height -
        math.max(media.viewInsets.bottom, media.viewPadding.bottom) -
        (_composerHeight.value ?? 0);
    return Rect.fromLTRB(0, widget.headerHeight, media.size.width, bottom);
  }

  Rect? _readingViewport() =>
      ModalRoute.isCurrentOf(context) == false ||
          !_controller.hasClients ||
          _controller.position.pixels <=
              _controller.position.minScrollExtent + 1
      ? null
      : _commentBounds();

  Set<String> visibleThreads() {
    final bounds = _commentBounds();
    return _commentList.currentState?.visibleThreads(
          top: bounds.top,
          bottom: bounds.bottom,
        ) ??
        const {};
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == false) _focus.unfocus();
    _scheduleCommentFocus();
  }

  void _scheduleCommentFocus() {
    final status = _comments?.state.focusStatus;
    if (_focusCheckScheduled ||
        status == null ||
        status == FeedCommentFocusStatus.idle ||
        status == FeedCommentFocusStatus.loading) {
      return;
    }
    _focusCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusCheckScheduled = false;
      if (mounted) _applyCommentFocus();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _applyCommentFocus() {
    final comments = _comments;
    if (comments == null || ModalRoute.isCurrentOf(context) == false) return;
    final state = comments.state;
    final status = state.focusStatus;
    if (status == FeedCommentFocusStatus.unavailable ||
        status == FeedCommentFocusStatus.failed) {
      if (_reportedFocusFailure == status) return;
      final retry = status == FeedCommentFocusStatus.failed;
      if (retry && (comments.headRequestInProgress || widget.refreshing)) {
        return;
      }
      _reportedFocusFailure = status;
      if (retry &&
          (widget.failed || state.failed && comments.retryNeedsPublication)) {
        return;
      }
      final l10n = context.l10n;
      showAppSnackBar(
        context,
        message: retry
            ? l10n.feedCommentOpenFailed
            : l10n.feedCommentUnavailable,
        type: SnackBarType.error,
        actionLabel: retry ? l10n.feedRetry : null,
        onActionPressed: retry
            ? () {
                _reportedFocusFailure = null;
                if (comments.canMutate) {
                  unawaited(comments.resolveFocus());
                } else {
                  widget.onRetry();
                }
              }
            : null,
      );
      return;
    }
    final id = state.focusedId;
    if (id != null && id != _presentedFocus && !_seekingFocus) {
      unawaited(_showFocusedComment(comments, id));
    }
  }

  double _commentRevealOffset(RenderBox box, {double below = 0}) {
    final position = _controller.position;
    final offset =
        RenderAbstractViewport.of(box).getOffsetToReveal(box, 0).offset -
        widget.headerHeight -
        8 +
        below;
    return offset.clamp(position.minScrollExtent, position.maxScrollExtent);
  }

  Future<void> _showFocusedComment(
    FeedCommentsCubit comments,
    String id,
  ) async {
    bool current() =>
        mounted &&
        _comments == comments &&
        comments.state.focusedId == id &&
        ModalRoute.isCurrentOf(context) != false &&
        _controller.hasClients;
    final list = _commentList.currentState;
    if (list == null || !current()) return;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    _seekingFocus = true;
    try {
      var row = list.renderedComment(id);
      final start = list.renderedStart;
      if (row == null && start != null) {
        _controller.jumpTo(_commentRevealOffset(start));
        await WidgetsBinding.instance.endOfFrame;
        if (!current()) return;
        row = list.renderedComment(id);
      }
      if (row == null && comments.state.rows.isNotEmpty) {
        final root = list.renderedComment(comments.state.rows.first.id);
        if (root != null) {
          _controller.jumpTo(
            _commentRevealOffset(root, below: root.size.height),
          );
          await WidgetsBinding.instance.endOfFrame;
          if (!current()) return;
          row = list.renderedComment(id);
        }
      }
      if (row == null) return;
      final offset = _commentRevealOffset(row);
      if ((_controller.offset - offset).abs() > 1) {
        if (reduceMotion) {
          _controller.jumpTo(offset);
        } else {
          await _controller.animateTo(
            offset,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
          );
        }
        await WidgetsBinding.instance.endOfFrame;
        if (!current()) return;
      }
      final shown = list.renderedComment(id);
      if (shown == null) return;
      final bounds = _commentBounds();
      final top = shown.localToGlobal(Offset.zero).dy;
      if (top >= bounds.bottom || top + shown.size.height <= bounds.top) return;
      _presentedFocus = id;
      _highlight.value = id;
      _highlightTimer?.cancel();
      _highlightTimer = Timer(const Duration(seconds: 2), () {
        _highlight.value = null;
      });
    } finally {
      _seekingFocus = false;
    }
  }

  final _commentFeedbackClock = Stopwatch()..start();
  Duration _nextCommentFeedback = Duration.zero;

  void _showKeyboard({bool withFeedback = false}) {
    if (ModalRoute.of(context)?.isCurrent == false) return;
    if (withFeedback &&
        MediaQuery.viewInsetsOf(context).bottom == 0 &&
        _commentFeedbackClock.elapsed >= _nextCommentFeedback) {
      _nextCommentFeedback =
          _commentFeedbackClock.elapsed + const Duration(milliseconds: 350);
      FeedActionButton.feedback();
    }
    final editor = _focus.context?.findAncestorStateOfType<EditableTextState>();
    if (editor == null) {
      _focus.requestFocus();
    } else {
      editor.requestKeyboard();
    }
  }

  void _maybeLoadMore() {
    final comments = _comments;
    if (comments?.hasPinnedReplies == true) {
      _commentList.currentState?.loadVisibleOutboxContext();
    }
    if (_seekingFocus ||
        comments == null ||
        !widget.confirmed ||
        widget.refreshing ||
        !_controller.hasClients ||
        comments.state.failed) {
      return;
    }
    final position = _controller.position;
    if (position.userScrollDirection != ScrollDirection.reverse ||
        position.outOfRange ||
        position.extentAfter > 350) {
      return;
    }
    unawaited(comments.next());
  }

  Future<bool> _submit(String text) async {
    final comments = _comments;
    if (comments == null || !comments.canSubmit) {
      return false;
    }
    if (text.runes.length > FeedCommentOutbox.maximumLength) {
      setState(() => _submitError = context.l10n.feedCommentTooLong);
      return false;
    }
    final target = _replyTo;
    if (target != null && !comments.available(target)) {
      setState(() {
        _replyTo = null;
        _submitError = context.l10n.feedCommentUnavailable;
      });
      return false;
    }
    if (_submitError != null) setState(() => _submitError = null);
    try {
      final accepted = await comments.submit(text, replyTo: target);
      if (accepted && target != null && mounted && _replyTo?.id == target.id) {
        setState(() => _replyTo = null);
      }
      return accepted;
    } catch (error) {
      if (mounted && widget.actions.canShow(widget.post)) {
        setState(
          () => _submitError = error is FeedCommentOutboxFull
              ? context.l10n.feedCommentQueueFull
              : context.l10n.feedActionFailed,
        );
      }
      return false;
    }
  }

  void _reply(FeedComment comment) {
    if (_comments?.available(comment) != true) return;
    setState(() => _replyTo = comment);
    _showKeyboard();
  }

  @override
  Widget build(BuildContext context) {
    void open(String id, {bool comments = false}) {
      unawaited(
        openFeedPost(
          context,
          widget.timeline,
          id,
          fromDetail: true,
          initial: widget.post.original,
          withFeedback: comments,
        ),
      );
    }

    final card = FeedPostCard(
      post: widget.post,
      timeline: widget.timeline,
      visible: true,
      details: true,
      onComments: _comments == null
          ? null
          : () => _showKeyboard(withFeedback: true),
      onOpenPost: open,
      onOpenComments: (id) => open(id, comments: true),
    );
    final comments = _comments;
    final media = MediaQuery.of(context);
    final composerInsets = EdgeInsets.only(
      left: media.viewPadding.left + MessageInputBar.horizontalGutter,
      right: media.viewPadding.right + MessageInputBar.horizontalGutter,
    );
    final keyboard = math.max(
      0.0,
      media.viewInsets.bottom - media.viewPadding.bottom,
    );
    final view = BlocListener<FeedActionsCubit, FeedActionsState>(
      bloc: widget.actions,
      listenWhen: (previous, current) => previous.blocked != current.blocked,
      listener: (_, _) {
        comments?.invalidateAccess();
        final target = _replyTo;
        if (target != null && comments?.available(target) != true) {
          setState(() => _replyTo = null);
        }
      },
      child: FeedAttentionRegion(
        actions: widget.actions,
        visible: true,
        visibleBounds: (_) => _commentBounds(),
        child: Stack(
          fit: StackFit.expand,
          children: [
            CustomScrollView(
              controller: _controller,
              physics: PullRefresh.physics,
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              slivers: [
                SliverToBoxAdapter(
                  child: SizedBox(height: widget.headerHeight),
                ),
                const SliverPullRefreshGap(preserveOffscreenPosition: true),
                SliverToBoxAdapter(
                  child: FeedAttentionCard(
                    post: widget.post,
                    opened: true,
                    child: card,
                  ),
                ),
                if (widget.failed)
                  SliverToBoxAdapter(
                    child: _PublicationRetry(
                      refreshing: widget.refreshing,
                      onPressed: widget.onRetry,
                    ),
                  ),
                if (comments != null)
                  FeedCommentsSliver(
                    key: _commentList,
                    comments: comments,
                    timeline: widget.timeline,
                    onReply: _reply,
                    onRetryPublication: widget.onRetry,
                    refreshing: widget.refreshing,
                    postFailed: widget.failed,
                    viewport: _readingViewport,
                    commentBounds: _commentBounds,
                    highlight: _highlight,
                  ),
                if (comments != null)
                  ValueListenableBuilder(
                    valueListenable: _composerHeight,
                    builder: (_, height, _) => SliverToBoxAdapter(
                      child: SizedBox(
                        height:
                            (height ?? 70 + media.viewPadding.bottom) +
                            keyboard +
                            12,
                      ),
                    ),
                  )
                else
                  SliverToBoxAdapter(
                    child: SizedBox(height: media.viewPadding.bottom),
                  ),
              ],
            ),
            if (comments != null)
              Positioned(
                left: 0,
                right: 0,
                bottom: keyboard,
                child: MediaQuery(
                  data: media.copyWith(viewInsets: EdgeInsets.zero),
                  child: SizeReporter(
                    onSizeChanged: (size) {
                      if (mounted) _composerHeight.value = size.height;
                    },
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ComposerReplyTransition(
                          fadeOutInPlace: true,
                          child: switch (_replyTo) {
                            final target? => Padding(
                              key: const ValueKey('feed_reply_preview'),
                              padding: composerInsets,
                              child: ChatGlassSurface(
                                borderRadius: 16,
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Padding(
                                        padding:
                                            const EdgeInsetsDirectional.only(
                                              start: 12,
                                            ),
                                        child: Text(
                                          context.l10n.feedReplyingTo(
                                            target.authorName ??
                                                context.l10n.feedUnknownAuthor,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: context.l10n.cancel
                                          .toLowerCase(),
                                      icon: const Icon(Icons.close),
                                      onPressed: () =>
                                          setState(() => _replyTo = null),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            null => null,
                          },
                        ),
                        if (_submitError case final error?)
                          Semantics(
                            liveRegion: true,
                            child: Padding(
                              padding: composerInsets,
                              child: Text(
                                error,
                                style: context.textTheme.bodySmall?.copyWith(
                                  color: context.colorScheme.error,
                                ),
                              ),
                            ),
                          ),
                        MessageInputBar(
                          onSend: (_) {},
                          onSubmit: _submit,
                          onDraftAccepted: _focus.unfocus,
                          focusNode: _focus,
                          showAttachmentButton: false,
                          hintText: context.l10n.feedWriteComment,
                          sendTooltip: context.l10n.feedSendComment,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    return comments == null
        ? view
        : BlocListener<FeedCommentsCubit, FeedCommentsState>(
            bloc: comments,
            listenWhen: (previous, current) =>
                previous.focusStatus != current.focusStatus ||
                previous.focusedId != current.focusedId ||
                current.focusStatus == FeedCommentFocusStatus.failed &&
                    _reportedFocusFailure != FeedCommentFocusStatus.failed,
            listener: (_, state) {
              if (state.focusedId == null) {
                _highlightTimer?.cancel();
                _highlight.value = null;
              }
              if (state.focusStatus == FeedCommentFocusStatus.loading) {
                _reportedFocusFailure = null;
              }
              _scheduleCommentFocus();
            },
            child: view,
          );
  }

  @override
  void dispose() {
    unawaited(_commentDeletions?.cancel());
    unawaited(_commentDeliveries?.cancel());
    _comments?.visibleAnchors = null;
    _highlightTimer?.cancel();
    _highlight.dispose();
    _controller.dispose();
    _focus.dispose();
    _composerHeight.dispose();
    super.dispose();
  }
}

class _PublicationRetry extends StatelessWidget {
  const _PublicationRetry({required this.refreshing, required this.onPressed});

  final bool refreshing;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 12),
    child: Center(
      heightFactor: 1,
      child: ExcludeSemantics(
        excluding: refreshing,
        child: IgnorePointer(
          ignoring: refreshing,
          child: AnimatedOpacity(
            opacity: refreshing ? 0 : 1,
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            child: RetryPillButton(
              label: context.l10n.feedRetry,
              onPressed: onPressed,
            ),
          ),
        ),
      ),
    ),
  );
}

class _PublicationPlaceholder extends StatelessWidget {
  const _PublicationPlaceholder();

  @override
  Widget build(BuildContext context) {
    final color = context.colorScheme.onSurface.withValues(alpha: .10);
    Widget shape(double width, double height, double radius) => Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
    return ExcludeSemantics(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              shape(40, 40, 16),
              const SizedBox(width: 10),
              shape(110, 16, 6),
            ],
          ),
          const SizedBox(height: 20),
          shape(double.infinity, 16, 6),
          const SizedBox(height: 8),
          shape(156, 16, 6),
        ],
      ),
    );
  }
}
