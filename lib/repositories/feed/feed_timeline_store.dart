import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:yap_chat/core/database/database.dart';
import 'package:yap_chat/core/services/services.dart';
import 'package:yap_chat/repositories/blocks/blocks.dart';

import 'feed_post.dart';
import 'feed_post_projection.dart';
import 'feed_repository.dart';

typedef FeedTimelineSnapshot = ({
  List<FeedPost> posts,
  DateTime loadedAt,
  FeedCursor? cursor,
  DateTime? cursorExpiresAt,
});

/// Stores ordered projections for a feed source and its parameters. Content and
/// cursor metadata are committed together, and appending only writes new rows.
class FeedTimelineStore {
  FeedTimelineStore(this._database, this._accounts, {this.blocklist});

  static const maximumRows = 160;
  static const offlineLifetime = Duration(hours: 1);
  static const _maximumTimelines = 12;
  static String recommendationKey(FeedTab tab) => 'recommendations/${tab.name}';
  static final _recommendations = FeedTab.values.map(recommendationKey).toSet();

  final AppDatabase _database;
  final AccountSessionController _accounts;
  final BlocklistCacheDataSource? blocklist;
  ({
    AccountSessionSnapshot account,
    FutureOr<Map<String, FeedTimelineSnapshot>> data,
  })?
  _prepared;

  void prepareRecommendations(AccountSessionSnapshot? account) {
    if (account == null) {
      _prepared = null;
      return;
    }
    final pending = read(account, _recommendations);
    _prepared = (account: account, data: pending);
    unawaited(
      pending.then((data) {
        if (identical(_prepared?.data, pending)) {
          _prepared = _accounts.isCurrent(account)
              ? (account: account, data: data)
              : null;
        }
      }),
    );
  }

  FutureOr<Map<String, FeedTimelineSnapshot>> takeRecommendations(
    AccountSessionSnapshot account,
  ) {
    final prepared = _prepared;
    _prepared = null;
    return prepared != null &&
            prepared.account.userId == account.userId &&
            prepared.account.generation == account.generation &&
            _accounts.isCurrent(account)
        ? prepared.data
        : read(account, _recommendations);
  }

  Future<Map<String, FeedTimelineSnapshot>> read(
    AccountSessionSnapshot account,
    Set<String> keys,
  ) async {
    if (!_accounts.isCurrent(account)) return const {};
    final heads = _database.cachedFeedTimelines;
    final rows = _database.cachedFeedTimelineRows;
    try {
      final (entries, blocked) = await (
        (_database.select(heads).join([
                leftOuterJoin(
                  rows,
                  rows.ownerUserId.equalsExp(heads.ownerUserId) &
                      rows.timelineKey.equalsExp(heads.timelineKey),
                ),
              ])
              ..where(
                heads.ownerUserId.equals(account.userId) &
                    heads.timelineKey.isIn(keys) &
                    heads.loadedAtMicros.isBiggerThanValue(_oldestAllowed),
              )
              ..orderBy([
                OrderingTerm.asc(heads.timelineKey),
                OrderingTerm.asc(rows.position),
              ]))
            .get(),
        blocklist?.read(account.userId) ?? Future.value(null),
      ).wait;
      if (!_accounts.isCurrent(account)) return const {};
      final blockedIds =
          blocked?.users.map((user) => user.id).toSet() ?? const <String>{};
      final snapshots = <String, FeedTimelineSnapshot>{};
      for (final entry in entries) {
        final head = entry.readTable(heads);
        final snapshot = snapshots.putIfAbsent(
          head.timelineKey,
          () => (
            posts: <FeedPost>[],
            loadedAt: _date(head.loadedAtMicros),
            cursor: _cursor(head),
            cursorExpiresAt: _dateOrNull(head.cursorExpiresAtMicros),
          ),
        );
        final row = entry.readTableOrNull(rows);
        final post = row == null ? null : _decode(row.payload);
        final visible = blockedIds.isEmpty
            ? post
            : post?.retainVisible(
                (item) => !blockedIds.contains(item.authorId),
                canShowReposter: (id) => !blockedIds.contains(id),
              );
        if (visible != null) snapshot.posts.add(visible);
      }
      return snapshots;
    } catch (_) {
      // A local cache failure must not block fetching a fresh timeline.
      return const {};
    }
  }

  Future<void> write(
    AccountSessionSnapshot account,
    String key,
    FeedTimelineSnapshot snapshot, {
    required bool Function() allowed,
    FeedCursor? after,
  }) => _accounts.commit(account, () async {
    if (!allowed()) return;
    _discardPrepared(account.userId);
    final heads = _database.cachedFeedTimelines;
    final rows = _database.cachedFeedTimelineRows;
    await _database.transaction(() async {
      final previous = after == null
          ? null
          : await (_database.select(heads)..where(
                  (row) =>
                      row.ownerUserId.equals(account.userId) &
                      row.timelineKey.equals(key),
                ))
                .getSingleOrNull();
      if (after != null && (previous == null || _cursor(previous) != after)) {
        return;
      }
      if (!allowed() || !_accounts.isCurrent(account)) return;
      final position = previous?.nextPosition ?? 0;
      final entries = snapshot.posts
          .take(maximumRows - position)
          .indexed
          .map(
            (entry) => CachedFeedTimelineRowsCompanion.insert(
              ownerUserId: account.userId,
              timelineKey: key,
              position: position + entry.$1,
              payload: jsonEncode(encodeFeedPostSnapshot(entry.$2)),
            ),
          )
          .toList(growable: false);
      final nextPosition = position + entries.length;
      // A cursor beyond the locally retained prefix would skip invisible rows.
      final cursor = nextPosition < maximumRows ? snapshot.cursor : null;
      if (after == null) await _deleteRows(account.userId, [key]);
      await _database.batch((batch) {
        batch.insert(
          heads,
          CachedFeedTimelinesCompanion.insert(
            ownerUserId: account.userId,
            timelineKey: key,
            loadedAtMicros: snapshot.loadedAt.microsecondsSinceEpoch,
            nextPosition: nextPosition,
            sessionId: Value(cursor?.sessionId),
            cursorToken: Value(cursor?.token),
            cursorPosition: Value(cursor?.position),
            cursorExpiresAtMicros: Value(
              snapshot.cursorExpiresAt?.microsecondsSinceEpoch,
            ),
          ),
          mode: InsertMode.insertOrReplace,
        );
        batch.insertAll(rows, entries);
      });
      if (after == null) await _prune(account.userId);
      if (!allowed() || !_accounts.isCurrent(account)) {
        throw const StaleAccountSessionException();
      }
    });
  });

  Future<void> redact(
    AccountSessionSnapshot account,
    FeedPost? Function(FeedPost) visiblePost,
  ) => _accounts.commit(account, () async {
    _discardPrepared(account.userId);
    final rows = _database.cachedFeedTimelineRows;
    await _database.transaction(() async {
      final entries = await (_database.select(
        rows,
      )..where((row) => row.ownerUserId.equals(account.userId))).get();
      await _database.batch((batch) {
        for (final row in entries) {
          final post = _decode(row.payload);
          final visible = post == null ? null : visiblePost(post);
          if (visible == null) {
            batch.delete(rows, row);
          } else if (!identical(post, visible)) {
            batch.replace(
              rows,
              row.copyWith(
                payload: jsonEncode(encodeFeedPostSnapshot(visible)),
              ),
            );
          }
        }
      });
    });
  });

  Future<void> remove(AccountSessionSnapshot account, String key) =>
      _accounts.commit(account, () async {
        _discardPrepared(account.userId);
        await _database.transaction(() => _delete(account.userId, [key]));
      });

  Future<void> clearUser(String userId) async {
    _discardPrepared(userId);
    await _database.transaction(() => _delete(userId, null));
  }

  void _discardPrepared(String userId) {
    if (_prepared?.account.userId == userId) _prepared = null;
  }

  Future<void> _prune(String userId) async {
    final heads = _database.cachedFeedTimelines;
    final keys =
        await (_database.selectOnly(heads)
              ..addColumns([heads.timelineKey, heads.loadedAtMicros])
              ..where(heads.ownerUserId.equals(userId))
              ..orderBy([
                OrderingTerm.desc(heads.loadedAtMicros),
                OrderingTerm.asc(heads.timelineKey),
              ]))
            .get();
    final cutoff = _oldestAllowed;
    await _delete(userId, [
      for (final (i, row) in keys.indexed)
        if (i >= _maximumTimelines || row.read(heads.loadedAtMicros)! <= cutoff)
          row.read(heads.timelineKey)!,
    ]);
  }

  Future<void> _delete(String userId, List<String>? keys) async {
    if (keys?.isEmpty == true) return;
    await _deleteRows(userId, keys);
    await (_database.delete(_database.cachedFeedTimelines)..where(
          (row) =>
              row.ownerUserId.equals(userId) &
              (keys == null
                  ? const Constant(true)
                  : row.timelineKey.isIn(keys)),
        ))
        .go();
  }

  Future<void> _deleteRows(String userId, List<String>? keys) async {
    await (_database.delete(_database.cachedFeedTimelineRows)..where(
          (row) =>
              row.ownerUserId.equals(userId) &
              (keys == null
                  ? const Constant(true)
                  : row.timelineKey.isIn(keys)),
        ))
        .go();
  }

  int get _oldestAllowed =>
      DateTime.now().subtract(offlineLifetime).microsecondsSinceEpoch;

  static FeedPost? _decode(String payload) {
    try {
      return decodeFeedPost(jsonDecode(payload) as Map<String, dynamic>);
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  static FeedCursor? _cursor(CachedFeedTimeline row) => row.sessionId == null
      ? null
      : (
          sessionId: row.sessionId!,
          token: row.cursorToken,
          position: row.cursorPosition,
        );

  static DateTime _date(int micros) =>
      DateTime.fromMicrosecondsSinceEpoch(micros, isUtc: true);

  static DateTime? _dateOrNull(int? micros) =>
      micros == null ? null : _date(micros);
}
