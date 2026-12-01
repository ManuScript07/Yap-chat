import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:yap_chat/repositories/feed/feed.dart';

import 'feed_actions_cubit.dart';
import 'feed_comments_cubit.dart';

typedef FeedPostDetailsState = ({
  FeedPost? post,
  bool loading,
  bool confirmed,
  bool failed,
});

class FeedPostDetailsCubit extends Cubit<FeedPostDetailsState> {
  factory FeedPostDetailsCubit(
    String id,
    FeedActionsCubit actions,
    FeedPost? initial, {
    ValueListenable<bool?>? networkAvailability,
    IFeedPublicationRepository? publicationRepository,
    String? commentId,
  }) {
    final cached = actions.publicationCache.readPost(id);
    final cachedPost = cached?.post;
    final visible = cachedPost == null ? null : actions.visiblePost(cachedPost);
    return FeedPostDetailsCubit._(
      id,
      actions,
      (initial == null ? null : actions.visiblePost(initial)) ?? visible,
      visible == null ? null : cached?.expiresAt,
      networkAvailability,
      publicationRepository,
      commentId,
    );
  }

  FeedPostDetailsCubit._(
    this.id,
    this.actions,
    FeedPost? initial,
    this._snapshotExpiresAt,
    this._networkAvailability,
    this._publicationRepository,
    this._commentId,
  ) : super((post: initial, loading: false, confirmed: false, failed: false)) {
    _lastNetworkAvailability = _networkAvailability?.value;
    _networkAvailability?.addListener(_networkChanged);
    if (initial != null) _updateComments(initial, confirmed: false);
    var previous = actions.state;
    _accessChanges = actions.stream.listen((current) {
      final changed =
          current.accessVersion != previous.accessVersion ||
          !identical(current.blocked, previous.blocked) ||
          current.hidden.length != previous.hidden.length;
      previous = current;
      if (changed) _applyAccess();
    });
  }

  final String id;
  final FeedActionsCubit actions;
  final ValueListenable<bool?>? _networkAvailability;
  final IFeedPublicationRepository? _publicationRepository;
  final String? _commentId;
  final refreshProgress = ValueNotifier(false);
  final _visibleThreads = <String>{};
  Future<void>? _feedbackWindow;
  static const minimumRefreshFeedback = Duration(milliseconds: 500);
  FeedCommentsCubit? _comments;
  FeedCommentsCubit? get comments => _comments;
  bool? _lastNetworkAvailability;
  DateTime? _snapshotExpiresAt;
  Future<void>? _request;
  int _readGeneration = 0;
  late final StreamSubscription<FeedActionsState> _accessChanges;

  void _applyAccess() {
    final post = state.post;
    if (!_active || post == null) return;
    final visible = actions.visiblePost(post);
    if (identical(visible, post)) return;
    if (visible == null) {
      _discardComments();
    } else {
      _updateComments(visible, confirmed: state.confirmed);
    }
    emit((
      post: visible,
      loading: state.loading,
      confirmed: visible != null && state.confirmed,
      failed: visible != null && state.failed,
    ));
  }

  Future<void> load({Set<String>? visibleThreads, bool accessOnly = false}) {
    if (!_active) return Future.value();
    if (visibleThreads != null) {
      if (_request == null) _comments?.dismissFocus(allowRetry: true);
      _visibleThreads.addAll(visibleThreads);
      _feedbackWindow ??= Future<void>.delayed(minimumRefreshFeedback);
      refreshProgress.value = true;
    }
    final pending = _request;
    if (pending != null) return pending;
    final completion = Completer<void>();
    _request = completion.future;
    completion.complete(
      _refresh(accessOnly).whenComplete(() async {
        await _feedbackWindow;
        _feedbackWindow = null;
        _request = null;
        _visibleThreads.clear();
        if (_active && refreshProgress.value) {
          refreshProgress.value = false;
        }
      }),
    );
    return completion.future;
  }

  Future<void> _refresh(bool accessOnly) async {
    final confirmed = await _read();
    if (!_active) return;
    final threadIds = Set<String>.of(_visibleThreads);
    final replies = comments;
    if (replies == null) return;
    await Future.wait([
      replies.resolveFocus(),
      if (confirmed &&
          (!accessOnly ||
              refreshProgress.value ||
              replies.needsAutomaticRefresh))
        replies.refresh(
          interactive: refreshProgress.value,
          visibleThreads: threadIds,
        ),
    ]);
    if (!confirmed || !_active) return;
    final remaining = _visibleThreads.difference(threadIds);
    if (remaining.isNotEmpty) {
      await replies.refresh(
        interactive: true,
        visibleThreads: remaining,
        includeRoot: false,
      );
    }
  }

  void _updateComments(FeedPost post, {required bool confirmed}) {
    final repository = _publicationRepository;
    if (repository == null) return;
    final cubit = _comments ??= FeedCommentsCubit(
      repository,
      actions,
      post,
      networkAvailable: () => _networkAvailability?.value,
      autoLoad: false,
      focusCommentId: _commentId,
    );
    cubit.updatePost(
      post,
      confirmed: confirmed,
      offlineUntil: _snapshotExpiresAt,
    );
  }

  void _discardComments() {
    final previous = _comments;
    _comments = null;
    unawaited(previous?.close());
  }

  bool get _active => !isClosed && actions.active;

  void applyEditedPost(FeedPost edit) {
    final previous = state.post;
    if (!_active || previous == null) return;
    final post = previous.withEditedContent(edit);
    if (identical(previous, post)) return;
    _readGeneration++;
    actions.publicationCache.writePost(
      post,
      allowed: () => actions.canShow(post),
    );
    emit((
      post: post,
      loading: false,
      confirmed: state.confirmed,
      failed: false,
    ));
  }

  void _networkChanged() {
    final previouslyUnavailable = _lastNetworkAvailability == false;
    _lastNetworkAvailability = _networkAvailability?.value;
    if (previouslyUnavailable && _lastNetworkAvailability == true) {
      unawaited(_recheckAfterReconnect());
    }
  }

  Future<void> _recheckAfterReconnect() async {
    await _request;
    if (_active &&
        _lastNetworkAvailability == true &&
        state.failed &&
        !state.confirmed) {
      await load(accessOnly: true);
    }
  }

  Future<bool> _read() async {
    if (!_active) return false;
    emit((
      post: state.post,
      loading: true,
      confirmed: state.confirmed,
      failed: state.failed && refreshProgress.value,
    ));
    final requestedAt = actions.beginProjection();
    final generation = ++_readGeneration;
    final restoring = state.post == null ? _restore(generation) : null;
    if (_networkAvailability?.value == false) {
      await restoring;
      if (_active) _finishUnavailable(denied: false);
      return false;
    }
    try {
      final received = await actions.repository.getPost(id, actions.account);
      if (!_active || generation != _readGeneration) return false;
      if (received != null) actions.recordProjection(received, requestedAt);
      final post = received == null ? null : actions.visiblePost(received);
      if (post != null) {
        actions.publicationCache.writePost(
          post,
          allowed: () => identical(actions.visiblePost(post), post),
        );
        _updateComments(post, confirmed: true);
      } else {
        actions.publicationCache.removePost(id);
        _discardComments();
      }
      emit((
        post: post,
        loading: false,
        confirmed: post != null,
        failed: false,
      ));
      return post != null;
    } catch (error) {
      if (!_active || generation != _readGeneration) return false;
      final denied =
          error is PostgrestException &&
          const {'PT401', 'PT403', 'PT404', '42501'}.contains(error.code);
      if (denied) {
        actions.publicationCache.removePost(id);
        _discardComments();
      } else {
        await restoring;
        if (!_active) return false;
      }
      _finishUnavailable(denied: denied);
      return false;
    }
  }

  void _finishUnavailable({required bool denied}) {
    final retained = state.post;
    final visible = denied || retained == null
        ? null
        : actions.visiblePost(retained);
    emit((
      post: visible,
      loading: false,
      confirmed: visible != null && state.confirmed,
      failed: !denied,
    ));
  }

  Future<void> _restore(int generation) async {
    final snapshot = await actions.publicationCache.restorePost(id);
    if (snapshot == null ||
        !_active ||
        generation != _readGeneration ||
        !state.loading ||
        state.post != null) {
      return;
    }
    final post = actions.visiblePost(snapshot.post);
    if (post == null) return;
    _snapshotExpiresAt = snapshot.expiresAt;
    actions.publicationCache.rememberPost((
      post: post,
      expiresAt: snapshot.expiresAt,
    ));
    _updateComments(post, confirmed: false);
    emit((post: post, loading: true, confirmed: false, failed: false));
  }

  @override
  Future<void> close() {
    _networkAvailability?.removeListener(_networkChanged);
    unawaited(_accessChanges.cancel());
    _discardComments();
    refreshProgress.dispose();
    return super.close();
  }
}
