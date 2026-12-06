import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import 'package:yap_chat/repositories/feed/feed.dart';

import 'feed_actions_cubit.dart';

typedef FeedCommentsState = ({
  List<FeedComment> rows,
  FeedCommentSort sort,
  FeedCommentSort? pendingSort,
  FeedCommentSort? failedSort,
  bool loading,
  bool failed,
  bool loaded,
  bool hasMore,
  FeedCommentFocusStatus focusStatus,
  String? focusedId,
});

enum FeedCommentFocusStatus { idle, loading, visible, unavailable, failed }

class _CommentPage {
  _CommentPage(this.sort, this.root, [CachedFeedComments? cached]) {
    if (cached != null) {
      rows.addEntries(cached.page.comments.map((row) => MapEntry(row.id, row)));
      started = true;
      cursor = cached.page.next;
      more = cursor != null;
      expiresAt = cached.expiresAt;
    }
  }

  final FeedCommentSort sort;
  final String? root;
  final rows = <String, FeedComment>{};
  FeedCommentsCursor? cursor;
  DateTime? expiresAt;
  DateTime? replacedFrom;
  Future<void>? pending;
  Future<void>? revalidation;
  bool started = false;
  bool loading = false;
  bool failed = false;
  bool failedRefresh = false;
  bool readingHead = false;
  bool silent = false;
  int request = 0;
  bool more = true;
  _CommentRefresh? replacement;
}

// The replacement cursor belongs only to the unpublished server order.
class _CommentRefresh {
  _CommentRefresh(this.startedAt);

  final Duration startedAt;
  final rows = <String, FeedComment>{};
  final cursors = <FeedCommentsCursor>{};
  FeedCommentsCursor? next;
}

class FeedCommentsCubit extends Cubit<FeedCommentsState> {
  FeedCommentsCubit(
    this.repository,
    this.actions,
    this._post, {
    this._networkAvailable,
    this._autoLoad = true,
    this._focusCommentId,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now,
       super((
         rows: const [],
         sort: FeedCommentSort.popular,
         pendingSort: null,
         failedSort: null,
         loading: false,
         failed: false,
         loaded: false,
         hasMore: true,
         focusStatus: FeedCommentFocusStatus.idle,
         focusedId: null,
       ));

  final IFeedPublicationRepository repository;
  static const _outboxPinDuration = Duration(minutes: 1);
  final DateTime Function() _now;
  final FeedActionsCubit actions;
  final bool? Function()? _networkAvailable;
  final bool _autoLoad;
  final String? _focusCommentId;
  FeedCommentContext? _focus;
  var _focusStatus = FeedCommentFocusStatus.idle;
  var _focusDismissed = false;
  Future<void>? _focusRequest;
  FeedPost _post;
  final _roots = <FeedCommentSort, _CommentPage>{};
  final _threads = <String, _CommentPage>{};
  final _sent = <String, FeedComment>{};
  Map<String, FeedCommentOutboxEntry> _queued = const {};
  Set<String> _pinnedGroups = const {};
  final _replyPins = <String, List<FeedCommentOutboxEntry>>{};
  final _outboxContexts = <String, FeedCommentContext?>{};
  final _outboxContextRoots = <String, FeedComment>{};
  String? _loadingOutboxContext;
  Timer? _outboxPinTimer;
  StreamSubscription<List<FeedCommentOutboxEntry>>? _outboxSubscription;
  StreamSubscription<({String postId, String id})>? _deletionSubscription;
  final _busy = <String>{};
  final _clock = Stopwatch()..start();
  ({String text, String? replyTo, String id})? _pending;
  bool _ready = false;
  bool _hydrated = false;
  bool _restoring = false;
  Future<void>? _restoreRequest;
  bool _hasCachedPages = false;
  bool _submitting = false;
  int _revision = 0;
  Map<String?, String> Function()? visibleAnchors;
  DateTime? _offlineUntil;
  FeedCommentSort _sort = FeedCommentSort.popular;
  FeedCommentSort? _pendingSort;
  FeedCommentSort? _failedSort;
  int _sortSelection = 0;

  bool get _cachedPostWritable =>
      actions.outbox != null && _offlineUntil?.isAfter(DateTime.now()) == true;
  bool get canDisplay => _ready || _hasCachedPages || _cachedPostWritable;
  bool get canMutate => _ready && _active;
  bool get canReadPages => canMutate && _networkAvailable?.call() != false;
  bool get canSubmit => _active && (_ready || _cachedPostWritable);
  bool get needsHeadRetry =>
      _root.failed && (!_root.started || _root.failedRefresh);
  bool get retryNeedsPublication => !canReadPages || needsHeadRetry;
  bool get headRequestInProgress => _root.loading;
  bool get hasPinnedReplies => _replyPins.isNotEmpty;
  Set<String> get pinnedGroups => _pinnedGroups;
  bool hasRootAnchor(String id) => _root.rows.containsKey(id);
  bool hasReplyAnchor(FeedComment row) =>
      _threads[row.threadId]?.rows.containsKey(row.id) == true;
  bool get needsAutomaticRefresh =>
      !_root.started || _root.expiresAt?.isAfter(DateTime.now()) == false;
  bool get _active => canDisplay && !isClosed && actions.canShow(_post);
  _CommentPage get _root => _roots.putIfAbsent(_sort, () => _page(_sort, null));

  _CommentPage _page(FeedCommentSort sort, String? root) => _CommentPage(
    sort,
    root,
    actions.publicationCache.read((_post.id, sort, root)),
  );

  void updatePost(
    FeedPost post, {
    required bool confirmed,
    DateTime? offlineUntil,
  }) {
    _post = post;
    _offlineUntil = offlineUntil;
    if (!_hydrated) {
      _hydrated = true;
      _deletionSubscription = actions.commentDeletions.listen((deletion) {
        if (deletion.postId == _post.id) _applyDeletion(deletion.id);
      });
      _outboxSubscription = actions.outbox
          ?.watch(actions.account, post.id)
          .listen(_acceptOutbox, onError: (Object _) {});
      final cache = actions.publicationCache;
      _applySnapshots(cache.readForPost(post.id));
      if (cache.hasDisk) {
        _restoring = true;
        unawaited(_restoreRequest = _restore(post.id, _revision));
      }
    }
    if (_ready || !confirmed) return;
    _ready = true;
    if (_autoLoad && !_restoring && !_root.started) unawaited(next());
  }

  void _acceptOutbox(List<FeedCommentOutboxEntry> entries) {
    if (isClosed ||
        !actions.canShow(_post) ||
        entries.isEmpty && _queued.isEmpty) {
      return;
    }
    _queued = {for (final entry in entries) entry.id: entry};
    final targets = entries.map((entry) => entry.replyToId).toSet();
    final roots = entries.map((entry) => entry.rootId).toSet();
    _outboxContexts.removeWhere((id, _) => !targets.contains(id));
    _outboxContextRoots.removeWhere((id, _) => !roots.contains(id));
    for (final entry in entries) {
      if (entry.receipt?.postCount case final count?) {
        actions.recordCommentCount(_post, count);
      }
    }
    _scheduleOutboxPinExpiry();
    _publish();
  }

  void _scheduleOutboxPinExpiry() {
    _outboxPinTimer?.cancel();
    _outboxPinTimer = null;
    final now = _now();
    DateTime? next;
    for (final entry in _queued.values) {
      final expires = entry.confirmedAt?.add(_outboxPinDuration);
      if (expires != null &&
          expires.isAfter(now) &&
          (next == null || expires.isBefore(next))) {
        next = expires;
      }
    }
    if (next != null) {
      _outboxPinTimer = Timer(next.difference(now), () {
        _scheduleOutboxPinExpiry();
        _publish();
      });
    }
  }

  bool _isPinned(FeedCommentOutboxEntry entry, DateTime now) =>
      entry.confirmedAt?.add(_outboxPinDuration).isAfter(now) ?? true;

  FeedComment? _outboxRow(FeedCommentOutboxEntry entry) {
    if (actions.commentHidden(entry.id) || actions.commentDeleted(entry.id)) {
      return null;
    }
    if (entry.confirmedAt == null) {
      return entry.pendingComment(
        actions.account.userId,
        _pendingReplyTarget(entry),
      );
    }
    final comment = entry.receipt?.comment;
    if (comment == null || !comment.available || _isBlocked(comment)) {
      return null;
    }
    final target = comment.replyTo;
    return target != null && actions.commentDeleted(target.id)
        ? comment.copyWith(redactMention: true)
        : comment;
  }

  FeedComment? _knownRoot(String id) {
    final current = _root.rows[id];
    if (current != null) return current;
    if (_focus?.root.id == id) return _focus!.root;
    for (final page in _roots.values) {
      if (page.rows[id] case final root?) return root;
    }
    return _queued[id]?.receipt?.comment;
  }

  FeedComment? _outboxRoot(FeedCommentOutboxEntry entry) {
    final root = entry.rootId;
    return root == null ? null : _knownRoot(root) ?? _outboxContextRoots[root];
  }

  FeedComment? _outboxParent(FeedCommentOutboxEntry entry) {
    final id = entry.replyToId;
    final root = entry.rootId;
    if (id == null || root == null || id == root) return null;
    final preview = _knownRoot(root)?.replyPreview;
    final parent =
        _threads[entry.rootId]?.rows[id] ??
        (preview?.id == id ? preview : null) ??
        (_focus?.reply?.id == id ? _focus?.reply : null) ??
        _queued[id]?.receipt?.comment ??
        _outboxContexts[id]?.reply;
    return parent == null ? null : _redact([parent]).single;
  }

  Future<void> loadOutboxContext(String commentId) async {
    final entry = _queued[commentId];
    final source = repository;
    if (entry == null ||
        !_isPinned(entry, _now()) ||
        entry.failure == FeedCommentFailure.postUnavailable ||
        entry.failure == FeedCommentFailure.replyUnavailable ||
        !canReadPages ||
        source is! IFeedCommentContextRepository ||
        _loadingOutboxContext != null) {
      return;
    }
    final target = entry.replyToId;
    final root = entry.rootId;
    if (root == null ||
        target == null ||
        _outboxContexts.containsKey(target) ||
        (_outboxRoot(entry) != null &&
            (target == root || _outboxParent(entry) != null))) {
      return;
    }
    final revision = _revision;
    final post = _post.id;
    _loadingOutboxContext = target;
    try {
      final context = await (source as IFeedCommentContextRepository)
          .getCommentContext(post, target, actions.account);
      if (_active &&
          revision == _revision &&
          _post.id == post &&
          _queued.containsKey(commentId)) {
        final matches =
            context != null &&
            context.root.id == root &&
            (target == root || context.reply?.id == target);
        _outboxContexts[target] = matches ? context : null;
        if (matches) _outboxContextRoots[root] = context.root;
      }
    } catch (error) {
      if (_active && revision == _revision && _post.id == post) {
        _outboxContexts[target] = null;
        _handleAccessError(error);
      }
    } finally {
      _loadingOutboxContext = null;
      _publish();
    }
  }

  FeedCommentReplyTarget? _pendingReplyTarget(FeedCommentOutboxEntry entry) {
    final id = entry.replyToId;
    if (id == null ||
        actions.commentHidden(id) ||
        entry.failure == FeedCommentFailure.replyUnavailable) {
      return null;
    }
    final row = entry.rootId == id ? _outboxRoot(entry) : _outboxParent(entry);
    if (row != null && (!row.available || _isBlocked(row))) return null;
    final target = _replyTarget(row) ?? entry.replyTarget;
    return target != null && !actions.state.blocked.contains(target.userId)
        ? target
        : null;
  }

  bool isLocalInsertion(FeedComment comment) =>
      _sent.containsKey(comment.id) || _queued.containsKey(comment.id);

  FeedCommentOutboxEntry? pendingEntry(FeedComment comment) {
    final entry = _queued[comment.id];
    if (entry == null || entry.confirmedAt != null) return null;
    final root = _knownRoot(comment.threadId);
    if (root?.id == comment.id ||
        root?.replyPreview?.id == comment.id ||
        _threads[comment.threadId]?.rows.containsKey(comment.id) == true) {
      return null;
    }
    return entry;
  }

  Iterable<FeedComment> get detachedOutboxReplies sync* {
    final grouped = state.rows.map((row) => row.id).toSet();
    for (final entries in _replyPins.values) {
      if (grouped.contains(entries.first.rootId)) continue;
      for (final entry in entries) {
        if (_outboxRow(entry) case final row?) yield row;
      }
    }
  }

  Future<void> _restore(String id, int revision) async {
    final cached = await actions.publicationCache.restoreComments(id);
    if (isClosed ||
        revision != _revision ||
        id != _post.id ||
        !actions.canShow(_post)) {
      return;
    }
    _restoring = false;
    _applySnapshots(cached, remember: true);
    if (_autoLoad && _ready && !_root.started) unawaited(next());
  }

  Future<void> refresh({
    required bool interactive,
    Set<String> visibleThreads = const {},
    bool includeRoot = true,
  }) async {
    if (interactive) {
      _outboxContexts.removeWhere((_, context) => context == null);
    }
    await _restoreRequest;
    if (!_active || !_ready) return;
    final root = _root;
    final expiry = root.expiresAt;
    if (!interactive &&
        !root.failed &&
        expiry != null &&
        actions.publicationCache.expiresFromNow().difference(expiry) <
            const Duration(seconds: 15)) {
      return;
    }
    await Future.wait([
      if (includeRoot)
        _load(root, refresh: true, silent: !interactive && root.started),
      for (final id in visibleThreads)
        if (_threads[id] case final page?) _load(page, refresh: true),
    ]);
  }

  Future<void> resolveFocus() {
    final id = _focusCommentId;
    if (id == null ||
        _focusDismissed ||
        isClosed ||
        _focusStatus == FeedCommentFocusStatus.visible ||
        _focusStatus == FeedCommentFocusStatus.unavailable) {
      return Future.value();
    }
    return _focusRequest ??= _resolveFocus(id)
        .whenComplete(() => _focusRequest = null);
  }

  Future<void> _resolveFocus(String id) async {
    if (!canReadPages) await _restoreRequest;
    if (!_canResolveFocus) return;
    final postId = _post.id;
    final source = repository;
    final online = canReadPages && source is IFeedCommentContextRepository;
    _focusStatus = FeedCommentFocusStatus.loading;
    _publish();
    try {
      final context = online
          ? await (source as IFeedCommentContextRepository).getCommentContext(
              postId,
              id,
              actions.account,
            )
          : _cachedFocus(id);
      if (!_canResolveFocus) return;
      _focus = context;
      _focusStatus = context != null
          ? FeedCommentFocusStatus.visible
          : online
          ? FeedCommentFocusStatus.unavailable
          : FeedCommentFocusStatus.failed;
      if (context == null && online) actions.hideComment(postId, id);
    } catch (error) {
      if (!_canResolveFocus) return;
      _handleAccessError(error);
      _focusStatus = FeedCommentFocusStatus.failed;
    }
    _publish();
  }

  bool get _canResolveFocus => !_focusDismissed && _active;

  FeedCommentContext? _cachedFocus(String id) {
    final now = DateTime.now();
    if (_offlineUntil?.isAfter(now) != true) return null;
    final roots = <String, FeedComment>{};
    for (final page in _roots.values) {
      if (page.expiresAt?.isAfter(now) != true) continue;
      for (final root in page.rows.values) {
        if (root.id == id && available(root)) return (root: root, reply: null);
        final preview = root.replyPreview;
        if (preview?.id == id && available(preview!)) {
          return (root: root, reply: preview);
        }
        roots.putIfAbsent(root.id, () => root);
      }
    }
    for (final page in _threads.values) {
      if (page.expiresAt?.isAfter(now) != true) continue;
      final reply = page.rows[id];
      final root = roots[page.root];
      if (reply != null && root != null && available(reply)) {
        return (root: root, reply: reply);
      }
    }
    return null;
  }

  void dismissFocus({bool allowRetry = false}) {
    if (_focusCommentId == null ||
        _focusDismissed ||
        allowRetry &&
            _focusStatus != FeedCommentFocusStatus.visible &&
            _focusStatus != FeedCommentFocusStatus.unavailable) {
      return;
    }
    _focusDismissed = true;
    _focus = null;
    _focusStatus = FeedCommentFocusStatus.idle;
    _publish();
  }

  void _applySnapshots(
    Map<FeedCommentCacheKey, CachedFeedComments> entries, {
    bool remember = false,
  }) {
    for (final entry in entries.entries) {
      final (_, sort, root) = entry.key;
      final current = root == null ? _roots[sort] : _threads[root];
      if (current != null && (current.started || current.loading)) continue;
      final snapshot = (
        page: actions.redactComments(entry.value.page),
        expiresAt: entry.value.expiresAt,
      );
      final page = _CommentPage(sort, root, snapshot);
      if (root == null) {
        _roots[sort] = page;
      } else {
        _threads[root] = page;
      }
      if (remember) {
        actions.publicationCache.rememberComments(entry.key, snapshot);
      }
      _hasCachedPages = true;
    }
    if (!_hasCachedPages) return;
    if (!_ready && !_root.started) _root.failed = true;
    _publish();
  }

  bool available(FeedComment comment) =>
      _active &&
      comment.available &&
      pendingEntry(comment) == null &&
      !actions.commentHidden(comment.id) &&
      !actions.state.blocked.contains(comment.authorId);

  bool busy(FeedComment comment) =>
      _busy.contains(comment.id) || actions.commentLikeBusy(comment);

  FeedReaction reactionFor(FeedComment comment) =>
      actions.commentReactionFor(comment);

  void selectSort(FeedCommentSort sort) {
    if (!_active || sort == _pendingSort) return;
    if (sort == _sort && _pendingSort == null && _failedSort == null) return;
    dismissFocus();
    final selection = ++_sortSelection;
    _failedSort = null;
    final page = _roots.putIfAbsent(sort, () => _page(sort, null));
    if (sort == _sort || page.started) {
      _showSort(page);
      return;
    }
    _pendingSort = sort;
    _publish();
    unawaited(_finishSort(sort, selection));
  }

  Future<void> _finishSort(FeedCommentSort sort, int selection) async {
    await _restoreRequest;
    if (!_active || selection != _sortSelection) return;
    final page = _roots.putIfAbsent(sort, () => _page(sort, null));
    if (!page.started) await _load(page);
    if (!_active || selection != _sortSelection) return;
    _pendingSort = null;
    if (page.started) {
      _showSort(page);
    } else {
      _failedSort = sort;
      _publish();
    }
  }

  void _showSort(_CommentPage page) {
    _sort = page.sort;
    _pendingSort = null;
    _publish();
  }

  Future<void> next() =>
      _active && _pendingSort == null ? _load(_root) : Future.value();

  List<FeedComment> replies(FeedComment root) {
    final reply = _focus?.reply;
    final regular = _repliesFor(root);
    if (reply == null || reply.threadId != root.id) return regular;
    return [reply, ...regular.where((row) => row.id != reply.id)];
  }

  List<FeedComment> _repliesFor(FeedComment root) {
    final page = _threads[root.id];
    final preview = root.replyPreview;
    final rows = <String, FeedComment>{
      if (preview != null && page?.started != true) preview.id: preview,
      ...?page?.rows,
      for (final row in _sent.values)
        if (row.id != row.threadId &&
            row.threadId == root.id &&
            page?.rows.containsKey(row.id) != true)
          row.id: row,
    };
    final pins = _replyPins[root.id];
    final visible = pins == null ? rows : <String, FeedComment>{};
    if (pins != null) {
      for (final entry in pins) {
        if (_outboxParent(entry) case final parent?) {
          visible.putIfAbsent(parent.id, () => parent);
        }
        final row = rows[entry.id] ?? _outboxRow(entry);
        if (row != null) visible[row.id] = row;
      }
      if (page?.started == true) {
        for (final entry in rows.entries) {
          visible.putIfAbsent(entry.key, () => entry.value);
        }
      }
    }
    return visible.values
        .where((row) => !row.deleted || row.keepPlaceholder)
        .toList(growable: false);
  }

  bool isExpanded(String root) => _threads.containsKey(root);

  bool canOpenReplies(FeedComment root, List<FeedComment> displayed) {
    final preview = root.replyPreview;
    if (_replyPins.containsKey(root.id) &&
        preview != null &&
        !preview.deleted &&
        displayed.every((row) => row.id != preview.id)) {
      return true;
    }
    if (root.hasMoreReplies == false || root.replyCount == 0) return false;
    final headStartedAt = _root.replacedFrom;
    var known = 0;
    for (final reply in displayed) {
      final confirmedAt = _queued[reply.id]?.confirmedAt;
      if (reply.id == root.replyPreview?.id ||
          (confirmedAt != null &&
              headStartedAt != null &&
              !confirmedAt.isAfter(headStartedAt))) {
        known++;
      }
    }
    return root.replyCount > known;
  }

  ({bool loading, bool failed, bool loaded, bool hasNext}) threadStatus(
    String root,
  ) {
    final page = _threads[root];
    return (
      loading: page?.loading ?? false,
      failed: page?.failed ?? false,
      loaded: page?.started ?? false,
      hasNext: page?.cursor != null,
    );
  }

  Future<void> expand(String root) async {
    if (!_active) return;
    final page = _threads.putIfAbsent(
      root,
      () => _page(FeedCommentSort.old, root),
    );
    if (!page.started) await _load(page);
  }

  Future<void> nextReplies(String root) {
    final page = _threads[root];
    return page == null ? Future.value() : _load(page);
  }

  static bool _expiredCursor(Object error) =>
      error is PostgrestException &&
      (error.code == 'PT410' ||
          error.code == 'PT404' &&
              error.message == 'comment_session_not_found');

  Future<void> _load(
    _CommentPage page, {
    bool refresh = false,
    bool silent = false,
  }) {
    final fromStart = refresh || page.failedRefresh;
    if (!_active || _restoring || !page.more && !fromStart) {
      return Future.value();
    }
    if (page.pending != null && (!fromStart || page.readingHead)) {
      return page.pending!;
    }
    if (!canReadPages) {
      page.failed = true;
      page.failedRefresh = fromStart;
      if (page.root != null || page.sort == _sort) _publish();
      return Future.value();
    }
    final request = ++page.request;
    page.readingHead = fromStart || page.cursor == null;
    page.silent = silent;
    return page.pending = _read(page, refresh: fromStart, request: request)
        .whenComplete(() {
          if (page.request == request) page.pending = null;
        });
  }

  Future<void> _read(
    _CommentPage page, {
    required bool refresh,
    required int request,
  }) async {
    final revision = _revision;
    final cursor = refresh ? null : page.cursor;
    final existingSent = _sent.keys.toSet();
    final startedAt = DateTime.now();
    bool current() => request == page.request && revision == _revision;
    page.loading = true;
    page.failed = false;
    page.failedRefresh = false;
    if (page.root != null || page.sort == _sort) _publish();
    try {
      var replace = cursor == null;
      FeedCommentsPage? response;
      if (!replace) {
        try {
          response = await _getPage(page, cursor);
        } catch (error) {
          if (!_expiredCursor(error) ||
              !_active ||
              !current() ||
              _anchorFor(page) == null) {
            rethrow;
          }
          replace = true;
          page.readingHead = true;
        }
      }
      if (replace) {
        response = await _replace(page, current);
      }
      if (!_active || !current()) return;
      if (response == null) {
        page.failed = true;
        page.failedRefresh = true;
        return;
      }
      if (replace) {
        page.rows.clear();
        page.replacedFrom = startedAt;
        page.expiresAt = actions.publicationCache.expiresFromNow();
        _sent.removeWhere(
          (id, comment) =>
              existingSent.contains(id) &&
              (page.root == null
                  ? comment.id == comment.threadId
                  : comment.threadId == page.root),
        );
      }
      page.started = true;
      page.more = response.next != null && (replace || response.next != cursor);
      page.cursor = page.more ? response.next : null;
      for (final row in actions.redactComments(response).comments) {
        page.rows[row.id] = _withCurrentReaction(row);
      }
      if (page.expiresAt case final expires?) {
        final key = (_post.id, page.sort, page.root);
        FeedCommentsPage snapshot = (
          comments: page.rows.values.toList(growable: false),
          next: page.cursor,
        );
        for (final sent in _sent.values) {
          snapshot = _includeSentComment(key, snapshot, sent);
        }
        actions.publicationCache.write(
          key,
          snapshot,
          expiresAt: expires,
          allowed: () => current() && actions.canShow(_post),
        );
      }
    } catch (error) {
      if (current()) {
        _handleAccessError(error);
        final expired = _expiredCursor(error);
        if (expired) {
          page.cursor = null;
          page.replacement = null;
        }
        page.failed = true;
        page.failedRefresh = refresh || expired || page.replacement != null;
      }
    } finally {
      if (page.request == request) page.loading = false;
      if (current() && (page.root != null || page.sort == _sort)) _publish();
    }
  }

  Future<FeedCommentsPage> _getPage(
    _CommentPage page,
    FeedCommentsCursor? cursor,
  ) => repository.getComments(
    _post.id,
    actions.account,
    cursor: cursor,
    sort: page.sort,
    rootId: page.root,
  );

  String? _anchorFor(_CommentPage page) {
    if (page.root == null && page.sort != _sort) return null;
    final id = visibleAnchors?.call()[page.root];
    if (id == null || id == _focus?.root.id || id == _focus?.reply?.id) {
      return null;
    }
    return page.rows.containsKey(id) ? id : null;
  }

  Future<FeedCommentsPage?> _replace(
    _CommentPage page,
    bool Function() current,
  ) async {
    final pending = page.replacement;
    final now = _clock.elapsed;
    final replacement =
        pending != null && now - pending.startedAt < const Duration(minutes: 5)
        ? pending
        : _CommentRefresh(now);
    page.replacement = replacement;
    // Keep one cycle bounded even if a popular comment moves many pages.
    const pagesPerCycle = 5;
    for (var reads = 0; reads <= pagesPerCycle; reads++) {
      final anchor = _anchorFor(page);
      if (replacement.rows.isNotEmpty &&
          (anchor == null ||
              replacement.rows.containsKey(anchor) ||
              replacement.next == null ||
              replacement.rows.length >=
                  FeedPostSnapshotStore.maximumComments)) {
        page.replacement = null;
        return (
          comments: replacement.rows.values.toList(growable: false),
          next: replacement.next,
        );
      }
      if (reads == pagesPerCycle) return null;
      final cursor = replacement.next;
      final response = await _getPage(page, cursor);
      if (!_active || !current()) return null;
      for (final row in response.comments) {
        replacement.rows[row.id] = row;
      }
      final next = response.next;
      replacement.next = next != null && replacement.cursors.add(next)
          ? next
          : null;
      if (replacement.next == null) {
        page.replacement = null;
        return (
          comments: replacement.rows.values.toList(growable: false),
          next: null,
        );
      }
    }
    return null;
  }

  Future<void> _revalidateAfterConflict(_CommentPage page) =>
      page.revalidation ??= _revalidate(page)
          .whenComplete(() => page.revalidation = null);

  Future<void> _revalidate(_CommentPage page) async {
    final revision = _revision;
    await page.pending;
    if (_active && revision == _revision) await _load(page, refresh: true);
  }

  void invalidateAccess() {
    if (!_active) return;
    _revision++;
    _outboxContexts.clear();
    _outboxContextRoots.clear();
    for (final page in [..._roots.values, ..._threads.values]) {
      page.replacement = null;
      final redacted = actions.redactComments((
        comments: page.rows.values.toList(),
        next: page.cursor,
      ));
      for (final row in redacted.comments) {
        page.rows[row.id] = row;
      }
    }
    _sent.removeWhere((_, comment) => _isBlocked(comment));
    _publish();
    if (_restoring) {
      unawaited(_restoreRequest = _restore(_post.id, _revision));
    } else if (_ready && _networkAvailable?.call() != false) {
      unawaited(_revalidateAfterConflict(_root));
    }
  }

  Future<bool> submit(String text, {FeedComment? replyTo}) async {
    if (!canSubmit ||
        _submitting ||
        text.trim().isEmpty ||
        text.runes.length > FeedCommentOutbox.maximumLength ||
        replyTo != null && !available(replyTo)) {
      return false;
    }
    _submitting = true;
    if (actions.outbox case final outbox?) {
      try {
        await outbox.enqueue(
          actions.account,
          _post.id,
          text,
          replyTo: replyTo?.id,
          rootId: replyTo?.threadId,
          replyTarget: _replyTarget(replyTo),
        );
        return true;
      } finally {
        _submitting = false;
      }
    }
    final pending = _pending;
    final target = replyTo?.id;
    final requestId =
        pending != null && pending.text == text && pending.replyTo == target
        ? pending.id
        : const Uuid().v4();
    _pending = (text: text, replyTo: target, id: requestId);
    final post = _post;
    try {
      final receipt = await repository.createComment(
        post.id,
        requestId,
        text,
        actions.account,
        replyTo: target,
      );
      if (actions.canShow(post)) {
        if (receipt.postCount case final count?) {
          actions.recordCommentCount(post, count);
        }
        actions.publicationCache.updateComments(
          (key, page) => _includeSentComment(key, page, receipt.comment),
          postId: post.id,
          postCount: receipt.postCount,
        );
      }
      if (!_active) return false;
      _pending = null;
      final comment = receipt.comment;
      _sent[comment.id] = comment;
      if (replyTo != null && !isExpanded(replyTo.threadId)) {
        unawaited(expand(replyTo.threadId));
      }
      _publish();
      return true;
    } catch (error) {
      _handleAccessError(error);
      rethrow;
    } finally {
      _submitting = false;
    }
  }

  Future<void> toggleLike(
    FeedComment comment, {
    void Function()? onAccepted,
  }) async {
    if (!canReadPages || !available(comment) || busy(comment)) return;
    final page = comment.id == comment.threadId
        ? _root
        : _threads[comment.threadId] ?? _root;
    final reaction = await actions.toggleCommentLike(
      _post,
      comment,
      repository,
      onAccepted: onAccepted,
      canRetry: () => canReadPages && available(comment),
      onFailure: (error) async {
        _handleAccessError(error, comment: comment);
        if (error is PostgrestException && error.code == 'PT409') {
          await _revalidateAfterConflict(page);
        }
      },
    );
    if (reaction == null ||
        !actions.canShow(_post) ||
        actions.commentHidden(comment.id)) {
      return;
    }
    actions.publicationCache.updateComments(
      (_, saved) => mapFeedCommentPage(
        saved,
        (row) => _applyReaction(row, comment.id, reaction),
      ),
      postId: _post.id,
    );
  }

  Future<void> report(FeedComment comment, FeedReportReason reason) async {
    if (comment.authorId == actions.account.userId || !_begin(comment)) return;
    final id = const Uuid().v4();
    try {
      await _retry(
        () => repository.reportComment(comment.id, reason, id, actions.account),
        comment,
      );
      if (actions.canShow(_post)) actions.hideComment(_post.id, comment.id);
    } catch (error) {
      _handleAccessError(error, comment: comment);
      rethrow;
    } finally {
      _finish(comment);
    }
  }

  Future<void> delete(FeedComment comment) async {
    if (!canMutate ||
        !available(comment) ||
        busy(comment) ||
        comment.authorId != actions.account.userId ||
        comment.commentVersion < 1) {
      return;
    }
    if (!canReadPages) {
      throw StateError('Comment deletion requires a connection');
    }
    try {
      await actions.deleteOwnComment(_post, comment, repository);
    } catch (error) {
      _handleAccessError(error, comment: comment);
      if (error is PostgrestException && error.code == 'PT409') {
        final page = _threads[comment.threadId] ?? _root;
        await _revalidateAfterConflict(page);
      }
      rethrow;
    }
  }

  List<FeedComment> _redact(Iterable<FeedComment> rows) => actions
      .redactComments((comments: rows.toList(growable: false), next: null))
      .comments;

  void _applyDeletion(String id) {
    // A confirmed outbox root can be visible before the first server page
    // contains it. Keep its branch attached if replies are already open.
    if (_queued[id]?.receipt?.comment case final root?
        when _threads.containsKey(id)) {
      _sent.putIfAbsent(id, () => root);
    }
    for (final page in [..._roots.values, ..._threads.values]) {
      for (final row in _redact(page.rows.values)) {
        page.rows[row.id] = row;
      }
    }
    for (final row in _redact(_sent.values)) {
      _sent[row.id] = row;
    }
    _publish();
  }

  bool _begin(FeedComment comment) {
    if (!_active || !_ready || !available(comment) || busy(comment)) {
      return false;
    }
    _busy.add(comment.id);
    _publish();
    return true;
  }

  void _finish(FeedComment comment) {
    _busy.remove(comment.id);
    _publish();
  }

  Future<T> _retry<T>(Future<T> Function() send, FeedComment comment) async {
    try {
      return await send();
    } on TimeoutException {
      if (!_active || !available(comment)) rethrow;
      return send();
    }
  }

  bool _isBlocked(FeedComment comment) =>
      actions.state.blocked.contains(comment.authorId);

  FeedComment _withCurrentReaction(FeedComment row) {
    final own = row.available ? reactionFor(row) : row.reaction;
    final preview = row.replyPreview;
    final next = preview == null ? null : _withCurrentReaction(preview);
    return own == row.reaction && identical(next, preview)
        ? row
        : row.copyWith(reaction: own, replyPreview: next);
  }

  @override
  Future<void> close() {
    _outboxPinTimer?.cancel();
    unawaited(_outboxSubscription?.cancel());
    unawaited(_deletionSubscription?.cancel());
    visibleAnchors = null;
    return super.close();
  }

  void _handleAccessError(Object error, {FeedComment? comment}) {
    if (!_active || error is! PostgrestException || error.code != 'PT404') {
      return;
    }
    if (error.message == 'post_not_found') {
      actions.hidePost(_post.id);
    } else if (comment != null &&
        const {
          'comment_not_found',
          'report_target_not_found',
        }.contains(error.message)) {
      actions.hideComment(_post.id, comment.id);
    }
  }

  void _publish() {
    if (!_active) return;
    _redactFocus();
    final root = _root;
    final focused = _focus?.root;
    final now = _now();
    final pinned = <String, FeedComment>{};
    _replyPins.clear();
    for (final entry in _queued.values.toList().reversed) {
      if (!_isPinned(entry, now)) continue;
      final local = _outboxRow(entry);
      if (local == null) continue;
      if (entry.rootId case final id?) {
        _replyPins.putIfAbsent(id, () => []).add(entry);
        if (_outboxRoot(entry) case final context?) {
          pinned.putIfAbsent(id, () => _redact([context]).single);
        }
      } else {
        pinned[entry.id] = root.rows[entry.id] ?? local;
      }
    }
    final sent = _sent.values
        .where(
          (row) => row.id == row.threadId && !root.rows.containsKey(row.id),
        )
        .toList();
    _pinnedGroups = Set.unmodifiable({...pinned.keys, ..._replyPins.keys});
    emit((
      rows: List.unmodifiable([
        ?focused,
        ...[
          ...pinned.values,
          ...[
            if (_sort != FeedCommentSort.old) ...sent.reversed,
            ...root.rows.values,
            if (_sort == FeedCommentSort.old) ...sent,
          ].where((row) => !pinned.containsKey(row.id)),
        ].where((row) => row.id != focused?.id && _showRoot(row)),
      ]),
      sort: _sort,
      pendingSort: _pendingSort,
      failedSort: _failedSort,
      loading: root.loading && !root.silent,
      failed: root.failed,
      loaded: root.started,
      hasMore: root.more,
      focusStatus: _focusStatus,
      focusedId: focused == null ? null : _focus?.reply?.id ?? focused.id,
    ));
  }

  void _redactFocus() {
    final focus = _focus;
    if (focus == null) return;
    final target = focus.reply ?? focus.root;
    if (!available(target)) {
      _focus = null;
      _focusStatus = FeedCommentFocusStatus.unavailable;
      return;
    }
    final redacted = _redact([focus.root, ?focus.reply]);
    _focus = (
      root: redacted.first,
      reply: focus.reply == null ? null : redacted.last,
    );
  }

  bool _showRoot(FeedComment root) {
    if (!root.deleted) return true;
    final thread = _threads[root.id];
    return replies(root).isNotEmpty ||
        (thread?.started == true
            ? thread?.cursor != null
            : root.replyCount > 0 && root.hasMoreReplies != false);
  }
}

FeedCommentReplyTarget? _replyTarget(FeedComment? comment) {
  final username = comment?.username;
  if (comment == null || username == null || username.trim().isEmpty) {
    return null;
  }
  return (id: comment.id, username: username, userId: comment.authorId);
}

FeedComment _applyReaction(FeedComment row, String id, FeedReaction reaction) {
  if (row.id == id &&
      row.available &&
      reaction.version > row.reaction.version) {
    return row.copyWith(reaction: reaction);
  }
  final preview = row.replyPreview;
  if (preview == null) return row;
  final updated = _applyReaction(preview, id, reaction);
  return identical(updated, preview)
      ? row
      : row.copyWith(replyPreview: updated);
}

FeedCommentsPage _includeSentComment(
  FeedCommentCacheKey key,
  FeedCommentsPage page,
  FeedComment comment,
) {
  final (_, sort, root) = key;
  if (page.comments.any((row) => row.id == comment.id)) return page;
  if (root == null &&
      comment.id == comment.threadId &&
      sort != FeedCommentSort.old) {
    return (comments: [comment, ...page.comments], next: page.next);
  }
  if (page.next == null &&
      (root == comment.threadId ||
          root == null && comment.id == comment.threadId)) {
    return (comments: [...page.comments, comment], next: null);
  }
  return page;
}
