import 'dart:convert';

import 'package:yap_chat/core/database/database.dart';
import 'package:yap_chat/core/services/services.dart';

import 'feed_inbox.dart';
import 'feed_timeline_store.dart';

typedef FeedInboxEntry = ({FeedInboxItem item, DateTime expiresAt});

/// A bounded, account-scoped snapshot. Receipts and continuation tokens are
/// tied to a live server scan and never restored from this store.
class FeedInboxStore {
  FeedInboxStore(this._database, this._accounts);

  static const maximumRows = FeedTimelineStore.maximumRows;
  static const offlineLifetime = FeedTimelineStore.offlineLifetime;
  final AppDatabase _database;
  final AccountSessionController _accounts;

  Future<List<FeedInboxEntry>?> read(
    AccountSessionSnapshot account,
    DateTime now,
  ) async {
    if (!_accounts.isCurrent(account)) return null;
    return _accounts.commit(account, () async {
      final entries = await _read(account.userId);
      if (!_accounts.isCurrent(account) || entries == null) return null;
      final valid = entries
          .where((entry) => entry.expiresAt.isAfter(now))
          .toList();
      if (valid.length != entries.length) await _write(account.userId, valid);
      return _accounts.isCurrent(account) && valid.isNotEmpty
          ? List.unmodifiable(valid)
          : null;
    });
  }

  Future<void> write(
    AccountSessionSnapshot account,
    List<FeedInboxEntry> entries, {
    required bool Function() allowed,
  }) => _accounts.commit(account, () async {
    if (allowed()) await _write(account.userId, entries);
  });

  Future<void> redact(
    AccountSessionSnapshot account,
    bool Function(FeedInboxItem) remove,
    DateTime now,
  ) => _accounts.commit(account, () async {
    final entries = await _read(account.userId);
    if (!_accounts.isCurrent(account) || entries == null) return;
    final visible = [
      for (final entry in entries)
        if (entry.expiresAt.isAfter(now) && !remove(entry.item)) entry,
    ];
    if (visible.length != entries.length) await _write(account.userId, visible);
  });

  Future<List<FeedInboxEntry>?> _read(String userId) async {
    final row = await (_database.select(
      _database.cachedFeedInboxSnapshots,
    )..where((entry) => entry.ownerUserId.equals(userId))).getSingleOrNull();
    if (row == null) return null;
    try {
      final decoded = jsonDecode(row.payload) as List<dynamic>;
      return [
        for (final raw in decoded.take(maximumRows))
          _decode(raw as Map<String, dynamic>),
      ];
    } on Object {
      // A stale or incompatible projection is just a cache miss.
      return null;
    }
  }

  static FeedInboxEntry _decode(Map<String, dynamic> json) => (
    item: FeedInboxItem.fromJson(json['item'] as Map<String, dynamic>),
    expiresAt: DateTime.fromMicrosecondsSinceEpoch(
      json['expires_at'] as int,
      isUtc: true,
    ),
  );

  Future<void> _write(String userId, List<FeedInboxEntry> entries) async {
    if (entries.isEmpty) {
      await clearUser(userId);
      return;
    }
    await _database
        .into(_database.cachedFeedInboxSnapshots)
        .insertOnConflictUpdate(
          CachedFeedInboxSnapshotsCompanion.insert(
            ownerUserId: userId,
            payload: jsonEncode([
              for (final entry in entries.take(maximumRows))
                {
                  'item': entry.item.toJson(),
                  'expires_at': entry.expiresAt.microsecondsSinceEpoch,
                },
            ]),
          ),
        );
  }

  Future<void> clearUser(String userId) async {
    await (_database.delete(
      _database.cachedFeedInboxSnapshots,
    )..where((entry) => entry.ownerUserId.equals(userId))).go();
  }
}
