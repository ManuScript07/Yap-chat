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
  paging,
  retryingPage,
  pageFailed,
}

typedef FeedInboxState = ({
  List<FeedInboxEntry> entries,
  FeedInboxStatus status,
  String? cursor,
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
  );

  final IFeedInboxRepository repository;
  final AccountSessionSnapshot account;
  final bool Function() isCurrent;
  final FeedInboxStore? store;
  final bool? Function()? networkAvailable;
  final Future<Set<String>> Function()? readBlockedUsers;
  final DateTime Function() _clock;
  late final FeedInboxReadCubit reads;
  Future<void>? _opening, _refreshing, _paging;
  Timer? _expiry;
  var _revision = 0;
  var _closed = false;
  var _restored = false;

  bool get active => !_closed && !isClosed && isCurrent();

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

  Future<void> _refresh({
    Duration offlineFeedback = Duration.zero,
    bool inBackground = false,
  }) {
    if (!active) return Future.value();
    return _refreshing ??=
        _fetch(
          feedbackDuration: offlineFeedback,
          inBackground: inBackground,
        ).whenComplete(() {
          _refreshing = null;
          reads.pump();
        });
  }

  Future<void> loadMore({Duration offlineFeedback = Duration.zero}) {
    final cursor = state.cursor;
    if (!active || _refreshing != null || cursor == null) return Future.value();
    return _paging ??= _fetch(cursor: cursor, feedbackDuration: offlineFeedback)
        .whenComplete(() {
          _paging = null;
          reads.pump();
        });
  }

  Future<void> _fetch({
    String? cursor,
    required Duration feedbackDuration,
    bool inBackground = false,
  }) async {
    final head = cursor == null;
    final revision = head ? ++_revision : _revision;
    final started = _clock();
    final loading = head
        ? (inBackground && state.entries.isNotEmpty
              ? FeedInboxStatus.refreshingCached
              : FeedInboxStatus.refreshing)
        : (state.status == FeedInboxStatus.pageFailed
              ? FeedInboxStatus.retryingPage
              : FeedInboxStatus.paging);
    final feedback = feedbackDuration > Duration.zero
        ? Future<void>.delayed(feedbackDuration)
        : null;
    if (networkAvailable?.call() == false) {
      if (feedback != null) {
        _show(state.entries, loading, state.cursor);
        await feedback;
        if (!_accept(revision)) return;
      }
      _show(
        state.entries,
        head
            ? (state.entries.isEmpty
                  ? FeedInboxStatus.refreshFailed
                  : FeedInboxStatus.ready)
            : FeedInboxStatus.pageFailed,
        state.cursor,
      );
      return;
    }
    _show(state.entries, loading, state.cursor);
    try {
      final page = await repository.getInbox(account, cursor: cursor);
      if (feedback != null) await feedback;
      if (!_accept(revision)) return;
      final entries = <String, FeedInboxEntry>{
        if (!head)
          for (final entry in state.entries) entry.item.id: entry,
      };
      final expiresAt = started.add(FeedInboxStore.offlineLifetime);
      for (final item in page.items) {
        entries.putIfAbsent(item.id, () => (item: item, expiresAt: expiresAt));
      }
      if (head) reads.clearPages();
      reads.registerPage(page, entries, started);
      _show(
        entries.values,
        FeedInboxStatus.ready,
        page.nextCursor == cursor ? null : page.nextCursor,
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
      if (!head && error.code == 'PT410') {
        await refresh();
      } else {
        _fail(head);
      }
    } catch (_) {
      if (feedback != null) await feedback;
      if (_accept(revision)) _fail(head);
    }
  }

  void _fail(bool head) => _show(
    state.entries,
    head ? FeedInboxStatus.refreshFailed : FeedInboxStatus.pageFailed,
    state.cursor,
  );

  void invalidate(bool Function(FeedInboxItem) remove) {
    if (!active) return;
    _revision++;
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
      emit((entries: state.entries, status: status, cursor: cursor));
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
    emit((entries: List.unmodifiable(valid), status: status, cursor: cursor));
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
    _expiry?.cancel();
    await reads.close();
    await super.close();
  }
}
