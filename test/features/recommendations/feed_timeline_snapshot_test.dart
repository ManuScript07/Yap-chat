import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yap_chat/core/database/database.dart';
import 'package:yap_chat/core/services/services.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/repositories/feed/feed.dart';

void main() {
  const key = 'recommendations/forYou';
  const profileKey = 'profile/one';
  const cursor = (sessionId: 'session', token: 'page-2', position: null);
  late Directory directory;
  late File file;
  late AppDatabase database;
  late AccountSessionController accounts;
  late FeedTimelineStore store;

  void open() {
    database = AppDatabase.forTesting(NativeDatabase(file));
    store = FeedTimelineStore(database, accounts);
  }

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('yap-feed-timeline-');
    file = File('${directory.path}/cache.sqlite');
    accounts = AccountSessionController(initialUserId: 'owner');
    open();
  });

  tearDown(() async {
    await database.close();
    await file.delete();
    await directory.delete();
  });

  FeedCubit timeline(
    Future<FeedPageResult> Function(FeedCursor?) fetch, {
    FutureOr<FeedTimelineSnapshot?>? cached,
    String source = key,
  }) {
    final account = accounts.capture();
    final cubit = FeedCubit.timeline(
      fetch,
      cacheKey: source,
      account: account,
      repository: MockFeedRepository(),
      cached: cached,
      isCurrentAccount: () => accounts.isCurrent(account),
      store: store,
    );
    addTearDown(cubit.close);
    return cubit;
  }

  Future<FeedTimelineSnapshot?> saved([String source = key]) async =>
      (await store.read(accounts.capture(), {source}))[source];

  test(
    'restores the ordered head and tail before a failing offline read',
    () async {
      final requests = <FeedCursor?>[];
      final initial = timeline((after) async {
        requests.add(after);
        return after == null
            ? FeedPageResult(posts: [_post('one')], nextCursor: cursor)
            : FeedPageResult(posts: [_post('one'), _post('two')]);
      });
      await initial.activate();
      await initial.loadMore();
      expect(requests, [null, cursor]);
      final savedHeadTime = initial.state.headLoadedAt;
      expect(savedHeadTime, isNotNull);
      await accounts.drainCommits();
      await database.close();
      open();

      final response = Completer<FeedPageResult>();
      final restored = timeline((after) {
        requests.add(after);
        return response.future;
      }, cached: saved());
      final published = restored.stream.firstWhere((state) => state.loaded);
      final refresh = restored.activate();
      final cachedState = await published;
      final rows = cachedState.rows.posts;
      expect(cachedState.headLoadedAt, savedHeadTime?.toUtc());
      expect(rows.map((post) => post.id), ['one', 'two']);
      expect(rows.first.delivery, isNull);
      expect(rows.first.coordinates, isNull);
      expect(rows.first.photos.single.thumbnailPath, 'one/thumbnail');
      response.completeError(const SocketException('offline'));
      await refresh;
      expect(restored.state.rows.posts, same(rows));
      expect(restored.state.failure, isA<SocketException>());
      restored.deactivate();
      await restored.activate();
      expect(requests, [null, cursor, null]);
    },
  );

  test(
    'refresh supersedes a pending continuation in memory and on disk',
    () async {
      final pending = Completer<FeedPageResult>();
      var heads = 0;
      final cubit = timeline((after) async {
        if (after != null) return pending.future;
        return ++heads == 1
            ? FeedPageResult(posts: [_post('initial')], nextCursor: cursor)
            : FeedPageResult(posts: [_post('new head')]);
      });
      await cubit.activate();
      final append = cubit.loadMore();
      await Future<void>.value();
      await cubit.refresh(force: true);
      pending.complete(FeedPageResult(posts: [_post('late tail')]));
      await append;
      await accounts.drainCommits();
      expect(cubit.state.rows.posts.single.id, 'new head');
      expect((await saved())!.posts.single.id, 'new head');
    },
  );

  test(
    'expired continuations keep cached rows and retire the saved cursor',
    () async {
      final account = accounts.capture();
      await store.write(account, key, (
        posts: [_post('anchor')],
        cursor: cursor,
        cursorExpiresAt: DateTime.now().subtract(const Duration(seconds: 1)),
        loadedAt: DateTime.now(),
      ), allowed: () => true);
      final requests = <FeedCursor?>[];
      final cubit = timeline((after) async {
        requests.add(after);
        throw const SocketException('offline');
      }, cached: await saved());
      await cubit.activate();
      await cubit.retry();
      await accounts.drainCommits();
      expect(requests, [null]);
      expect(cubit.state.rows.posts.single.id, 'anchor');
      expect(cubit.state.failure, FeedFailure.sessionExpired);
      expect((await saved())!.posts.single.id, 'anchor');
      expect((await saved())!.cursor, isNull);
    },
  );

  test(
    'retry after an empty page persists the resumed tail at the correct cursor',
    () async {
      const afterEmpty = (
        sessionId: 'session',
        token: 'page-3',
        position: null,
      );
      final requests = <FeedCursor?>[];
      final cubit = timeline((after) async {
        requests.add(after);
        if (after == null) {
          return FeedPageResult(posts: [_post('anchor')], nextCursor: cursor);
        }
        if (after == cursor) {
          return const FeedPageResult(posts: [], nextCursor: afterEmpty);
        }
        if (requests.length == 3) throw const SocketException('offline');
        return FeedPageResult(posts: [_post('tail')]);
      });
      await cubit.activate();
      await cubit.loadMore();
      await accounts.drainCommits();
      expect((await saved())!.cursor, afterEmpty);

      await cubit.retry();
      await accounts.drainCommits();
      expect(requests, [null, cursor, afterEmpty, afterEmpty]);
      expect((await saved())!.posts.map((post) => post.id), ['anchor', 'tail']);
      expect((await saved())!.cursor, isNull);
    },
  );

  test(
    'redaction keeps a quote and source keys remain account scoped',
    () async {
      final owner = accounts.capture();
      final original = _post('private', friendsOnly: true);
      for (final source in [key, profileKey]) {
        await store.write(owner, source, (
          posts: [
            _post(source, original: original),
            original,
          ],
          cursor: null,
          cursorExpiresAt: null,
          loadedAt: DateTime.now(),
        ), allowed: () => true);
      }
      await store.redact(
        owner,
        (post) => post.retainVisible((item) => !item.friendsOnly),
      );
      final snapshots = await store.read(owner, {key, profileKey});
      expect(snapshots[key]!.posts.single.id, key);
      expect(snapshots[profileKey]!.posts.single.id, profileKey);
      expect(
        snapshots.values.every((page) => page.posts.single.original == null),
        isTrue,
      );
      store.prepareRecommendations(owner);
      accounts.setAuthenticatedUser('another account');
      expect(await store.takeRecommendations(accounts.capture()), isEmpty);
      expect(await store.read(owner, {key, profileKey}), isEmpty);
      await store.clearUser(owner.userId);
      accounts.setAuthenticatedUser(owner.userId);
      expect(await store.read(accounts.capture(), {key, profileKey}), isEmpty);
    },
  );

  test('migration from version 34 preserves existing post snapshots', () async {
    final owner = accounts.capture();
    final post = _post('details');
    await FeedPostSnapshotStore(database, accounts).write(owner, (
      post: post,
      expiresAt: DateTime.now().add(const Duration(minutes: 5)),
    ), allowed: () => true);
    await database.customStatement('DROP TABLE cached_feed_timeline_rows');
    await database.customStatement('DROP TABLE cached_feed_timelines');
    await database.customStatement('PRAGMA user_version = 34');
    await database.close();
    open();
    expect(await saved(), isNull);
    expect(
      (await FeedPostSnapshotStore(
        database,
        accounts,
      ).read(owner, post.id))?.post.id,
      post.id,
    );
    final cubit = timeline(
      (_) async => FeedPageResult(posts: [_post('after migration')]),
    );
    await cubit.activate();
    await accounts.drainCommits();
    expect((await saved())!.posts.single.id, 'after migration');
  });

  test(
    'a bounded cache skips expired snapshots and drops truncated cursors',
    () async {
      final owner = accounts.capture();
      final now = DateTime.now();
      final limit = FeedTimelineStore.maximumRows;
      await store.write(owner, key, (
        posts: [for (var i = 0; i <= limit; i++) _post('$i')],
        loadedAt: now,
        cursor: cursor,
        cursorExpiresAt: now.add(const Duration(minutes: 5)),
      ), allowed: () => true);
      await store.write(owner, profileKey, (
        posts: [_post('expired')],
        loadedAt: now.subtract(FeedTimelineStore.offlineLifetime),
        cursor: null,
        cursorExpiresAt: null,
      ), allowed: () => true);
      final snapshot = (await saved())!;
      expect(snapshot.posts.length, limit);
      expect(snapshot.posts.last.id, '${limit - 1}');
      expect(snapshot.cursor, isNull);
      expect(await saved(profileKey), isNull);
    },
  );
}

FeedPost _post(String id, {FeedPost? original, bool friendsOnly = false}) =>
    FeedPost(
      id: id,
      authorId: 'author',
      authorName: 'author',
      text: id,
      createdAt: DateTime.utc(2026),
      delivery: (id: 'delivery', expiresAt: DateTime.now()),
      coordinates: (latitude: 1, longitude: 2),
      photos: [FeedPhoto(id: id, thumbnailPath: '$id/thumbnail')],
      isRepost: original != null,
      original: original,
      friendsOnly: friendsOnly,
    );
