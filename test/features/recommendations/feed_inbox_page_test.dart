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
                  final id = data.argsAs<FeedPostDetailsRouteArgs>().id;
                  return Scaffold(body: Text('post $id'));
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
      await tester.tap(find.byTooltip('inbox'));
      await tester.pumpAndSettle();
      expect(find.text('liked your post'), findsOneWidget);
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
      await tester.tap(find.text('liked your post'));
      await tester.pumpAndSettle();
      expect(find.text('post publication'), findsOneWidget);
      expect(repository.listCalls, 1);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox.shrink());
        scope.dispose();
    });
  }
}

class _Feed extends Fake implements IFeedRepository, IFeedInboxRepository {
  int listCalls = 0;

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
          'kind': 'post_like',
          'id': 'group',
          'post_id': 'publication',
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
      ],
      'page_unread_count': 1,
    });
  }
}
