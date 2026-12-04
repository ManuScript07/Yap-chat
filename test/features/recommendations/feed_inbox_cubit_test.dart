import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:yap_chat/core/database/database.dart';
import 'package:yap_chat/core/services/services.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/repositories/feed/feed.dart';

void main() {
  late AccountSessionController accounts;
  late AppDatabase database;
  late FeedInboxStore store;
  late _InboxRepository repository;
  late DateTime now;

  test('Drift adds the inbox table to existing schema version 35', () async {
    final directory = await Directory.systemTemp.createTemp(
      'yap-inbox-schema-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File.fromUri(directory.uri.resolve('cache.sqlite'));
    final previous = AppDatabase.forTesting(NativeDatabase(file));
    try {
      await previous.customStatement('DROP TABLE cached_feed_inbox_snapshots');
      await previous.customStatement(
        'DROP TABLE cached_feed_moderation_details',
      );
      await previous.customStatement('PRAGMA user_version = 35');
    } finally {
      await previous.close();
    }
    final upgraded = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(upgraded.close);
    expect(
      await upgraded.select(upgraded.cachedFeedInboxSnapshots).get(),
      isEmpty,
    );
    expect(
      await upgraded.select(upgraded.cachedFeedModerationDetails).get(),
      isEmpty,
    );
  });

  setUp(() {
    accounts = AccountSessionController(initialUserId: 'owner');
    database = AppDatabase.forTesting(NativeDatabase.memory());
    store = FeedInboxStore(database, accounts);
    repository = _InboxRepository();
    now = DateTime.utc(2026, 12, 1);
    addTearDown(database.close);
  });

  FeedInboxCubit cubit({bool online = true, Set<String> blocked = const {}}) {
    final account = accounts.capture();
    final inbox = FeedInboxCubit(
      repository: repository,
      account: account,
      isCurrent: () => accounts.isCurrent(account),
      store: store,
      networkAvailable: () => online,
      readBlockedUsers: () async => blocked,
      clock: () => now,
    );
    addTearDown(inbox.close);
    return inbox;
  }

  List<String> ids(FeedInboxCubit inbox) =>
      inbox.state.entries.map((entry) => entry.item.id).toList();

  test('moderation restores the approved text after reopening the database offline', () async {
    final directory = await Directory.systemTemp.createTemp('yap-moderation-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File.fromUri(directory.uri.resolve('cache.sqlite'));
    final previous = AppDatabase.forTesting(NativeDatabase(file));
    final account = accounts.capture();
    try {
      await previous.customStatement(
        'DROP TABLE cached_feed_moderation_details',
      );
      await previous.customStatement('PRAGMA user_version = 36');
    } finally {
      await previous.close();
    }

    final online = AppDatabase.forTesting(NativeDatabase(file));
    try {
      final details = _details(now, includeReviewPhoto: true);
      expect(
        details.reviewPhotos.single.thumbnailPath,
        'protected-review-thumb',
      );
      await FeedInboxStore(
        online,
        accounts,
      ).writeModeration(account, 'decision', details, now);
      final row = await online
          .select(online.cachedFeedModerationDetails)
          .getSingle();
      expect(row.payload, contains('protected excerpt'));
      expect(row.payload, contains('protected-review-thumb'));
    } finally {
      await online.close();
    }

    final reopened = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(reopened.close);
    final media = MediaCacheService(
      database: reopened,
      environment: 'moderation-test',
      cacheDirectoryProvider: () async => directory,
      supportDirectoryProvider: () async => directory,
    );
    addTearDown(media.dispose);
    final saved = FeedInboxStore(reopened, accounts, mediaCache: media);
    Future<String> saveThumbnail(String decision) => media.storeBytes(
      ownerUserId: account.userId,
      bucket: FeedInboxStore.moderationMediaCacheBucket,
      storagePath: 'protected-review-thumb',
      mimeType: 'image/jpeg',
      cacheGroup: decision,
      bytes: Uint8List.fromList([1, 2, 3]),
    );
    final expiringFile = File(await saveThumbnail('decision'));
    await saved.writeModeration(
      account,
      'revocable',
      _details(now, includeReviewPhoto: true),
      now,
    );
    final revocableFile = File(await saveThumbnail('revocable'));
    final offlineInbox = FeedInboxCubit(
      repository: repository,
      account: account,
      isCurrent: () => accounts.isCurrent(account),
      store: saved,
      networkAvailable: () => false,
      clock: () => now,
    );
    addTearDown(offlineInbox.close);
    final sheet = FeedInboxModerationCubit(
      inbox: offlineInbox,
      decisionId: 'decision',
    );
    addTearDown(sheet.close);
    await sheet.load();
    expect(sheet.state.status, FeedModerationDetailsStatus.ready);
    expect(sheet.state.details?.reason, FeedModerationReason.spam);
    expect(sheet.state.details?.excerpt, 'protected excerpt');
    expect(sheet.state.details?.author?.id, account.userId);
    expect(sheet.state.details?.formatting.single.style, FeedTextStyle.bold);
    expect(
      sheet.state.details?.reviewPhotos.single.thumbnailPath,
      'protected-review-thumb',
    );
    expect(sheet.state.verified, isFalse);
    expect(repository.moderationCalls, 0);
    expect(await expiringFile.exists(), isTrue);
    await saved.writeModeration(account, 'revocable', null, now);
    expect(await revocableFile.exists(), isFalse);
    expect(
      await saved.readModeration(
        account,
        'decision',
        now.add(FeedInboxStore.offlineLifetime),
      ),
      isNull,
    );
    expect(await expiringFile.exists(), isFalse);
    accounts.setAuthenticatedUser('other');
    expect(await saved.readModeration(account, 'decision', now), isNull);
    expect(
      await saved.readModeration(accounts.capture(), 'decision', now),
      isNull,
    );
    await saved.clearUser(account.userId);
    expect(
      await reopened.select(reopened.cachedFeedModerationDetails).get(),
      isEmpty,
    );
  });

  test('moderation revalidates once, keeps cache on timeout and drops revoked details', () async {
    final inbox = cubit();
    final account = accounts.capture();
    await store.writeModeration(account, 'decision', _details(now), now);
    final delayed = Completer<FeedInboxModerationDetails?>();
    repository.moderation = () => delayed.future;
    final sheet = FeedInboxModerationCubit(
      inbox: inbox,
      decisionId: 'decision',
    );
    addTearDown(sheet.close);
    final cached = sheet.stream.first;
    final opening = sheet.load();
    expect((await cached).details?.state, FeedModerationState.hidden);
    final concurrent = inbox.refreshModeration('decision');
    expect(identical(concurrent, inbox.refreshModeration('decision')), isTrue);
    delayed.complete(_details(now, state: 'restored'));
    await opening;
    expect(repository.moderationCalls, 1);
    expect(sheet.state.details?.state, FeedModerationState.restored);
    expect(
      (await store.readModeration(account, 'decision', now))?.state,
      FeedModerationState.restored,
    );
    repository.moderation = () async =>
        _details(now, state: 'restored', excerpt: null);
    await sheet.load();
    expect(sheet.state.details?.excerpt, isNull);
    expect(
      (await store.readModeration(account, 'decision', now))?.excerpt,
      isNull,
    );
    repository.moderation = () async => throw TimeoutException('test timeout');
    await sheet.load();
    expect(sheet.state.details?.state, FeedModerationState.restored);
    for (final denial in const [
      PostgrestException(message: 'denied', code: 'PT403'),
      PostgrestException(message: 'account_globally_banned', code: 'P0001'),
      PostgrestException(message: 'account_pending_deletion', code: 'P0001'),
    ]) {
      await store.writeModeration(account, 'decision', _details(now), now);
      repository.moderation = () async => throw denial;
      await sheet.load();
      expect(sheet.state.status, FeedModerationDetailsStatus.unavailable);
      expect(await store.readModeration(account, 'decision', now), isNull);
    }
  });

  test(
    'moderation cache respects decision expiry and a late account switch',
    () async {
      final account = accounts.capture();
      final nearExpiry = now.subtract(const Duration(days: 30, minutes: -1));
      await store.writeModeration(account, 'old', _details(nearExpiry), now);
      expect(await store.readModeration(account, 'old', now), isNotNull);
      expect(
        await store.readModeration(
          account,
          'old',
          now.add(const Duration(minutes: 1)),
        ),
        isNull,
      );
      final inbox = cubit();
      final delayed = Completer<FeedInboxModerationDetails?>();
      repository.moderation = () => delayed.future;
      final request = inbox.refreshModeration('late');
      accounts.setAuthenticatedUser('other');
      await store.clearUser(account.userId);
      delayed.complete(_details(now));
      expect(await request, isNull);
      expect(
        await database.select(database.cachedFeedModerationDetails).get(),
        isEmpty,
      );
    },
  );

  test('refresh coalesces and discards an older append response', () async {
    repository.respond = (_) async => _page(['initial'], next: 'a');
    final inbox = cubit();
    await inbox.open();

    final oldPage = Completer<FeedInboxPage>();
    final newHead = Completer<FeedInboxPage>();
    repository.respond = (cursor) =>
        cursor == null ? newHead.future : oldPage.future;
    final append = inbox.loadMore();
    expect(identical(append, inbox.loadMore()), isTrue);
    final refresh = inbox.refresh();
    expect(identical(refresh, inbox.refresh()), isTrue);
    oldPage.complete(_page(['stale'], next: 'b'));
    await append;
    newHead.complete(_page(['fresh']));
    await refresh;

    expect(repository.cursors, [null, 'a', null]);
    expect(ids(inbox), ['fresh']);
    expect(
      (await store.read(accounts.capture(), now))!.single.item.id,
      'fresh',
    );
  });

  test(
    'empty continuation advances once, repeats stay on the current cursor',
    () async {
      repository.respond = (cursor) async => switch (cursor) {
        null => _page(['first'], next: 'a'),
        'a' => _page([], next: 'b'),
        _ => _page(['first', 'last'], next: 'b'),
      };
      final inbox = cubit();
      await inbox.open();
      await inbox.loadMore();
      expect(inbox.state.cursor, 'b');
      expect(ids(inbox), ['first']);
      expect(inbox.state.status, FeedInboxStatus.continuationPaused);
      await inbox.loadMore();
      expect(inbox.state.cursor, isNull);
      expect(ids(inbox), ['first', 'last']);
      expect(repository.cursors, [null, 'a', 'b']);
    },
  );

  test('an expired continuation reloads the head once', () async {
    repository.respond = (cursor) async {
      if (cursor != null) {
        throw const PostgrestException(message: 'expired', code: 'PT410');
      }
      return _page(['head'], next: 'next');
    };
    final inbox = cubit();
    await inbox.open();
    await inbox.loadMore();
    expect(repository.cursors, [null, 'next', null]);
    expect(ids(inbox), ['head']);
  });

  test(
    'recovery pauses at five pages and resumes from the new cursor',
    () async {
      repository.respond = (_) async => _page(['visible'], next: 'expired');
      final inbox = cubit();
      await inbox.open();
      final oldEntries = inbox.state.entries;
      final head = Completer<FeedInboxPage>();
      final requestedHead = Completer<void>();
      repository.respond = (cursor) async {
        switch (cursor) {
          case 'expired':
            throw const PostgrestException(message: 'expired', code: 'PT410');
          case null:
            requestedHead.complete();
            return head.future;
          case 'e':
            return _page(['visible', 'older'], next: 'f');
          case 'f':
            return _page(['last']);
          default:
            return _page([
              cursor,
            ], next: String.fromCharCode(cursor.codeUnitAt(0) + 1));
        }
      };
      Map<String, int> viewportRows() => {'visible': 1};
      final recovery = inbox.loadMore(viewportRows: viewportRows);
      await requestedHead.future;
      expect(identical(inbox.loadMore(), recovery), isTrue);
      expect(identical(inbox.refresh(), recovery), isTrue);
      expect(identical(inbox.state.entries, oldEntries), isTrue);
      head.complete(_page(['new'], next: 'a'));
      await recovery;
      expect(repository.cursors, [null, 'expired', null, 'a', 'b', 'c', 'd']);
      expect(inbox.state.status, FeedInboxStatus.continuationPaused);
      expect(identical(inbox.state.entries, oldEntries), isTrue);

      await inbox.loadMore(viewportRows: viewportRows);
      expect(inbox.state.recoveryRevision, 1);
      expect(inbox.state.cursor, 'f');
      expect(ids(inbox), ['new', 'a', 'b', 'c', 'd', 'visible', 'older']);
      await inbox.loadMore();
      expect(repository.cursors, [
        null,
        'expired',
        null,
        'a',
        'b',
        'c',
        'd',
        'e',
        'f',
      ]);
      expect(ids(inbox).last, 'last');
    },
  );

  test(
    'network failure keeps the old list and retries the fresh cursor',
    () async {
      repository.respond = (_) async => _page(['visible'], next: 'expired');
      final inbox = cubit();
      await inbox.open();
      var fail = true;
      repository.respond = (cursor) async {
        if (cursor == 'expired') {
          throw const PostgrestException(message: 'expired', code: 'PT410');
        }
        if (cursor == null) return _page(['new'], next: 'replacement');
        if (fail) throw const SocketException('network lost');
        return _page(['visible']);
      };
      Map<String, int> viewportRows() => {'visible': 1};
      await inbox.loadMore(viewportRows: viewportRows);
      expect(inbox.state.status, FeedInboxStatus.pageFailed);
      expect(ids(inbox), ['visible']);
      fail = false;
      await inbox.loadMore(viewportRows: viewportRows);
      expect(ids(inbox), ['new', 'visible']);
      expect(repository.cursors, [
        null,
        'expired',
        null,
        'replacement',
        'replacement',
      ]);
    },
  );

  test(
    'changing accounts during recovery discards staged pages and stops reads',
    () async {
      repository.respond = (_) async => _page(['visible'], next: 'expired');
      final inbox = cubit();
      await inbox.open();
      final pending = Completer<FeedInboxPage>();
      final requested = Completer<void>();
      repository.respond = (cursor) async {
        if (cursor == 'expired') {
          throw const PostgrestException(message: 'expired', code: 'PT410');
        }
        if (cursor == null) {
          return _page(['unpublished replacement'], next: 'replacement');
        }
        requested.complete();
        return pending.future;
      };
      final recovery = inbox.loadMore(viewportRows: () => {'visible': 1});
      await requested.future;
      accounts.setAuthenticatedUser('other');
      pending.complete(_page(['private'], next: 'must-not-fetch'));
      await recovery;
      expect(repository.cursors, [null, 'expired', null, 'replacement']);
      expect(ids(inbox), ['visible']);
      expect(inbox.state.recoveryRevision, 0);
      expect(await store.read(accounts.capture(), now), isNull);
    },
  );

  test('offline retry shows refresh feedback without a request', () async {
    final inbox = cubit(online: false);
    await inbox.open();
    final retry = inbox.refresh(
      offlineFeedback: const Duration(milliseconds: 10),
    );
    expect(inbox.state.status, FeedInboxStatus.refreshing);
    expect(identical(retry, inbox.refresh()), isTrue);
    await retry;
    expect(inbox.state.status, FeedInboxStatus.refreshFailed);
    expect(repository.cursors, isEmpty);
  });

  test(
    'reopening refreshes a warm list without showing a refresh gap',
    () async {
      repository.respond = (_) async => _page(['cached'], next: 'older');
      final inbox = cubit();
      await inbox.open();
      final cached = inbox.state.entries;
      final pending = Completer<FeedInboxPage>();
      repository.respond = (_) => pending.future;
      final reopening = inbox.open();
      expect(inbox.state.status, FeedInboxStatus.refreshingCached);
      expect(identical(inbox.state.entries, cached), isTrue);
      expect(identical(inbox.refresh(), reopening), isTrue);
      pending.complete(_page(['fresh']));
      await reopening;
      expect(repository.cursors, [null, null]);
      expect(ids(inbox), ['fresh']);
    },
  );

  test('offline snapshot keeps valid pages, strips signed URLs and skips blocked actors', () async {
    repository.respond = (cursor) async => cursor == null
        ? _page(['old'], next: 'next')
        : _page(['new', 'blocked']);
    final online = cubit();
    await online.open();
    now = now.add(const Duration(minutes: 30));
    await online.loadMore();
    now = now.add(const Duration(minutes: 31));

    final offline = cubit(online: false, blocked: {'author-blocked'});
    await offline.open();
    expect(ids(offline), ['new']);
    expect(offline.state.entries.single.item.actors.single.avatarUrl, isNull);
    expect(offline.state.cursor, isNull);
    expect(repository.cursors, [null, 'next']);
    expect((await store.read(accounts.capture(), now))!.map((e) => e.item.id), [
      'new',
    ]);
  });

  test(
    'access revocation clears cache and defeats a response already in flight',
    () async {
      repository.respond = (_) async => _page(['private', 'public']);
      final inbox = cubit();
      await inbox.open();
      final delayed = Completer<FeedInboxPage>();
      repository.respond = (_) => delayed.future;
      final request = inbox.refresh();
      inbox.invalidate((item) => item.matchesPost('post-private'));
      delayed.complete(_page(['private']));
      await request;
      await accounts.drainCommits();
      expect(ids(inbox), ['public']);
      expect(
        (await store.read(accounts.capture(), now))!.single.item.id,
        'public',
      );
    },
  );

  test(
    'session change prevents a late page from rendering or being written',
    () async {
      final pending = Completer<FeedInboxPage>();
      repository.respond = (_) => pending.future;
      final inbox = cubit();
      final old = accounts.capture();
      final request = inbox.refresh();
      accounts.setAuthenticatedUser('other');
      pending.complete(_page(['private']));
      await request;
      expect(ids(inbox), isEmpty);
      expect(await store.read(old, now), isNull);
      expect(await store.read(accounts.capture(), now), isNull);
      expect(
        await database.select(database.cachedFeedInboxSnapshots).get(),
        isEmpty,
      );
    },
  );

  test(
    'server access denial erases a previously visible offline snapshot',
    () async {
      repository.respond = (_) async => _page(['private']);
      final inbox = cubit();
      await inbox.open();
      repository.respond = (_) async =>
          throw const PostgrestException(message: 'denied', code: '42501');
      await inbox.refresh();
      await accounts.drainCommits();
      expect(ids(inbox), isEmpty);
      expect(inbox.state.status, FeedInboxStatus.refreshFailed);
      expect(await store.read(accounts.capture(), now), isNull);
    },
  );
}

FeedInboxPage _page(List<String> ids, {String? next}) =>
    FeedInboxPage.fromJson({
      'items': [
        for (final id in ids)
          {
            'id': id,
            'kind': 'post_like',
            'occurred_at': '2026-12-01T00:00:00Z',
            'unread': true,
            'actor_count': 1,
            'actors': [
              {
                'id': 'author-$id',
                'avatar_url': 'https://example.test/avatar?token=secret',
              },
            ],
            'post_id': 'post-$id',
          },
      ],
      'next_cursor': next,
      'read_receipt': 'receipt',
      'page_unread_count': ids.length,
    });

FeedInboxModerationDetails _details(
  DateTime time, {
  String state = 'hidden',
  String? excerpt = 'protected excerpt',
  bool includeReviewPhoto = false,
}) => FeedInboxModerationDetails.fromJson({
  'material_id': 'post',
  'material_kind': 'post',
  'reason_code': 'spam',
  'state': state,
  'decided_at': time.toIso8601String(),
  'excerpt': excerpt,
  'author': {'id': 'owner', 'display_name': 'moderated author'},
  if (includeReviewPhoto)
    'review_photos': [
      {
        'id': 'photo',
        'thumbnail_path': 'protected-review-thumb',
        'width': 640,
        'height': 480,
      },
    ],
  if (excerpt != null)
    'formatting': {
      'version': 1,
      'spans': [
        {'start': 0, 'end': 3, 'style': 'bold'},
      ],
    },
});

class _InboxRepository
    implements IFeedInboxRepository, IFeedInboxModerationRepository {
  final cursors = <String?>[];
  late Future<FeedInboxPage> Function(String?) respond;
  Future<FeedInboxModerationDetails?> Function()? moderation;
  int moderationCalls = 0;

  @override
  Future<FeedInboxModerationDetails?> getInboxModeration(
    String decisionId,
    AccountSessionSnapshot account,
  ) {
    moderationCalls++;
    return moderation?.call() ?? Future.value();
  }

  @override
  Future<FeedInboxPage> getInbox(
    AccountSessionSnapshot account, {
    String? cursor,
    int limit = 20,
  }) {
    cursors.add(cursor);
    return respond(cursor);
  }

  @override
  Future<FeedInboxUnreadPage> getInboxUnread(
    AccountSessionSnapshot account, {
    String? cursor,
  }) => throw UnsupportedError('Unread summary is not needed');

  @override
  Future<bool> markInboxRead(String receipt, AccountSessionSnapshot account) =>
      throw UnsupportedError('Read receipt is not needed');
}
