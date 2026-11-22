import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:yap_chat/core/services/services.dart';
import 'package:yap_chat/repositories/feed/feed.dart';

import 'feed_state.dart';
import 'feed_actions_cubit.dart';

/// The screen owns one timeline per tab. Only the selected timeline can start
/// new work, and a refresh supersedes any in-flight continuation.
class FeedCubit extends Cubit<FeedState> {
  FeedCubit({
    required FeedTab tab,
    required IFeedRepository repository,
    required bool Function() isCurrentAccount,
    required AccountSessionSnapshot account,
    FeedActionsCubit? actions,
    FeedTimelineStore? store,
    FutureOr<FeedTimelineSnapshot?>? cached,
    Duration minimumLoadFeedback = Duration.zero,
    DateTime Function()? now,
  }) : this.timeline(
         (cursor) => repository.fetch(tab, account: account, cursor: cursor),
         cacheKey: FeedTimelineStore.recommendationKey(tab),
         tab: tab,
         repository: repository,
         isCurrentAccount: isCurrentAccount,
         account: account,
         actions: actions,
         store: store,
         cached: cached,
         minimumLoadFeedback: minimumLoadFeedback,
         now: now,
       );

  FeedCubit.timeline(
    this._fetch, {
    required this.cacheKey,
    required this.repository,
    required this.isCurrentAccount,
    required this.account,
    this.tab,
    this.actions,
    this.store,
    FutureOr<FeedTimelineSnapshot?>? cached,
    this.minimumLoadFeedback = Duration.zero,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now,
       super(const FeedState()) {
    if (cached is Future<FeedTimelineSnapshot?>) {
      _restoring = cached.then(_restore).whenComplete(() => _restoring = null);
    } else {
      _restore(cached);
    }
  }

  static const _freshFor = Duration(minutes: 1);
  static const _refreshCooldown = Duration(seconds: 2);
  static const _emptyPageBudget = 3;

  final String cacheKey;
  final FeedTab? tab;
  bool get locationBound => tab == FeedTab.nearby;
  final IFeedRepository repository;
  final Future<FeedPageResult> Function(FeedCursor? cursor) _fetch;
  final AccountSessionSnapshot account;
  final FeedActionsCubit? actions;
  final FeedTimelineStore? store;
  final Duration minimumLoadFeedback;
  final bool Function() isCurrentAccount;
  final DateTime Function() _now;
  final _posts = <FeedPost>[];
  final _indexes = <String, int>{};
  FeedRows _rows = const FeedRows.empty();
  Set<String> _expandedIds = const {};
  final _seenCursors = <FeedCursor>{};
  Set<String> _blockedAuthors = const {};

  FeedCursor? _cursor;
  DateTime? _expiresAt;
  DateTime? _headLoadedAt;
  DateTime? _lastRefresh;
  Future<void>? _refresh;
  Future<void>? _append;
  Future<void>? _restoring;
  ({Timer timer, Completer<void> completion})? _loadFeedback;
  Timer? _restoredExpiry;
  DateTime? _restoredUntil;
  Set<String> _restoredIds = const {};
  Object? _failure;
  bool _failedRefresh = false;
  bool _retryingAppend = false;
  bool _active = false;
  bool _loaded = false;
  bool _restricted = false;
  bool _serverRequiresLocation = false;
  bool _restart = false;
  bool _refreshOnReturn = false;
  bool _persistContinuation = true;
  int _generation = 0;

  bool get _canContinue => _cursor != null || _restart;

  void hidePosts(Set<String> ids) => _updateVisiblePosts(
    (post) => ids.contains(post.id) ? null : _visiblePost(post),
  );

  void removeInaccessiblePosts() => _updateVisiblePosts(_visiblePost);

  bool _canShow(FeedPost post) =>
      !_blockedAuthors.contains(post.authorId) &&
      (actions?.canShow(post) ?? true);

  FeedPost? _visiblePost(FeedPost post) {
    final access = actions;
    if (!_canShow(post)) return null;
    return access != null
        ? access.visiblePost(post)
        : post.retainVisible(_canShow);
  }

  void _updateVisiblePosts(FeedPost? Function(FeedPost) visiblePost) {
    if (isClosed) return;
    final visible = <FeedPost>[];
    var changed = false;
    for (final post in _posts) {
      final retained = visiblePost(post);
      if (!identical(retained, post)) changed = true;
      if (retained != null) visible.add(retained);
    }
    if (!changed) return;
    _posts
      ..clear()
      ..addAll(visible);
    _indexes.clear();
    for (final (index, post) in _posts.indexed) {
      _indexes[post.id] = index;
    }
    _pruneExpanded();
    _snapshotRows();
    _publish();
  }

  void deactivate() {
    _active = false;
    _endLoadFeedback();
  }

  Future<void> activate({required bool atTop}) {
    if (isClosed) return Future.value();
    _active = true;
    if (_restoring case final pending?) {
      return pending.then((_) => _refreshWhenActive(atTop));
    }
    return _refreshWhenActive(atTop);
  }

  Future<void> _refreshWhenActive(bool atTop) {
    if (!_canStart) return Future.value();
    _expireRestoredRows();
    final headLoadedAt = _headLoadedAt;
    if (_refreshOnReturn ||
        !_loaded && _failure == null ||
        atTop &&
            headLoadedAt != null &&
            _now().difference(headLoadedAt) >= _freshFor) {
      _refreshOnReturn = false;
      return refresh();
    }
    return Future.value();
  }

  Future<void> refresh({bool force = false}) {
    if (!_canStart) return Future.value();
    if (_restoring case final pending?) {
      return pending.then((_) => refresh(force: force));
    }
    final pending = _refresh;
    if (pending != null) return pending;
    final now = _now();
    final previous = _lastRefresh;
    if (!force &&
        previous != null &&
        now.difference(previous) < _refreshCooldown) {
      return Future.value();
    }
    _lastRefresh = now;
    _endLoadFeedback();
    _append = null;
    final generation = ++_generation;
    return _run(generation, replacing: true, startsAtHead: true);
  }

  Future<void> loadMore({bool retry = false}) {
    if (!_canStart ||
        _refresh != null ||
        !_canContinue ||
        _failure != null && !retry) {
      return Future.value();
    }
    final pending = _append;
    if (pending != null) return pending;
    final expiry = _expiresAt;
    final startsAtHead = _restart || expiry != null && !_now().isBefore(expiry);
    return _run(_generation, replacing: false, startsAtHead: startsAtHead);
  }

  Future<void> retry() => _failedRefresh || !_canContinue
      ? refresh(force: true)
      : loadMore(retry: true);

  bool get _canStart =>
      !isClosed && _active && !_restricted && isCurrentAccount();
  bool _isCurrent(int generation) =>
      !isClosed && generation == _generation && isCurrentAccount();

  Future<void> _run(
    int generation, {
    required bool replacing,
    required bool startsAtHead,
  }) {
    // A fast response still lets the refresh gap or retry indicator appear
    // before the result changes the list. Requests start immediately.
    _retryingAppend = !replacing && _failure != null;
    final feedback =
        (_retryingAppend ||
            replacing && (_posts.isNotEmpty || _failure != null))
        ? _startLoadFeedback()
        : null;
    _failure = null;
    _failedRefresh = false;
    final operation = Future<void>.microtask(() async {
      try {
        if (_isCurrent(generation) && _active) {
          await _fetchPages(
            generation,
            replacing: replacing,
            startsAtHead: startsAtHead,
            feedback: feedback,
          );
        }
      } finally {
        if (feedback != null) await feedback;
        if (_isCurrent(generation)) {
          if (replacing) {
            _refresh = null;
          } else {
            _append = null;
            _retryingAppend = false;
          }
          _publish();
        }
      }
    });
    if (replacing) {
      _refresh = operation;
    } else {
      _append = operation;
    }
    _publish();
    return operation;
  }

  Future<void>? _startLoadFeedback() {
    if (minimumLoadFeedback == Duration.zero) return null;
    final completion = Completer<void>();
    _loadFeedback = (
      timer: Timer(minimumLoadFeedback, _endLoadFeedback),
      completion: completion,
    );
    return completion.future;
  }

  void _endLoadFeedback() {
    final feedback = _loadFeedback;
    if (feedback == null) return;
    _loadFeedback = null;
    feedback.timer.cancel();
    feedback.completion.complete();
  }

  Future<void> _fetchPages(
    int generation, {
    required bool replacing,
    required bool startsAtHead,
    required Future<void>? feedback,
  }) async {
    var cursor = startsAtHead ? null : _cursor;
    final previousCursor = cursor;
    var replaceRows = replacing;
    var restarted = startsAtHead;
    if (startsAtHead && !replacing) _persistContinuation = false;
    for (var request = 0; request < _emptyPageBudget; request++) {
      final FeedPageResult page;
      final accessVersion = actions?.projectionVersion;
      try {
        page = await _fetch(cursor);
      } catch (error) {
        if (!_isCurrent(generation)) return;
        if (error == FeedFailure.sessionInvalidated ||
            error == FeedFailure.accessDenied) {
          _clearRows();
          _removeSnapshot();
        }
        if ((error == FeedFailure.sessionExpired ||
                error == FeedFailure.sessionInvalidated) &&
            !restarted) {
          restarted = true;
          cursor = null;
          _restart = true;
          _persistContinuation = false;
          if (_active) continue;
        }
        if (error is StaleAccountSessionException ||
            error == FeedFailure.accessDenied) {
          _clearRows();
          _cursor = null;
          _restart = false;
        }
        if (error == FeedFailure.locationRequired && locationBound) {
          _serverRequiresLocation = true;
          _restricted = true;
          _cursor = null;
          _restart = false;
        }
        _failure = error;
        _failedRefresh = replacing;
        return;
      }
      if (!_isCurrent(generation)) return;
      if (accessVersion != null) {
        actions!.recordProjections(page.posts, accessVersion);
      }

      final atHead = cursor == null;
      if (atHead) {
        _seenCursors.clear();
        _headLoadedAt = _now();
      }
      final next = page.nextCursor;
      _cursor = next != null && next != cursor && _seenCursors.add(next)
          ? next
          : null;
      _expiresAt = page.expiresAt;
      _restart = false;
      _loaded = true;
      if (replaceRows &&
          _cursor != null &&
          _active &&
          request + 1 < _emptyPageBudget &&
          !page.posts.any(_canShow)) {
        cursor = _cursor;
        continue;
      }
      if (feedback != null) {
        await feedback;
        if (!_isCurrent(generation)) return;
      }
      final previousLength = _posts.length;
      final changed = _apply(page.posts, replace: replaceRows);
      if (replaceRows) {
        _clearRestoreExpiry();
        _persistContinuation = true;
        _saveSnapshot(generation, _rows.posts);
      } else if (_persistContinuation &&
          previousCursor != null &&
          (changed ||
              _cursor == null ||
              !_active ||
              request + 1 == _emptyPageBudget)) {
        _saveSnapshot(
          generation,
          _rows.posts.skip(previousLength),
          after: previousCursor,
        );
      }
      replaceRows = false;
      if (changed || _cursor == null || !_active) return;
      cursor = _cursor;
    }
  }

  void _restore(FeedTimelineSnapshot? snapshot) {
    if (snapshot == null || !isCurrentAccount() || isClosed) return;
    final expiresAt = snapshot.loadedAt.add(FeedTimelineStore.offlineLifetime);
    final remaining = expiresAt.difference(_now());
    if (remaining <= Duration.zero) return;
    actions?.observeCachedPosts(snapshot.posts);
    _apply(snapshot.posts, replace: true);
    _loaded = true;
    _headLoadedAt = snapshot.loadedAt;
    if (!_restricted) {
      _cursor = snapshot.cursor;
      _expiresAt = snapshot.cursorExpiresAt;
    }
    _refreshOnReturn = true;
    if (_posts.isNotEmpty) {
      _restoredIds = _indexes.keys.toSet();
      _restoredUntil = expiresAt;
      _restoredExpiry = Timer(remaining, _expireRestoredRows);
    }
    _publish();
  }

  void _expireRestoredRows() {
    final expiry = _restoredUntil;
    if (expiry == null || _now().isBefore(expiry)) return;
    final ids = _restoredIds;
    _clearRestoreExpiry();
    hidePosts(ids);
  }

  void _clearRestoreExpiry() {
    _restoredExpiry?.cancel();
    _restoredExpiry = null;
    _restoredUntil = null;
    _restoredIds = const {};
  }

  void _saveSnapshot(
    int generation,
    Iterable<FeedPost> posts, {
    FeedCursor? after,
  }) {
    final cache = store;
    final loadedAt = _headLoadedAt;
    if (cache == null || loadedAt == null) return;
    final snapshot = (
      posts: posts.take(FeedTimelineStore.maximumRows).toList(growable: false),
      loadedAt: loadedAt,
      cursor: _cursor,
      cursorExpiresAt: _expiresAt,
    );
    unawaited(
      cache
          .write(
            account,
            cacheKey,
            snapshot,
            after: after,
            allowed: () => _isCurrent(generation) && !_restricted,
          )
          .catchError((Object _) {}),
    );
  }

  void _removeSnapshot() {
    unawaited(store?.remove(account, cacheKey).catchError((Object _) {}));
  }

  bool _apply(List<FeedPost> incoming, {required bool replace}) {
    final previousLength = _posts.length;
    if (replace) {
      _posts.clear();
      _indexes.clear();
    }
    for (final item in incoming) {
      if (_indexes.containsKey(item.id)) continue;
      final post = _visiblePost(item);
      if (post == null) continue;
      _indexes[post.id] = _posts.length;
      _posts.add(post);
    }
    if (replace) _pruneExpanded();
    final changed = replace
        ? previousLength != 0 || _posts.isNotEmpty
        : _posts.length != previousLength;
    if (changed) _snapshotRows();
    return _posts.isNotEmpty && changed;
  }

  void updateBlockedAuthors(Set<String> blocked) {
    if (isClosed) return;
    final changed = !setEquals(_blockedAuthors, blocked);
    _blockedAuthors = Set.unmodifiable(blocked);
    if (changed) removeInaccessiblePosts();
  }

  void _invalidateNearbyRequest() {
    _endLoadFeedback();
    _generation++;
    _refresh = null;
    _append = null;
    _retryingAppend = false;
    _cursor = null;
    _restart = false;
    _loaded = false;
    _lastRefresh = null;
    _refreshOnReturn = true;
    _publish();
  }

  void setLocationAllowed(bool allowed, {bool newerPublication = false}) {
    if (isClosed) return;
    if (newerPublication) _serverRequiresLocation = false;
    if (allowed && _serverRequiresLocation) return;
    if (_restricted == !allowed) return;
    _restricted = !allowed;
    if (!allowed) {
      _failure = FeedFailure.locationRequired;
      _invalidateNearbyRequest();
    } else {
      _failure = null;
      _lastRefresh = null;
      _refreshOnReturn = true;
    }
  }

  Future<void> locationUpdated() {
    setLocationAllowed(true, newerPublication: true);
    _refreshOnReturn = !_active;
    return refresh(force: true);
  }

  void _clearRows() {
    _clearRestoreExpiry();
    if (_posts.isEmpty) return;
    _posts.clear();
    _indexes.clear();
    _expandedIds = const {};
    _rows = const FeedRows.empty();
    _publish();
  }

  void toggleExpanded(String postId) {
    if (isClosed || !_indexes.containsKey(postId)) return;
    final expanded = {..._expandedIds};
    if (!expanded.remove(postId)) expanded.add(postId);
    _expandedIds = Set.unmodifiable(expanded);
    _publish();
  }

  void _pruneExpanded() {
    if (_expandedIds.every(_indexes.containsKey)) return;
    _expandedIds = Set.unmodifiable(_expandedIds.where(_indexes.containsKey));
  }

  void _snapshotRows() => _rows = FeedRows(_posts, _indexes);

  void _publish() => emit(
    FeedState(
      rows: _rows,
      expandedIds: _expandedIds,
      loading: _refresh != null || _append != null,
      appending: _append != null,
      retryingAppend: _retryingAppend,
      loaded: _loaded,
      canContinue: _canContinue,
      failure: _failure,
    ),
  );

  @override
  Future<void> close() {
    _endLoadFeedback();
    _clearRestoreExpiry();
    return super.close();
  }
}
