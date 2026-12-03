import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:yap_chat/core/services/services.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/repositories/feed/feed.dart';

void main() {
  test(
    'only fully presented server pages are acknowledged, one write each',
    () {
      fakeAsync((time) {
        final fixture = _Fixture(time);
        final read = fixture.read;
        final page = _page(['first', 'last']);
        fixture.register(page);
        read.reportPainted(page.items.toSet());
        time.flushMicrotasks();
        expect(fixture.repository.receipts, isEmpty);

        read.setListVisible(true);
        read.reportPainted({page.items.first});
        time.flushMicrotasks();
        expect(fixture.repository.receipts, isEmpty);

        final response = Completer<bool>();
        fixture.repository.ack = (_) => response.future;
        read.reportPainted({page.items.last});
        read.reportPainted(page.items.toSet());
        expect(fixture.repository.receipts, ['receipt']);
        read.setListVisible(false);
        read.setBadgeVisible(true);
        expect(fixture.repository.cursors, isEmpty);
        fixture.repository.summary = (_) async =>
            (unreadCount: 1, nextCursor: null);
        response.complete(true);
        time.flushMicrotasks();
        expect(fixture.repository.receipts, ['receipt']);
        expect(fixture.repository.cursors, [null]);
        expect(read.state, 1); // A newer event can still be unread.
        fixture.close();
      });
    },
  );

  test(
    'summary follows empty scan pages and stops as soon as 99+ is known',
    () {
      fakeAsync((time) {
        final fixture = _Fixture(time);
        fixture.repository.summary = (cursor) async => switch (cursor) {
          null => (unreadCount: 0, nextCursor: 'a'),
          'a' => (unreadCount: 60, nextCursor: 'b'),
          _ => (unreadCount: 44, nextCursor: 'c'),
        };
        fixture.read.setBadgeVisible(true);
        fixture.read.pump();
        time.flushMicrotasks();
        expect(fixture.repository.cursors, [null, 'a', 'b']);
        expect(fixture.read.state, 100);
        fixture.network.value = false;
        fixture.read.setBadgeVisible(false);
        fixture.read.setBadgeVisible(true);
        time.flushMicrotasks();
        expect(fixture.read.state, 100);
        expect(fixture.repository.cursors, hasLength(3));
        fixture.close();
      });
    },
  );

  test(
    'badge scanning reserves quota and cancels pending work when hidden',
    () {
      fakeAsync((time) {
        final fixture = _Fixture(time);
        fixture.repository.summary = (_) async {
          final index = fixture.repository.cursors.length;
          return (unreadCount: 0, nextCursor: 'cursor-$index');
        };
        fixture.listBusy = true;
        fixture.read.setBadgeVisible(true);
        time.flushMicrotasks();
        expect(fixture.repository.cursors, isEmpty);
        fixture.listBusy = false;
        fixture.read.pump();
        time.elapse(const Duration(seconds: 5));
        expect(fixture.repository.cursors, hasLength(10));
        fixture.read.setBadgeVisible(false);
        time.elapse(const Duration(minutes: 1));
        expect(fixture.repository.cursors, hasLength(10));
        fixture.close();
      });
    },
  );

  test(
    'the visible badge refreshes quietly and stops when hidden or offline',
    () {
      fakeAsync((time) {
        final fixture = _Fixture(time);
        final read = fixture.read;
        var unread = 2;
        fixture.repository.summary = (_) async =>
            (unreadCount: unread, nextCursor: null);
        read.setBadgeVisible(true);
        time.flushMicrotasks();
        expect(read.state, 2);

        unread = 3;
        read.setBadgeVisible(false);
        time.elapse(const Duration(seconds: 10));
        read.setBadgeVisible(true);
        time.elapse(const Duration(seconds: 79));
        expect(fixture.repository.cursors, [null]);
        expect(read.state, 2);
        time.elapse(const Duration(seconds: 17));
        expect(fixture.repository.cursors, [null, null]);
        expect(read.state, 3);

        read.setBadgeVisible(false);
        time.elapse(const Duration(minutes: 5));
        expect(fixture.repository.cursors, hasLength(2));
        fixture.network.value = false;
        read.setBadgeVisible(true);
        time.elapse(const Duration(minutes: 5));
        expect(fixture.repository.cursors, hasLength(2));
        expect(read.state, 3);

        unread = 5;
        fixture.network.value = true;
        time.flushMicrotasks();
        expect(fixture.repository.cursors, [null, null, null]);
        expect(read.state, 5);
        time.elapse(const Duration(hours: 1));
        final calls = fixture.repository.cursors.length;
        expect(calls - 3, inInclusiveRange(34, 40));

        fixture.close();
        time.elapse(const Duration(minutes: 5));
        expect(fixture.repository.cursors, hasLength(calls));
        expect(time.pendingTimers, isEmpty);
      });
    },
  );

  test(
    'a scheduled summary yields to list requests and runs once when idle',
    () {
      fakeAsync((time) {
        final fixture = _Fixture(time);
        final read = fixture.read;
        read.setBadgeVisible(true);
        time.flushMicrotasks();
        fixture.listBusy = true;
        time.elapse(const Duration(minutes: 2));
        expect(fixture.repository.cursors, [null]);

        final reply = Completer<FeedInboxUnreadPage>();
        fixture.repository.summary = (_) => reply.future;
        fixture.listBusy = false;
        read.pump();
        read.pump();
        time.elapse(const Duration(minutes: 2));
        expect(fixture.repository.cursors, [null, null]);
        reply.complete((unreadCount: 6, nextCursor: null));
        time.flushMicrotasks();
        expect(read.state, 6);
        fixture.accounts.setAuthenticatedUser('other');
        time.elapse(const Duration(minutes: 2));
        expect(fixture.repository.cursors, [null, null]);
        fixture.close();
      });
    },
  );

  test(
    'a dropped connection discards a partial summary and its late reply',
    () {
      fakeAsync((time) {
        final fixture = _Fixture(time);
        final pending = Completer<FeedInboxUnreadPage>();
        fixture.repository.summary = (_) async =>
            switch (fixture.repository.cursors.length) {
              1 => (unreadCount: 20, nextCursor: 'interrupted'),
              2 => pending.future,
              _ => (unreadCount: 5, nextCursor: null),
            };
        fixture.read.setBadgeVisible(true);
        time.flushMicrotasks();
        fixture.network.value = false;
        fixture.network.value = true;
        expect(fixture.repository.cursors, [null, 'interrupted']);
        pending.complete((unreadCount: 9, nextCursor: null));
        time.flushMicrotasks();
        expect(fixture.repository.cursors, [null, 'interrupted', null]);
        expect(fixture.read.state, 5);
        fixture.close();
      });
    },
  );

  test(
    'a scheduled summary preserves the last count and respects rate limits',
    () {
      fakeAsync((time) {
        final fixture = _Fixture(time);
        fixture.repository.summary = (_) async {
          switch (fixture.repository.cursors.length) {
            case 1:
              return (unreadCount: 2, nextCursor: null);
            case 2:
              throw const PostgrestException(
                message: 'rate limited',
                code: '42901',
              );
            default:
              return (unreadCount: 4, nextCursor: null);
          }
        };
        final read = fixture.read;
        read.setBadgeVisible(true);
        time.elapse(const Duration(seconds: 106));
        expect(fixture.repository.cursors, [null, null]);
        expect(read.state, 2);
        fixture.network.value = false;
        fixture.network.value = true;
        time.elapse(const Duration(seconds: 43));
        expect(fixture.repository.cursors, [null, null]);
        time.elapse(const Duration(seconds: 70));
        expect(fixture.repository.cursors, [null, null, null]);
        expect(read.state, 4);
        fixture.close();
      });
    },
  );

  test('a competing write retries the original receipt only when visible and online', () {
    fakeAsync((time) {
      final fixture = _Fixture(time);
      final page = _page(['first']);
      fixture.register(page);
      fixture.repository.ack = (_) async =>
          fixture.repository.receipts.length > 1;
      fixture.read.setListVisible(true);
      fixture.read.reportPainted(page.items.toSet());
      time.flushMicrotasks();
      expect(fixture.repository.receipts, ['receipt']);
      fixture.read.setListVisible(false);
      time.elapse(const Duration(seconds: 12));
      fixture.network.value = false;
      fixture.read.setListVisible(true);
      time.flushMicrotasks();
      expect(fixture.repository.receipts, ['receipt']);
      fixture.network.value = true;
      time.flushMicrotasks();
      expect(fixture.repository.receipts, ['receipt', 'receipt']);
      fixture.close();
    });
  });

  test('an expired or replaced projection cannot confirm a page', () {
    fakeAsync((time) {
      final fixture = _Fixture(time);
      final page = _page(['row']);
      fixture.register(page);
      fixture.read.setListVisible(true);
      fixture.read.reportPainted(_page(['row']).items.toSet());
      time.flushMicrotasks();
      expect(fixture.repository.receipts, isEmpty);
      time.elapse(const Duration(minutes: 10));
      fixture.read.reportPainted(page.items.toSet());
      time.flushMicrotasks();
      expect(fixture.repository.receipts, isEmpty);
      fixture.close();
    });
  });

  test(
    'old account or revoked projection cannot publish a late badge count',
    () {
      fakeAsync((time) {
        final fixture = _Fixture(time);
        final first = Completer<FeedInboxUnreadPage>();
        final second = Completer<FeedInboxUnreadPage>();
        fixture.repository.summary = (_) =>
            fixture.repository.cursors.length == 1
            ? first.future
            : second.future;
        fixture.read.setBadgeVisible(true);
        fixture.read.invalidateAccess();
        first.complete((unreadCount: 6, nextCursor: null));
        time.flushMicrotasks();
        expect(fixture.read.state, 0);
        expect(fixture.repository.cursors, [null, null]);
        fixture.accounts.setAuthenticatedUser('next');
        second.complete((unreadCount: 7, nextCursor: null));
        time.flushMicrotasks();
        expect(fixture.read.state, 0);
        fixture.close();
      });
    },
  );

  test('an authorization failure clears the count without retrying', () {
    fakeAsync((time) {
      final fixture = _Fixture(time);
      fixture.repository.summary = (_) async =>
          throw const PostgrestException(message: 'unavailable', code: '42501');
      fixture.read.setBadgeVisible(true);
      time.elapse(const Duration(minutes: 2));
      expect(fixture.repository.cursors, [null]);
      expect(fixture.read.state, 0);
      fixture.close();
    });
  });

  test('a slow badge response cannot delay a visible page acknowledgement', () {
    fakeAsync((time) {
      final fixture = _Fixture(time);
      final count = Completer<FeedInboxUnreadPage>();
      fixture.repository.summary = (_) => count.future;
      fixture.read.setBadgeVisible(true);

      final page = _page(['row']);
      fixture.register(page);
      fixture.read.setBadgeVisible(false);
      fixture.read.setListVisible(true);
      fixture.read.reportPainted(page.items.toSet());
      time.flushMicrotasks();
      expect(fixture.repository.receipts, ['receipt']);

      count.complete((unreadCount: 4, nextCursor: 'next'));
      time.flushMicrotasks();
      expect(fixture.repository.cursors, [null]);
      expect(fixture.read.state, 0);
      fixture.close();
    });
  });

  test('the acknowledgement quota also pauses other ready receipts', () {
    fakeAsync((time) {
      final fixture = _Fixture(time);
      final first = _page(['first'], receipt: 'a');
      final second = _page(['second'], receipt: 'b');
      fixture.register(first);
      fixture.register(second);
      fixture.repository.ack = (_) async {
        if (fixture.repository.receipts.length == 1) {
          throw const PostgrestException(
            message: 'rate limited',
            code: '42901',
          );
        }
        return true;
      };
      fixture.read.setListVisible(true);
      fixture.read.reportPainted({...first.items, ...second.items});
      time.elapse(const Duration(seconds: 59));
      expect(fixture.repository.receipts, ['a']);
      time.elapse(const Duration(seconds: 1));
      expect(fixture.repository.receipts, ['a', 'a', 'b']);
      fixture.close();
    });
  });
}

class _Fixture {
  _Fixture(this.time) {
    final account = accounts.capture();
    read = FeedInboxReadCubit(
      repository,
      account,
      active: () => accounts.isCurrent(account),
      listBusy: () => listBusy,
      clock: () => now,
      networkAvailable: () => network.value,
      networkChanges: network,
    );
  }

  final FakeAsync time;
  final accounts = AccountSessionController(initialUserId: 'viewer');
  final repository = _Repository();
  final network = ValueNotifier<bool?>(true);
  bool listBusy = false;
  late final FeedInboxReadCubit read;

  DateTime get now => DateTime.utc(2026, 12, 1).add(time.elapsed);

  void register(FeedInboxPage page) => read.registerPage(page, {
    for (final item in page.items)
      item.id: (item: item, expiresAt: now.add(const Duration(hours: 1))),
  }, now);

  void close() {
    unawaited(read.close());
    network.dispose();
    time.flushMicrotasks();
  }
}

FeedInboxPage _page(List<String> ids, {String receipt = 'receipt'}) =>
    FeedInboxPage.fromJson({
      'items': [
        for (final id in ids)
          {
            'kind': 'post_like',
            'id': id,
            'occurred_at': '2026-12-01T00:00:00Z',
            'unread': true,
            'actors': const [],
            'actor_count': 1,
            'post_id': 'post-$id',
          },
      ],
      'read_receipt': receipt,
      'page_unread_count': ids.length,
    });

class _Repository extends Fake implements IFeedInboxRepository {
  final cursors = <String?>[];
  final receipts = <String>[];
  Future<bool> Function(String) ack = (_) async => true;
  Future<FeedInboxUnreadPage> Function(String?) summary = (_) async =>
      (unreadCount: 0, nextCursor: null);

  @override
  Future<FeedInboxUnreadPage> getInboxUnread(
    AccountSessionSnapshot account, {
    String? cursor,
  }) {
    cursors.add(cursor);
    return summary(cursor);
  }

  @override
  Future<bool> markInboxRead(String receipt, AccountSessionSnapshot account) {
    receipts.add(receipt);
    return ack(receipt);
  }
}
