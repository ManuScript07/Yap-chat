import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yap_chat/core/services/services.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/features/recommendations/view/feed_attention_region.dart';
import 'package:yap_chat/features/recommendations/view/feed_post_controls.dart';
import 'package:yap_chat/l10n/app_localizations.dart';
import 'package:yap_chat/repositories/feed/feed.dart';

void main() {
  final now = DateTime.utc(2026, 11, 22);
  final delivery = (
    id: 'receipt',
    expiresAt: now.add(const Duration(minutes: 10)),
  );

  testWidgets(
    'impression waits for a continuous second and precedes dwell and opening',
    (tester) async {
      final source = _AttentionRepository();
      final account = AccountSessionController(
        initialUserId: 'reader',
      ).capture();
      final cubit = FeedAttentionCubit(
        source,
        account,
        () => true,
        now: () => now,
      );
      addTearDown(cubit.close);
      final visit = cubit.visit(delivery, opened: false);
      visit.sample(0, .8);
      visit.sample(500, .7);
      visit.sample(600, .49);
      visit.sample(700, .9);
      visit.sample(1200, .62);
      visit.sample(1699, .65);
      await tester.pump(FeedAttentionCubit.batchDelay);
      expect(source.requests, isEmpty);

      visit.sample(1700, .8);
      visit.stop();
      final detail = cubit.visit(delivery, opened: true);
      detail.sample(1800, 1);
      await tester.pump(FeedAttentionCubit.batchDelay);
      final events = source.requests.single;
      expect(events.map((event) => event.kind), [
        FeedAttentionKind.impression,
        FeedAttentionKind.dwell,
        FeedAttentionKind.openPost,
      ]);
      expect(events.first.visibleFraction, .62);
      expect(cubit.state, {'post': 9});
      expect(source.requests, hasLength(1));
      detail.stop();
    },
  );

  testWidgets(
    'keeps the same retry payload and discards old account responses',
    (tester) async {
      final source = _AttentionRepository()..failNext = true;
      final accounts = AccountSessionController(initialUserId: 'reader');
      final account = accounts.capture();
      final cubit = FeedAttentionCubit(
        source,
        account,
        () => accounts.isCurrent(account),
        now: () => now,
      );
      addTearDown(cubit.close);
      final visit = cubit.visit(delivery, opened: true);
      visit.sample(0, .9);
      visit.sample(500, .9);
      visit.sample(1000, .9);
      await tester.pump(FeedAttentionCubit.batchDelay);
      expect(source.requests, hasLength(1));
      expect(cubit.state, isEmpty);

      final pending = Completer<Map<String, int>>();
      source.pending = pending.future;
      await tester.pump(const Duration(seconds: 4));
      expect(source.requests, hasLength(2));
      expect(
        source.requests.last.map((event) => event.toJson()).toList(),
        source.requests.first.map((event) => event.toJson()).toList(),
      );
      accounts.setAuthenticatedUser('other reader');
      pending.complete({'post': 9});
      await tester.pump();
      expect(cubit.state, isEmpty);
    },
  );

  testWidgets(
    'clips mounted cards to the visible area of the active viewport',
    (tester) async {
      final source = _AttentionRepository();
      final account = AccountSessionController(
        initialUserId: 'reader',
      ).capture();
      final actions = FeedActionsCubit(source, account, () => true);
      addTearDown(() async {
        if (!actions.isClosed) await actions.close();
      });
      final active = ValueNotifier(true);
      addTearDown(active.dispose);
      var covered = 51.0;
      final post = FeedPost(
        id: 'post',
        authorId: 'author',
        authorName: 'author',
        text: '',
        createdAt: now,
        delivery: (
          id: 'mounted',
          expiresAt: DateTime.now().add(const Duration(minutes: 10)),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Center(
            child: SizedBox(
              width: 200,
              height: 200,
              child: ValueListenableBuilder<bool>(
                valueListenable: active,
                builder: (context, visible, child) => FeedAttentionRegion(
                  actions: actions,
                  visible: visible,
                  visibleBounds: (size) =>
                      Rect.fromLTRB(0, covered, size.width, size.height),
                  elapsedMilliseconds: () =>
                      tester.binding.clock.now().millisecondsSinceEpoch,
                  child: child!,
                ),
                child: ListView(
                  children: [
                    FeedAttentionCard(
                      post: post,
                      child: SizedBox(
                        height: 100,
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: FeedPostFooter(
                            post: post,
                            actions: actions,
                            onOpenPost: (_) {},
                            details: false,
                            bottomSpacing: 0,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 200),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      Future<void> sample(int times) async {
        for (var i = 0; i < times; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
      }

      await sample(10);
      expect(source.requests, isEmpty);
      covered = 49;
      await sample(4);
      active.value = false;
      await tester.pump();
      await sample(14);
      expect(source.requests, isEmpty);
      active.value = true;
      await tester.pump();
      await sample(20);
      expect(source.requests.first.first.visibleFraction, closeTo(.51, .001));
      expect(find.text('9'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await actions.close();
    },
  );
}

class _AttentionRepository extends MockFeedRepository
    implements IFeedPostRepository, IFeedAttentionRepository {
  final requests = <List<FeedAttentionEvent>>[];
  bool failNext = false;
  Future<Map<String, int>>? pending;

  @override
  Future<Map<String, int>> recordAttention(
    List<FeedAttentionEvent> events,
    AccountSessionSnapshot account,
  ) async {
    requests.add(events);
    if (failNext) {
      failNext = false;
      throw TimeoutException('test transport');
    }
    return pending ?? {'post': 9};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
