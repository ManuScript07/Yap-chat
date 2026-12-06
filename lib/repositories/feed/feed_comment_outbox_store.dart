import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:yap_chat/core/database/database.dart';
import 'package:yap_chat/core/services/services.dart';

import 'feed_post.dart';
import 'feed_comment_projection.dart';
import 'feed_post_snapshot_store.dart';

enum FeedCommentFailure {
  rejected,
  postUnavailable,
  replyUnavailable,
  exhausted,
  retryScheduled,
  unconfirmed;

  bool get canRetry =>
      this == retryScheduled || this == exhausted || this == unconfirmed;
}

typedef FeedCommentDelivery = ({
  AccountSessionSnapshot account,
  String postId,
  FeedCommentCreation? receipt,
  FeedCommentFailure? failure,
});

class FeedCommentOutboxEntry {
  const FeedCommentOutboxEntry({
    required this.id,
    required this.text,
    required this.createdAt,
    this.rootId,
    this.replyToId,
    this.replyTarget,
    this.failure,
    this.confirmedAt,
    this.receipt,
  });

  factory FeedCommentOutboxEntry._fromRow(FeedCommentOperation row) =>
      FeedCommentOutboxEntry(
        id: row.id,
        text: row.body,
        rootId: row.rootId,
        replyToId: row.replyToId,
        replyTarget: _decodeReplyTarget(row.replyTarget),
        createdAt: _fromMicros(row.createdAt),
        failure: FeedCommentFailure.values.asNameMap()[row.failure],
        confirmedAt: row.confirmedAt == null
            ? null
            : _fromMicros(row.confirmedAt!),
        receipt: row.receipt == null ? null : _decodeReceipt(row.receipt!),
      );

  final String id, text;
  final String? rootId;
  final String? replyToId;
  final FeedCommentReplyTarget? replyTarget;
  final DateTime createdAt;
  final DateTime? confirmedAt;
  final FeedCommentFailure? failure;
  final FeedCommentCreation? receipt;

  FeedComment pendingComment(String userId, FeedCommentReplyTarget? mention) =>
      FeedComment(
        id: id,
        rootId: rootId,
        authorId: userId,
        text: text,
        createdAt: createdAt,
        replyTo: mention,
      );
}

class FeedCommentOutboxFull implements Exception {
  const FeedCommentOutboxFull();
}

class FeedCommentOutboxStore {
  FeedCommentOutboxStore(this._db, this._accounts, this._snapshots);

  static const _queueLimit = 100;
  static const _receiptLimit = 100;
  static const _receiptLifetime = Duration(minutes: 5);
  static const _cancelled = 'cancelled';

  final AppDatabase _db;
  final AccountSessionController _accounts;
  final FeedPostSnapshotStore _snapshots;
  $FeedCommentOperationsTable get _table => _db.feedCommentOperations;

  Stream<List<FeedCommentOutboxEntry>> watch(
    AccountSessionSnapshot account,
    String postId,
    DateTime Function() now,
  ) {
    final query = _db.select(_table)
      ..where(
        (row) =>
            row.ownerUserId.equals(account.userId) &
            row.postId.equals(postId) &
            _visible(row),
      )
      ..orderBy([
        (row) => OrderingTerm.asc(row.createdAt),
        (row) => OrderingTerm.asc(row.id),
      ]);
    return query
        .watch()
        .map<List<FeedCommentOutboxEntry>>((rows) {
          if (!_accounts.isCurrent(account)) return const [];
          final oldest = now()
              .subtract(_receiptLifetime)
              .microsecondsSinceEpoch;
          return [
            for (final row in rows)
              if (row.confirmedAt == null || row.confirmedAt! > oldest)
                FeedCommentOutboxEntry._fromRow(row),
          ];
        })
        .distinct(
          (previous, next) =>
              previous.length == next.length &&
              previous.indexed.every((item) {
                final (index, entry) = item;
                final updated = next[index];
                return entry.id == updated.id &&
                    entry.confirmedAt == updated.confirmedAt &&
                    entry.failure == updated.failure;
              }),
        );
  }

  Future<void> enqueue(
    AccountSessionSnapshot account,
    String postId,
    String id,
    String text,
    DateTime now, {
    required String? replyTo,
    required String? rootId,
    required FeedCommentReplyTarget? replyTarget,
  }) => _accounts.commit(
    account,
    () => _db.transaction(() async {
      await (_db.delete(_table)..where(
            (row) =>
                row.ownerUserId.equals(account.userId) &
                row.failure.equals(_cancelled) &
                row.rateLimitedUntil.isSmallerOrEqualValue(
                  now.microsecondsSinceEpoch,
                ),
          ))
          .go();
      final count = _table.id.count();
      final rows =
          await (_db.selectOnly(_table)
                ..addColumns([count])
                ..where(
                  _table.ownerUserId.equals(account.userId) &
                      _table.confirmedAt.isNull() &
                      _visible(_table),
                ))
              .getSingle();
      if (rows.read(count)! >= _queueLimit) throw const FeedCommentOutboxFull();
      _accounts.ensureCurrent(account);
      await _db
          .into(_table)
          .insert(
            FeedCommentOperationsCompanion.insert(
              ownerUserId: account.userId,
              id: id,
              postId: postId,
              body: text,
              replyToId: Value(replyTo),
              replyTarget: Value(
                replyTarget == null
                    ? null
                    : jsonEncode(encodeFeedCommentReplyTarget(replyTarget)),
              ),
              rootId: Value(rootId),
              createdAt: now.microsecondsSinceEpoch,
              nextAttemptAt: Value(now.microsecondsSinceEpoch),
            ),
          );
    }),
  );

  Future<FeedCommentOperation?> next(String owner) =>
      (_db.select(_table)
            ..where(
              (row) =>
                  row.ownerUserId.equals(owner) & row.nextAttemptAt.isNotNull(),
            )
            ..orderBy([
              (row) => OrderingTerm.asc(row.nextAttemptAt),
              (row) => OrderingTerm.asc(row.createdAt),
              (row) => OrderingTerm.asc(row.id),
            ])
            ..limit(1))
          .getSingleOrNull();

  Future<int?> rateLimitedUntil(String owner, DateTime now) async {
    final until = _table.rateLimitedUntil.max();
    final result =
        await (_db.selectOnly(_table)
              ..addColumns([until])
              ..where(
                _table.ownerUserId.equals(owner) &
                    _table.rateLimitedUntil.isBiggerThanValue(
                      now.microsecondsSinceEpoch,
                    ),
              ))
            .getSingle();
    return result.read(until);
  }

  // Persist the attempt before dispatch. Retry and cancel can change the
  // selected row before it is claimed.
  Future<bool> claim(
    AccountSessionSnapshot account,
    FeedCommentOperation operation,
    DateTime next,
  ) => _accounts.commit(account, () async {
    final changed =
        await (_db.update(_table)..where(
              (row) =>
                  _owned(row, account, operation.id) &
                  row.nextAttemptAt.equals(operation.nextAttemptAt!) &
                  row.attempts.equals(operation.attempts) &
                  (operation.failure == null
                      ? row.failure.isNull()
                      : row.failure.equals(operation.failure!)),
            ))
            .write(
              FeedCommentOperationsCompanion(
                attempts: Value(operation.attempts + 1),
                nextAttemptAt: Value(next.microsecondsSinceEpoch),
                rateLimitedUntil: const Value(null),
                failure: const Value(null),
              ),
            );
    return changed != 0;
  });

  // Keep the UUID and a future wake-up durable before making a request. A crash
  // after dispatch can then replay without hammering the RPC on each launch.
  Future<void> defer(
    AccountSessionSnapshot account,
    String id, {
    required int attempts,
    required DateTime? next,
    DateTime? rateLimitedUntil,
    FeedCommentFailure? failure,
    String? unavailablePostId,
  }) => _accounts.commit(account, () async {
    Future<int> update() =>
        (_db.update(_table)..where((row) => _owned(row, account, id))).write(
          FeedCommentOperationsCompanion(
            attempts: Value(attempts),
            nextAttemptAt: Value(next?.microsecondsSinceEpoch),
            rateLimitedUntil: Value(rateLimitedUntil?.microsecondsSinceEpoch),
            failure: Value(failure?.name),
            replyTarget:
                failure == FeedCommentFailure.replyUnavailable ||
                    failure == FeedCommentFailure.postUnavailable
                ? const Value(null)
                : const Value.absent(),
          ),
        );
    if (unavailablePostId == null) {
      await update();
    } else {
      await _db.transaction(() async {
        await update();
        await _snapshots.evictOutboxPost(account.userId, unavailablePostId);
      });
    }
  });

  Future<void> acknowledge(
    AccountSessionSnapshot account,
    FeedCommentOperation operation,
    FeedCommentCreation receipt,
    DateTime now,
  ) => _accounts.commit(
    account,
    () => _db.transaction(() async {
      if (receipt.postCount case final count?) {
        await _snapshots.recordOutboxCount(
          account.userId,
          operation.postId,
          count,
        );
      }
      final owner = _table.ownerUserId.equals(account.userId);
      await (_db.update(
        _table,
      )..where((row) => _owned(row, account, operation.id))).write(
        FeedCommentOperationsCompanion(
          nextAttemptAt: const Value(null),
          failure: const Value(null),
          replyTarget: const Value(null),
          receipt: Value(
            jsonEncode({
              'comment': encodeFeedComment(receipt.comment),
              if (receipt.postCount case final count?) ...{
                'count': count.count,
                'revision': count.revision,
              },
            }),
          ),
          confirmedAt: Value(now.microsecondsSinceEpoch),
        ),
      );
      final newest = _db.selectOnly(_table)
        ..addColumns([_table.id])
        ..where(
          owner &
              _table.confirmedAt.isBiggerThanValue(
                now.subtract(_receiptLifetime).microsecondsSinceEpoch,
              ),
        )
        ..orderBy([
          OrderingTerm.desc(_table.confirmedAt),
          OrderingTerm.desc(_table.id),
        ])
        ..limit(_receiptLimit);
      await (_db.delete(_table)..where(
            (row) =>
                owner &
                row.confirmedAt.isNotNull() &
                row.id.isNotInQuery(newest),
          ))
          .go();
    }),
  );

  Future<void> retryFailed(
    AccountSessionSnapshot account,
    String id,
    FeedCommentFailure failure,
    DateTime now,
  ) => _accounts.commit(account, () async {
    if (!failure.canRetry) return;
    await (_db.update(_table)..where(
          (row) => _owned(row, account, id) & row.failure.equals(failure.name),
        ))
        .write(
          FeedCommentOperationsCompanion(
            attempts: failure == FeedCommentFailure.retryScheduled
                ? const Value.absent()
                : const Value(0),
            nextAttemptAt: failure == FeedCommentFailure.retryScheduled
                ? const Value.absent()
                : Value(now.microsecondsSinceEpoch),
            failure: const Value(null),
          ),
        );
  });

  Future<void> discardFailed(
    AccountSessionSnapshot account,
    String id,
    DateTime now,
  ) => _accounts.commit(
    account,
    () => _db.transaction(() async {
      Expression<bool> failed($FeedCommentOperationsTable row) =>
          _owned(row, account, id) & row.failure.isNotNull() & _visible(row);
      // Only the account cooldown survives a cancellation during a rate limit.
      final affected =
          await (_db.update(_table)..where(
                (row) =>
                    failed(row) &
                    row.rateLimitedUntil.isBiggerThanValue(
                      now.microsecondsSinceEpoch,
                    ),
              ))
              .write(
                const FeedCommentOperationsCompanion(
                  body: Value(''),
                  replyToId: Value(null),
                  replyTarget: Value(null),
                  rootId: Value(null),
                  nextAttemptAt: Value(null),
                  failure: Value(_cancelled),
                ),
              );
      if (affected == 0) {
        await (_db.delete(_table)..where(failed)).go();
      }
    }),
  );

  Future<void> clearUser(String userId) async {
    await (_db.delete(
      _table,
    )..where((row) => row.ownerUserId.equals(userId))).go();
  }

  Expression<bool> _owned(
    $FeedCommentOperationsTable row,
    AccountSessionSnapshot account,
    String id,
  ) => row.ownerUserId.equals(account.userId) & row.id.equals(id);

  Expression<bool> _visible($FeedCommentOperationsTable row) =>
      row.failure.isNull() | row.failure.equals(_cancelled).not();
}

DateTime _fromMicros(int value) =>
    DateTime.fromMicrosecondsSinceEpoch(value, isUtc: true);

FeedCommentReplyTarget? _decodeReplyTarget(String? value) {
  if (value == null) return null;
  try {
    return decodeFeedCommentReplyTarget(jsonDecode(value));
  } on FormatException {
    return null;
  }
}

FeedCommentCreation? _decodeReceipt(String payload) {
  try {
    final json = jsonDecode(payload) as Map<String, dynamic>;
    final comment = decodeFeedComment(json['comment'] as Map<String, dynamic>);
    final count = json['count'];
    final revision = json['revision'];
    return (
      comment: comment,
      postCount: count is int && revision is int
          ? (count: count, revision: revision)
          : null,
    );
  } on FormatException {
    return null;
  } on TypeError {
    return null;
  }
}
