import 'dart:async';

import 'package:flutter/foundation.dart' show Listenable;
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:yap_chat/core/services/services.dart';
import 'package:yap_chat/repositories/feed/feed.dart';

import 'feed_inbox_read_cubit.dart';

enum FeedInboxStatus {
  initial,
  refreshing,
  refreshingCached,
  ready,
  refreshFailed,
  retryingHead,
  paging,
  retryingPage,
  pageFailed,
  continuationPaused,
}

typedef FeedInboxState = ({
  List<FeedInboxEntry> entries,
  FeedInboxStatus status,
  String? cursor,
  int recoveryRevision,
});

class FeedInboxCubit extends Cubit<FeedInboxState> {
  FeedInboxCubit({
    required this.repository,
    required this.account,
    required this.isCurrent,
    this.store,
    this.networkAvailable,
    this.readBlockedUsers,
    Listenable? networkChanges,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now,
       super(_initial) {
    reads = FeedInboxReadCubit(
      repository,
      account,
      active: () => active,
      listBusy: () =>
          _opening != null || _refreshing != null || _paging != null,
      clock: _clock,
      networkAvailable: networkAvailable,
      networkChanges: networkChanges,
    );
  }

  static const FeedInboxState _initial = (
    entries: [],
    status: FeedInboxStatus.initial,
    cursor: null,
    recoveryRevision: 0,
  );
  static const _recoveryLifetime = Duration(minutes: 5);
  static const _recoveryPagesPerAttempt = 5;

  final IFeedInboxRepository repository;
  final AccountSessionSnapshot account;
  final bool Function() isCurrent;
  final FeedInboxStore? store;
  final bool? Function()? networkAvailable;
  final Future<Set<String>> Function()? readBlockedUsers;
  final DateTime Function() _clock;
  late final FeedInboxReadCubit reads;
  final _moderationRequests = <String, Future<FeedInboxModerationDetails?>>{};
  Future<void>? _opening, _refreshing, _paging;
  Timer? _expiry;
  _InboxRecovery? _recovery;
  var _revision = 0;
  var _recoveryRevision = 0;
  var _closed = false;
  var _restored = false;

  bool get active => !_closed && !isClosed && isCurrent();

  Future<FeedInboxModerationDetails?> readCachedModeration(String id) async {
    if (!active) return null;
    try {
      return await store?.readModeration(account, id, _clock());
    } catch (_) {
      return null;
    }
  }

  Future<FeedInboxModerationDetails?> refreshModeration(String id) {
    final remote = repository;
    if (!active || remote is! IFeedInboxModerationRepository) {
      return Future.value();
    }
    return _moderationRequests.putIfAbsent(
      id,
      () => _fetchModeration(remote as IFeedInboxModerationRepository, id)
          .whenComplete(() {
            _moderationRequests.remove(id);
          }),
    );
  }

  Future<FeedInboxModerationDetails?> _fetchModeration(
    IFeedInboxModerationRepository remote,
    String id,
  ) async {
    FeedInboxModerationDetails? details;
    try {
      details = await remote.getInboxModeration(id, account);
    } on PostgrestException catch (error) {
      final denied =
          const {
            '42501',
            'PT401',
            'PT403',
            'PT404',
            'PT410',
          }.contains(error.code) ||
          (error.code == 'P0001' &&
              const {
                'account_globally_banned',
                'account_pending_deletion',
              }.contains(error.message));
      if (!denied) rethrow;
    }
    if (!active) return null;
    try {
      await store?.writeModeration(account, id, details, _clock());
    } catch (_) {
      // The confirmed response remains usable if local persistence fails.
    }
    return active ? details : null;
  }

  Future<void> open() {
    if (!active) return Future.value();
    return _opening ??= _restoreAndRefresh().whenComplete(() {
      _opening = null;
      reads.pump();
    });
  }

  Future<void> _restoreAndRefresh() async {
    if (!_restored) {
      _restored = true;
      final revision = _revision;
      try {
        final (snapshot, blocked) = await (
          store?.read(account, _clock()) ?? Future.value(null),
          readBlockedUsers?.call() ?? Future.value(const <String>{}),
        ).wait;
        if (_accept(revision) && snapshot != null) {
          final visible = snapshot
              .where((entry) => !entry.item.involvesAny(blocked))
              .toList();
          _show(visible, FeedInboxStatus.ready, null);
          if (visible.length != snapshot.length) await _persist(revision);
        }
      } catch (_) {
        // Local cache problems leave the online path available.
      }
    }
    if (active) await _refresh(inBackground: true);
  }

  Future<void> refresh({Duration offlineFeedback = Duration.zero}) =>
      _opening ?? _refresh(offlineFeedback: offlineFeedback);

  Future<void> retryHead({required Duration minimumFeedback}) =>
      _opening ??
      _refreshing ??
      (state.status == FeedInboxStatus.refreshFailed
          ? _refresh(offlineFeedback: minimumFeedback, retry: true)
          : Future.value());

  Future<void> _refresh({
    Duration offlineFeedback = Duration.zero,
    bool inBackground = false,
    bool retry = false,
  }) {
    if (!active) return Future.value();
    if (_paging case final paging? when _recovery != null) return paging;
    return _refreshing ??=
        _fetch(
          feedbackDuration: offlineFeedback,
          inBackground: inBackground,
          retryHead: retry,
        ).whenComplete(() {
          _refreshing = null;
          reads.pump();
        });
  }

  /// [viewportRows] lists visible IDs from top to bottom and the minimum
  /// number of rows needed from each ID to fill the rest of the viewport.
  Future<void> loadMore({
    Duration offlineFeedback = Duration.zero,
    Map<String, int> Function()? viewportRows,
  }) {
    final cursor = state.cursor;
    if (!active || _refreshing != null || cursor == null) return Future.value();
    return _paging ??=
        _fetch(
          cursor: cursor,
          feedbackDuration: offlineFeedback,
          viewportRows: viewportRows,
        ).whenComplete(() {
          _paging = null;
          reads.pump();
        });
  }

  Future<void> _fetch({
    String? cursor,
    required Duration feedbackDuration,
    bool inBackground = false,
    bool retryHead = false,
    Map<String, int> Function()? viewportRows,
  }) async {
    final head = cursor == null;
    final revision = head ? ++_revision : _revision;
    final started = _clock();
    final previousStatus = state.status;
    final loading = switch (head) {
      true when retryHead => FeedInboxStatus.retryingHead,
      true when inBackground && state.entries.isNotEmpty =>
        FeedInboxStatus.refreshingCached,
      true => FeedInboxStatus.refreshing,
      false when previousStatus == FeedInboxStatus.pageFailed =>
        FeedInboxStatus.retryingPage,
      false => FeedInboxStatus.paging,
    };
    final feedback = feedbackDuration > Duration.zero
        ? Future<void>.delayed(feedbackDuration)
        : null;
    if (networkAvailable?.call() == false) {
      if (feedback != null) {
        _show(state.entries, loading, state.cursor);
        await feedback;
        if (!_accept(revision)) return;
      }
      final status = switch ((head, state.entries.isEmpty, previousStatus)) {
        (false, _, _) => FeedInboxStatus.pageFailed,
        (true, _, _) when retryHead => FeedInboxStatus.refreshFailed,
        (true, true, _) => FeedInboxStatus.refreshFailed,
        (true, false, FeedInboxStatus.continuationPaused) =>
          FeedInboxStatus.continuationPaused,
        _ => FeedInboxStatus.ready,
      };
      _show(state.entries, status, state.cursor);
      return;
    }
    _show(state.entries, loading, state.cursor);
    try {
      final page = await _readPage(cursor, revision);
      if (!_accept(revision)) return;
      final recovered = page == null
          ? await _recover(revision, viewportRows)
          : null;
      if (feedback != null) await feedback;
      if (!_accept(revision)) return;
      if (page == null && recovered == null) {
        _show(state.entries, FeedInboxStatus.continuationPaused, cursor);
        return;
      }
      final replacing = head || recovered != null;
      final entries = <String, FeedInboxEntry>{
        if (!replacing)
          for (final entry in state.entries) entry.item.id: entry,
      };
      final requestedAt = recovered?.startedAt ?? started;
      final expiresAt = requestedAt.add(FeedInboxStore.offlineLifetime);
      if (replacing) reads.clearPages();
      for (final result in recovered?.pages ?? [page!]) {
        for (final item in result.items) {
          entries.putIfAbsent(
            item.id,
            () => (item: item, expiresAt: expiresAt),
          );
        }
        reads.registerPage(result, entries, requestedAt);
      }
      if (replacing) _recovery = null;
      if (recovered != null) _recoveryRevision++;
      final next = recovered != null ? recovered.next : page!.nextCursor;
      final continuation = next == cursor ? null : next;
      // A filtered page can advance the cursor without moving the scroll extent.
      final paused =
          !replacing &&
          continuation != null &&
          entries.length == state.entries.length;
      _show(
        entries.values,
        paused ? FeedInboxStatus.continuationPaused : FeedInboxStatus.ready,
        continuation,
      );
      await _persist(revision);
    } on PostgrestException catch (error) {
      if (!_accept(revision)) return;
      if (const {'42501', 'PT401', 'PT403'}.contains(error.code)) {
        invalidate((item) => true);
        _fail(true);
        return;
      }
      if (feedback != null) await feedback;
      if (!_accept(revision)) return;
      if (!head && error.code == 'PT410') _recovery = _InboxRecovery(_clock());
      _fail(head);
    } catch (_) {
      if (feedback != null) await feedback;
      if (_accept(revision)) _fail(head);
    }
  }

  Future<FeedInboxPage?> _readPage(String? cursor, int revision) async {
    if (cursor != null && _recovery != null) return null;
    try {
      return await repository.getInbox(account, cursor: cursor);
    } on PostgrestException catch (error) {
      if (cursor == null || error.code != 'PT410' || !_accept(revision)) {
        rethrow;
      }
      _recovery = _InboxRecovery(_clock());
      return null;
    }
  }

  Future<_InboxRecovery?> _recover(
    int revision,
    Map<String, int> Function()? viewportRows,
  ) async {
    final pending = _recovery!;
    final now = _clock();
    final recovery = now.difference(pending.startedAt) < _recoveryLifetime
        ? pending
        : _InboxRecovery(now);
    _recovery = recovery;
    bool needsPage() {
      if (recovery.pages.isEmpty) return true;
      if (recovery.next == null) return false;
      final visible = viewportRows?.call() ?? const <String, int>{};
      // Groups keep their creation order. Find the first surviving row and
      // make sure enough rows follow it to lay out the rest of the viewport.
      for (final entry in visible.entries) {
        if (recovery.positions[entry.key] case final index?) {
          return recovery.positions.length - index < entry.value;
        }
      }
      return visible.isNotEmpty;
    }

    for (var count = 0; needsPage(); count++) {
      if (count == _recoveryPagesPerAttempt ||
          networkAvailable?.call() == false) {
        return null;
      }
      final page = await repository.getInbox(account, cursor: recovery.next);
      if (!_accept(revision)) return null;
      recovery.add(page);
    }
    return recovery;
  }

  void _fail(bool head) => _show(
    state.entries,
    head ? FeedInboxStatus.refreshFailed : FeedInboxStatus.pageFailed,
    state.cursor,
  );

  void invalidate(bool Function(FeedInboxItem) remove) {
    if (!active) return;
    _revision++;
    _recovery = null;
    reads.invalidateAccess();
    _show(
      state.entries.where((entry) => !remove(entry.item)),
      FeedInboxStatus.ready,
      null,
    );
    final snapshots = store;
    if (snapshots != null) {
      unawaited(
        snapshots.redact(account, remove, _clock()).catchError((Object _) {}),
      );
    }
  }

  bool _accept(int revision) => active && revision == _revision;

  Future<void> _persist(int revision) async {
    final entries = state.entries;
    try {
      await store?.write(account, entries, allowed: () => _accept(revision));
    } catch (_) {
      // The freshly verified in-memory page remains usable.
    }
  }

  void _show(
    Iterable<FeedInboxEntry> entries,
    FeedInboxStatus status,
    String? cursor,
  ) {
    final now = _clock();
    if (identical(entries, state.entries) &&
        state.entries.every((entry) => entry.expiresAt.isAfter(now))) {
      emit((
        entries: state.entries,
        status: status,
        cursor: cursor,
        recoveryRevision: _recoveryRevision,
      ));
      return;
    }
    _expiry?.cancel();
    DateTime? earliest;
    final valid = <FeedInboxEntry>[];
    for (final entry in entries) {
      if (!entry.expiresAt.isAfter(now)) continue;
      valid.add(entry);
      if (earliest == null || entry.expiresAt.isBefore(earliest)) {
        earliest = entry.expiresAt;
      }
    }
    if (earliest != null) {
      _expiry = Timer(earliest.difference(now), pruneExpired);
    }
    emit((
      entries: List.unmodifiable(valid),
      status: status,
      cursor: cursor,
      recoveryRevision: _recoveryRevision,
    ));
  }

  void pruneExpired() {
    if (!active ||
        !state.entries.any((entry) => !entry.expiresAt.isAfter(_clock()))) {
      return;
    }
    _show(state.entries, state.status, state.cursor);
    unawaited(_persist(_revision));
  }

  @override
  Future<void> close() async {
    _closed = true;
    _recovery = null;
    _expiry?.cancel();
    await reads.close();
    await super.close();
  }
}

class _InboxRecovery {
  _InboxRecovery(this.startedAt);

  final DateTime startedAt;
  final pages = <FeedInboxPage>[];
  final positions = <String, int>{};
  final _cursors = <String>{};
  String? next;

  void add(FeedInboxPage page) {
    pages.add(page);
    for (final item in page.items) {
      positions.putIfAbsent(item.id, () => positions.length);
    }
    final cursor = page.nextCursor;
    next = cursor != null && _cursors.add(cursor) ? cursor : null;
  }
}
