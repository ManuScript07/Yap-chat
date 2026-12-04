import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:yap_chat/core/database/database.dart';
import 'package:yap_chat/core/services/services.dart';

import 'feed_inbox.dart';
import 'feed_timeline_store.dart';

typedef FeedInboxEntry = ({FeedInboxItem item, DateTime expiresAt});

/// A bounded, account-scoped snapshot. Receipts and continuation tokens are
/// tied to a live server scan and never restored from this store.
class FeedInboxStore {
  FeedInboxStore(this._database, this._accounts, {this._mediaCache});

  static const maximumRows = FeedTimelineStore.maximumRows;
  static const offlineLifetime = FeedTimelineStore.offlineLifetime;
  static const moderationMediaCacheBucket = 'feed-moderation';
  static const _maximumModerationCards = 32;
  final AppDatabase _database;
  final AccountSessionController _accounts;
  final MediaCacheService? _mediaCache;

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

  Future<FeedInboxModerationDetails?> readModeration(
    AccountSessionSnapshot account,
    String decisionId,
    DateTime now,
  ) async {
    if (!_accounts.isCurrent(account)) return null;
    final table = _database.cachedFeedModerationDetails;
    final row =
        await (_database.select(table)..where(
              (entry) =>
                  entry.ownerUserId.equals(account.userId) &
                  entry.decisionId.equals(decisionId),
            ))
            .getSingleOrNull();
    if (row == null || !_accounts.isCurrent(account)) return null;
    if (row.expiresAtMicros <= now.microsecondsSinceEpoch) {
      await _accounts.commit(account, () async {
        final expired =
            await (_database.delete(table)..where(
                  (entry) =>
                      entry.ownerUserId.equals(account.userId) &
                      entry.decisionId.equals(decisionId) &
                      entry.expiresAtMicros.isSmallerOrEqualValue(
                        now.microsecondsSinceEpoch,
                      ),
                ))
                .go();
        if (expired != 0) await _evictModerationMedia(account, {decisionId});
      });
      return null;
    }
    try {
      final json = jsonDecode(row.payload) as Map<String, dynamic>;
      return FeedInboxModerationDetails.fromJson(json);
    } on Object {
      return null;
    }
  }

  Future<void> writeModeration(
    AccountSessionSnapshot account,
    String decisionId,
    FeedInboxModerationDetails? details,
    DateTime now,
  ) => _accounts.commit(account, () async {
    final table = _database.cachedFeedModerationDetails;
    final owner = account.userId;
    final serverExpiry = details?.expiresAt ?? now;
    if (details == null || !serverExpiry.isAfter(now)) {
      await (_database.delete(table)..where(
            (row) =>
                row.ownerUserId.equals(owner) &
                row.decisionId.equals(decisionId),
          ))
          .go();
      await _evictModerationMedia(account, {decisionId});
      return;
    }
    final localExpiry = now.add(offlineLifetime);
    final expiresAt = serverExpiry.isBefore(localExpiry)
        ? serverExpiry
        : localExpiry;
    final evicted = await _database.transaction(() async {
      await _database
          .into(table)
          .insertOnConflictUpdate(
            CachedFeedModerationDetailsCompanion.insert(
              ownerUserId: owner,
              decisionId: decisionId,
              payload: jsonEncode(details.toCacheJson()),
              expiresAtMicros: expiresAt.microsecondsSinceEpoch,
            ),
          );
      final older = _database.selectOnly(table)
        ..addColumns([table.decisionId])
        ..where(table.ownerUserId.equals(owner))
        ..orderBy([
          OrderingTerm.desc(table.expiresAtMicros),
          OrderingTerm.asc(table.decisionId),
        ])
        ..limit(-1, offset: _maximumModerationCards);
      final removed =
          await (_database.delete(table)..where(
                (row) =>
                    row.ownerUserId.equals(owner) &
                    (row.expiresAtMicros.isSmallerOrEqualValue(
                          now.microsecondsSinceEpoch,
                        ) |
                        row.decisionId.isInQuery(older)),
              ))
              .goAndReturn();
      return {
        for (final row in removed) row.decisionId,
        if (details.reviewPhotos.isEmpty) decisionId,
      };
    });
    await _evictModerationMedia(account, evicted);
  });

  Future<void> _evictModerationMedia(
    AccountSessionSnapshot account,
    Set<String> decisions,
  ) async {
    if (decisions.isEmpty) return;
    try {
      await _mediaCache?.removeStorageGroups(
        ownerUserId: account.userId,
        bucket: moderationMediaCacheBucket,
        matches: decisions.contains,
      );
    } on Exception {
      // The removed snapshot no longer grants access to the files.
    }
  }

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
      await _clearInbox(userId);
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
    await _database.transaction(() async {
      await _clearInbox(userId);
      await (_database.delete(
        _database.cachedFeedModerationDetails,
      )..where((entry) => entry.ownerUserId.equals(userId))).go();
    });
  }

  Future<void> _clearInbox(String userId) async {
    await (_database.delete(
      _database.cachedFeedInboxSnapshots,
    )..where((entry) => entry.ownerUserId.equals(userId))).go();
  }
}
