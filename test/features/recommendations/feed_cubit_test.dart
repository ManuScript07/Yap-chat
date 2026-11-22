import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:yap_chat/core/services/services.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/repositories/feed/feed.dart';

void main() {
  late _Feed feed;
  late AccountSessionController accounts;
  late FeedCubit timeline;
  late DateTime now;

  setUp(() {
    feed = _Feed();
    accounts = AccountSessionController(initialUserId: 'viewer');
    final account = accounts.capture();
    now = DateTime.utc(2026, 11, 13);
    timeline = FeedCubit(
      tab: FeedTab.forYou,
      repository: feed,
      account: account,
      isCurrentAccount: () => accounts.isCurrent(account),
      now: () => now,
    );
  });
  tearDown(() => timeline.close());

  test(
    'blocking an attachment keeps the outer row and unblocking needs a fresh page',
    () async {
      final account = accounts.capture();
      bool isCurrent() => accounts.isCurrent(account);
      final actions = FeedActionsCubit(feed, account, isCurrent);
      final friends = FeedCubit(
        tab: FeedTab.friends,
        repository: feed,
        account: account,
        actions: actions,
        isCurrentAccount: isCurrent,
      );
      addTearDown(actions.close);
      addTearDown(friends.close);
      final original = _locationPost('original');
      final quote = FeedPost(
        id: 'quote',
        authorId: 'another author',
        authorName: 'another author',
        text: 'commentary',
        createdAt: DateTime.utc(2026),
        isRepost: true,
        original: original,
      );
      feed.respond(null, FeedPageResult(posts: [quote, original]));
      await friends.activate();
      expect(friends.state.rows.posts, [quote, original]);

      actions.setBlocked({original.authorId});
      friends.updateBlockedAuthors(actions.state.blocked);
      expect(friends.state.rows.posts.single.id, quote.id);
      expect(friends.state.rows.posts.single.original, isNull);
      expect(friends.state.rows.posts.single.text, quote.text);

      actions.setBlocked({});
      friends.updateBlockedAuthors(actions.state.blocked);
      expect(friends.state.rows.posts.single.original, isNull);
      await friends.refresh(force: true);
      expect(friends.state.rows.posts.first.original, original);
    },
  );

  List<String> ids() => [
    for (var i = 0; i < timeline.state.rows.posts.length; i++)
      timeline.state.rows.posts[i].id,
  ];

  test(
    'nearby rejects expired pagination and needs a newer publication',
    () async {
      final account = accounts.capture();
      final nearby = FeedCubit(
        tab: FeedTab.nearby,
        repository: feed,
        account: account,
        isCurrentAccount: () => accounts.isCurrent(account),
        now: () => now,
      );
      addTearDown(nearby.close);
      feed.respond(null, _page(['initial'], next: '1'));
      feed.responses['1'] = () async => throw FeedFailure.locationRequired;
      await nearby.activate();
      await nearby.loadMore();
      expect(nearby.state.failure, FeedFailure.locationRequired);
      expect(nearby.state.rows.posts.single.id, 'initial');
      nearby.setLocationAllowed(true);
      await nearby.refresh(force: true);
      expect(feed.calls, [null, '1']);
      feed.respond(null, _page(['new']));
      nearby.setLocationAllowed(true, newerPublication: true);
      await nearby.activate();
      expect(nearby.state.failure, isNull);
      expect(nearby.state.rows.posts.single.id, 'initial');
      expect(feed.calls, [null, '1']);
      await nearby.locationUpdated();
      expect(feed.calls, [null, '1', null]);
      expect(nearby.state.rows.posts.single.id, 'new');
    },
  );

  test('location expiry discards a late nearby response', () async {
    final account = accounts.capture();
    final nearby = FeedCubit(
      tab: FeedTab.nearby,
      repository: feed,
      account: account,
      isCurrentAccount: () => accounts.isCurrent(account),
    );
    addTearDown(nearby.close);
    final pending = Completer<FeedPageResult>();
    feed.responses[null] = () => pending.future;
    final initial = nearby.activate();
    await Future<void>.value();
    expect(feed.calls, [null]);
    nearby.setLocationAllowed(false);
    pending.complete(_page(['late']));
    await initial;
    expect(nearby.state.rows.posts, isEmpty);
    expect(nearby.state.failure, FeedFailure.locationRequired);
  });

  test(
    'late nearby pages keep their public order and lose revoked access',
    () async {
      final account = accounts.capture();
      bool isCurrent() => accounts.isCurrent(account);
      final actions = FeedActionsCubit(feed, account, isCurrent);
      final nearby = FeedCubit(
        tab: FeedTab.nearby,
        repository: feed,
        account: account,
        actions: actions,
        isCurrentAccount: isCurrent,
      );
      addTearDown(actions.close);
      addTearDown(nearby.close);
      final retained = _locationPost('retained');
      final restricted = _locationPost('restricted', friendsOnly: true);
      feed.respond(
        null,
        FeedPageResult(
          posts: [retained, restricted],
          nextCursor: (sessionId: 'session', token: '1', position: null),
        ),
      );
      await nearby.activate();
      expect(actions.coordinatesFor(retained), retained.coordinates);
      final tail = Completer<FeedPageResult>();
      feed.responses['1'] = () => tail.future;
      final append = nearby.loadMore();
      await Future<void>.value();
      actions.friendshipRemoved('author');
      nearby.removeInaccessiblePosts();
      expect(nearby.state.rows.posts, [retained]);
      expect(actions.coordinatesFor(retained), isNull);
      final latePublic = _locationPost('late public');
      final lateRestricted = _locationPost(
        'late restricted',
        friendsOnly: true,
      );
      tail.complete(FeedPageResult(posts: [lateRestricted, latePublic]));
      await append;
      expect(nearby.state.rows.posts, [retained, latePublic]);
      expect(actions.coordinatesFor(latePublic), isNull);
      expect(feed.calls, [null, '1']);
    },
  );

  test('follows empty continuations and includes unique final items', () async {
    feed.respond(null, _page(['a'], next: '1'));
    feed.respond('1', _page([], next: '2'));
    feed.respond('2', _page(['a', 'b', 'b']));
    await timeline.activate();
    timeline.toggleExpanded('a');
    final first = timeline.loadMore();
    expect(timeline.loadMore(), same(first));
    await first;
    expect(feed.calls, [null, '1', '2']);
    expect(ids(), ['a', 'b']);
    expect(timeline.state.expandedIds, {'a'});
    expect(timeline.state.canContinue, isFalse);
  });

  test(
    'reopening an old timeline keeps its rows and last successful head',
    () async {
      feed.respond(null, _page(['visible'], next: '1'));
      await timeline.activate();
      final previous = timeline.state;
      expect(previous.headLoadedAt, now);
      now = now.add(const Duration(minutes: 5));

      timeline.deactivate();
      await timeline.activate();
      expect(timeline.state, same(previous));
      expect(feed.calls, [null]);
      expect(timeline.state.canContinue, isTrue);

      feed.respond(null, _page(['new']));
      await timeline.refresh();
      expect(feed.calls, [null, null]);
      expect(ids(), ['new']);
      expect(timeline.state.headLoadedAt, now);
    },
  );

  test(
    'leaving before the first request still allows the next activation to load',
    () async {
      feed.respond(null, _page(['first']));
      final initial = timeline.activate();
      timeline.deactivate();
      await initial;
      expect(feed.calls, isEmpty);

      await timeline.activate();
      expect(feed.calls, [null]);
      expect(ids(), ['first']);
    },
  );

  test(
    'repeated refreshes share one result and never queue another page',
    () async {
      feed.respond(null, _page(['cached']));
      await timeline.activate();
      now = now.add(const Duration(seconds: 3));
      final next = Completer<FeedPageResult>();
      feed.responses[null] = () => next.future;
      final refresh = timeline.refresh();
      for (var i = 0; i < 15; i++) {
        expect(timeline.refresh(), same(refresh));
      }
      expect(ids(), ['cached']);
      next.complete(_page(['fresh']));
      await refresh;
      await timeline.refresh();
      expect(feed.calls, [null, null]);
      expect(ids(), ['fresh']);
      now = now.add(const Duration(seconds: 2));
      feed.respond(null, _page(['next']));
      await timeline.refresh();
      expect(feed.calls, [null, null, null]);
      expect(ids(), ['next']);
    },
  );

  test(
    'retry in an empty feed reloads the head without waiting for cooldown',
    () async {
      feed.responses[null] = () async =>
          throw StateError('network unavailable');
      await timeline.activate();
      expect(ids(), isEmpty);
      expect(timeline.state.failure, isA<StateError>());
      feed.respond(null, _page(['recovered']));
      await timeline.retry();
      expect(feed.calls, [null, null]);
      expect(ids(), ['recovered']);
      expect(timeline.state.failure, isNull);
    },
  );

  test('bounds empty scans and stops cursor cycles', () async {
    feed.respond(null, _page([], next: '1'));
    feed.respond('1', _page([], next: '2'));
    feed.respond('2', _page([], next: '3'));
    feed.respond('3', _page([], next: '1'));
    await timeline.activate();
    expect(feed.calls, [null, '1', '2']);
    expect(timeline.state.canContinue, isTrue);
    await timeline.loadMore();
    expect(feed.calls, [null, '1', '2', '3']);
    expect(timeline.state.canContinue, isFalse);
  });

  test(
    'refresh supersedes a late append and preserves existing rows until success',
    () async {
      final tail = Completer<FeedPageResult>();
      final head = Completer<FeedPageResult>();
      feed.respond(null, _page(['a'], next: '1'));
      feed.responses['1'] = () => tail.future;
      await timeline.activate();
      final append = timeline.loadMore();
      await Future<void>.value();
      feed.responses[null] = () => head.future;
      final refresh = timeline.refresh(force: true);
      expect(ids(), ['a']);
      tail.complete(_page(['late']));
      await append;
      expect(ids(), ['a']);
      head.complete(_page(['new']));
      await refresh;
      expect(ids(), ['new']);
    },
  );

  test(
    'stops an expired continuation and keeps the rows until explicit refresh',
    () async {
      feed.respond(null, _page(['a', 'b'], next: 'old', expiresAt: now));
      await timeline.activate();
      await timeline.loadMore();
      await timeline.retry();
      expect(feed.calls, [null]);
      expect(timeline.state.canContinue, isFalse);
      expect(timeline.state.failure, FeedFailure.sessionExpired);
      expect(ids(), ['a', 'b']);
      feed.respond(null, _page(['new']));
      await timeline.refresh(force: true);
      expect(feed.calls, [null, null]);
      expect(ids(), ['new']);
    },
  );

  test(
    'clears an invalidated session and waits for an explicit empty retry',
    () async {
      feed.respond(null, _page(['a'], next: '1'));
      await timeline.activate();
      feed.responses['1'] = () async => throw FeedFailure.sessionInvalidated;
      await timeline.loadMore();
      expect(ids(), isEmpty);
      expect(feed.calls, [null, '1']);
      expect(timeline.state.failure, FeedFailure.sessionInvalidated);
      feed.respond(null, _page(['b']));
      await timeline.retry();
      expect(feed.calls, [null, '1', null]);
      expect(ids(), ['b']);
    },
  );

  test(
    'inactive and stale accounts cannot start or commit a continuation',
    () async {
      final head = Completer<FeedPageResult>();
      feed.responses[null] = () => head.future;
      await timeline.refresh();
      expect(feed.calls, isEmpty);
      final load = timeline.activate();
      await Future<void>.value();
      accounts.setAuthenticatedUser('other');
      head.complete(_page(['private'], next: '1'));
      await load;
      expect(ids(), isEmpty);
      expect(feed.calls, [null]);
    },
  );

  test('append error keeps rows and retry uses the same cursor', () async {
    feed.respond(null, _page(['a'], next: '1'));
    feed.responses['1'] = () async => throw TimeoutException('test');
    await timeline.activate();
    await timeline.loadMore();
    expect(ids(), ['a']);
    expect(timeline.state.failure, isA<TimeoutException>());
    await timeline.loadMore();
    expect(feed.calls, [null, '1']);
    feed.respond('1', _page(['b']));
    await timeline.loadMore(retry: true);
    expect(feed.calls, [null, '1', '1']);
    expect(ids(), ['a', 'b']);
  });

  test(
    'a failed head scan keeps the visible cursor for a subsequent retry',
    () async {
      feed.respond(null, _page(['a'], next: '1'));
      await timeline.activate();
      feed.respond(null, _page([], next: 'replacement'));
      feed.responses['replacement'] = () async =>
          throw TimeoutException('test');
      await timeline.refresh(force: true);
      expect(ids(), ['a']);
      feed.respond('1', _page(['b']));
      await timeline.retry();
      expect(feed.calls, [null, null, 'replacement', '1']);
      expect(ids(), ['a', 'b']);
      expect(timeline.state.failure, isNull);
    },
  );

  test('populated retry never reloads a feed without a cursor', () async {
    feed.respond(null, _page(['last']));
    await timeline.activate();
    feed.responses[null] = () async => throw TimeoutException('test');
    await timeline.refresh(force: true);
    await timeline.retry();
    expect(feed.calls, [null, null]);
    expect(ids(), ['last']);
  });

  test(
    'a server-expired cursor stops pagination without fetching the head',
    () async {
      feed.respond(null, _page(['cached'], next: '1'));
      await timeline.activate();
      feed.responses['1'] = () async => throw FeedFailure.sessionExpired;
      await timeline.loadMore();
      await timeline.retry();
      expect(feed.calls, [null, '1']);
      expect(ids(), ['cached']);
      expect(timeline.state.canContinue, isFalse);
      expect(timeline.state.failure, FeedFailure.sessionExpired);
    },
  );

  test('blocked authors are filtered from current and future rows', () async {
    feed.respond(null, _page(['a', 'b'], next: '1'));
    feed.respond('1', _page(['a', 'c']));
    await timeline.activate();
    timeline.updateBlockedAuthors({'a'});
    expect(ids(), ['b']);
    await timeline.loadMore();
    expect(ids(), ['b', 'c']);
  });

  test(
    'loading and expanding reuse the rows, and append publishes a snapshot',
    () async {
      final tail = Completer<FeedPageResult>();
      feed.respond(null, _page(['a'], next: '1'));
      feed.responses['1'] = () => tail.future;
      await timeline.activate();
      final head = timeline.state;
      timeline.toggleExpanded('a');
      final expanded = timeline.state;
      final append = timeline.loadMore();
      expect(timeline.state.loading, isTrue);
      expect(timeline.state.rows, same(head.rows));
      expect(head.expandedIds, isEmpty);
      tail.complete(_page(['b']));
      await append;
      expect(ids(), ['a', 'b']);
      expect(head.rows.posts.single.id, 'a');
      expect(timeline.state.expandedIds, same(expanded.expandedIds));
    },
  );

  test('closing the cubit drops pending responses', () async {
    final head = Completer<FeedPageResult>();
    feed.responses[null] = () => head.future;
    final load = timeline.activate();
    await Future<void>.value();
    final state = timeline.state;
    await timeline.close();
    head.complete(_page(['late']));
    await load;
    expect(timeline.state, same(state));
  });
}

FeedPageResult _page(List<String> ids, {String? next, DateTime? expiresAt}) =>
    FeedPageResult(
      posts: [
        for (final id in ids)
          FeedPost(
            id: id,
            authorId: id,
            authorName: id,
            text: id,
            createdAt: DateTime.utc(2026),
          ),
      ],
      expiresAt: expiresAt,
      nextCursor: next == null
          ? null
          : (sessionId: 'session', token: next, position: null),
    );

FeedPost _locationPost(String id, {bool friendsOnly = false}) => FeedPost(
  id: id,
  authorId: 'author',
  authorName: 'author',
  text: id,
  createdAt: DateTime.utc(2026),
  coordinates: (latitude: 1, longitude: 1),
  nearby: true,
  friendsOnly: friendsOnly,
);

class _Feed extends Fake implements IFeedRepository, IFeedPostRepository {
  final calls = <String?>[];
  final responses = <String?, Future<FeedPageResult> Function()>{};

  void respond(String? token, FeedPageResult page) {
    responses[token] = () async => page;
  }

  @override
  Future<FeedPageResult> fetch(
    FeedTab tab, {
    required AccountSessionSnapshot account,
    FeedCursor? cursor,
  }) {
    calls.add(cursor?.token);
    return responses[cursor?.token]!();
  }

  @override
  Future<Uint8List> downloadThumbnail(
    FeedPhoto photo, {
    required FeedPost post,
    required AccountSessionSnapshot account,
    required bool Function() stillNeeded,
  }) async => throw UnimplementedError();
}
