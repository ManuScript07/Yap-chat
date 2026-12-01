import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yap_chat/core/services/services.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/features/recommendations/view/feed_inbox_page.dart';
import 'package:yap_chat/features/recommendations/view/recommendations_page.dart';
import 'package:yap_chat/l10n/app_localizations.dart';
import 'package:yap_chat/repositories/feed/feed.dart';
import 'package:yap_chat/router/router.dart';
import 'package:yap_chat/router/router.gr.dart';
import 'package:yap_chat/ui/ui.dart';

const _commentId = '976f7987-5ee0-4156-a225-3aff43dd3020';

void main() {
  setUpAll(() {
    AppTextStyles.chatName = const TextStyle(fontWeight: FontWeight.w700);
    AppTextStyles.metadata = const TextStyle(fontSize: 14);
  });

  test('inbox is registered in the authorized stack', () {
    final router = AppRouter();
    addTearDown(router.dispose);
    final gate = router.routes.singleWhere(
      (route) => route.page.name == AuthGateRoute.name,
    );
    expect(
      gate.children!.map((route) => route.page.name),
      contains(FeedInboxRoute.name),
    );
  });

  for (final size in [const Size(320, 600), const Size(600, 320)]) {
    testWidgets('group opens profile and post in the same stack at $size', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final accounts = AccountSessionController(initialUserId: 'viewer');
      final repository = _Feed();
      final scope = FeedAccountScope(accounts, repository);
      addTearDown(scope.dispose);
      final router = RootStackRouter.build(
        routes: [
          NamedRouteDef(
            name: AuthGateRoute.name,
            path: '/',
            builder: (_, _) => const AutoRouter(),
            children: [
              NamedRouteDef(
                name: RecommendationsRoute.name,
                path: '',
                builder: (_, _) => const RecommendationsPage(),
              ),
              NamedRouteDef(
                name: FeedInboxRoute.name,
                path: 'inbox',
                builder: (_, _) => const FeedInboxScreen(),
              ),
              NamedRouteDef(
                name: FeedPostDetailsRoute.name,
                path: 'post/:id',
                builder: (_, data) {
                  final args = data.argsAs<FeedPostDetailsRouteArgs>();
                  return Scaffold(
                    body: Column(
                      children: [
                        Text(args.id),
                        if (args.commentId case final id?) Text(id),
                      ],
                    ),
                  );
                },
              ),
              NamedRouteDef(
                name: ViewedProfileRoute.name,
                path: 'profile',
                builder: (_, data) {
                  final id = data.argsAs<ViewedProfileRouteArgs>().userId;
                  return Scaffold(body: Text('profile $id'));
                },
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MultiRepositoryProvider(
          providers: [
            RepositoryProvider<AccountSessionController>.value(value: accounts),
            RepositoryProvider<FeedAccountScope>.value(value: scope),
            RepositoryProvider<IFeedRepository>.value(value: repository),
          ],
          child: MaterialApp.router(
            routerConfig: router.config(),
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.7)),
              child: child!,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final inboxButton = find.byTooltip('inbox');
      final buttonRect = tester.getRect(inboxButton);
      expect(buttonRect.size, const Size(42, 42));
      expect(find.text('2'), findsOneWidget);
      await tester.tap(inboxButton);
      await tester.pumpAndSettle();
      expect(find.text('liked your comment'), findsOneWidget);
      expect(find.text('and 2 more'), findsOneWidget);
      expect(
        find.text('your comment was hidden for breaking the rules'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('anna'));
      await tester.pumpAndSettle();
      expect(find.text('profile author-1'), findsOneWidget);
      router.innerRouterOf<StackRouter>(AuthGateRoute.name)!.pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('liked your comment'));
      await tester.pumpAndSettle();
      expect(find.text('publication'), findsOneWidget);
      expect(find.text(_commentId), findsOneWidget);
      expect(repository.listCalls, 1);
      expect(repository.receipts, isEmpty);
      expect(repository.summaryCalls, 1);
      expect(tester.takeException(), isNull);

      final stack = router.innerRouterOf<StackRouter>(AuthGateRoute.name)!;
      stack.pop();
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('tail user'),
        140,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      expect(repository.receipts, ['page-receipt']);
      stack.pop();
      await tester.pumpAndSettle();
      expect(find.text('2'), findsNothing);
      expect(tester.getRect(inboxButton), buttonRect);
      expect(repository.summaryCalls, 2);
      await tester.pumpWidget(const SizedBox.shrink());
      scope.dispose();
    });
  }
}

class _Feed extends Fake implements IFeedRepository, IFeedInboxRepository {
  int listCalls = 0;
  int summaryCalls = 0;
  final receipts = <String>[];

  @override
  Future<FeedPageResult> fetch(
    FeedTab tab, {
    required AccountSessionSnapshot account,
    FeedCursor? cursor,
  }) async => const FeedPageResult(posts: []);

  @override
  Future<FeedInboxPage> getInbox(
    AccountSessionSnapshot account, {
    String? cursor,
    int limit = 20,
  }) async {
    listCalls++;
    return FeedInboxPage.fromJson({
      'items': [
        {
          'kind': 'comment_like',
          'id': 'group',
          'post_id': 'publication',
          'comment_id': _commentId,
          'occurred_at': DateTime.now().toIso8601String(),
          'unread': true,
          'actor_count': 4,
          'actors': [
            {'id': 'author-1', 'display_name': 'anna'},
            {'id': 'author-2', 'display_name': 'dmitry with a very long name'},
          ],
        },
        {
          'kind': 'comment_moderated',
          'id': 'moderation',
          'decision_id': 'decision',
          'occurred_at': DateTime.now().toIso8601String(),
          'unread': false,
        },
        for (var index = 0; index < 9; index++)
          {
            'kind': 'post_like',
            'id': 'more-$index',
            'post_id': 'publication-$index',
            'occurred_at': DateTime.now().toIso8601String(),
            'unread': index == 8,
            'actor_count': 1,
            'actors': [
              {
                'id': 'author-$index',
                'display_name': index == 8 ? 'tail user' : 'another user',
              },
            ],
          },
      ],
      'read_receipt': 'page-receipt',
      'page_unread_count': 2,
    });
  }

  @override
  Future<FeedInboxUnreadPage> getInboxUnread(
    AccountSessionSnapshot account, {
    String? cursor,
  }) async {
    summaryCalls++;
    return (unreadCount: receipts.isEmpty ? 2 : 0, nextCursor: null);
  }

  @override
  Future<bool> markInboxRead(
    String receipt,
    AccountSessionSnapshot account,
  ) async {
    receipts.add(receipt);
    return true;
  }
}
