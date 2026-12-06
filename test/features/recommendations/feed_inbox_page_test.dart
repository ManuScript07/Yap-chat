import 'dart:async';

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart'
    show PostgrestException, SupabaseClient;
import 'package:yap_chat/core/services/services.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/features/recommendations/view/feed_inbox_page.dart';
import 'package:yap_chat/features/recommendations/view/feed_inbox_row.dart';
import 'package:yap_chat/features/recommendations/view/feed_moderation_photos.dart';
import 'package:yap_chat/features/recommendations/view/feed_screen_header.dart';
import 'package:yap_chat/features/recommendations/view/recommendations_page.dart';
import 'package:yap_chat/l10n/app_localizations.dart';
import 'package:yap_chat/repositories/feed/feed.dart';
import 'package:yap_chat/router/router.dart';
import 'package:yap_chat/router/router.gr.dart';
import 'package:yap_chat/ui/ui.dart';

const _commentId = '976f7987-5ee0-4156-a225-3aff43dd3020';
const _moderatedId = 'db599791-2076-4efb-9882-28c675833478';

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

  test(
    'moderation uses the publication transition in the authorized stack',
    () {
      final router = AppRouter();
      addTearDown(router.dispose);
      final routes = router.routes.single.children!.whereType<CustomRoute>();
      final moderation = routes.singleWhere(
        (route) => route.page.name == FeedInboxModerationRoute.name,
      );
      final publication = routes.singleWhere(
        (route) => route.page.name == FeedPostDetailsRoute.name,
      );
      expect(moderation.type, isA<CustomRouteType>());
      expect(moderation.type, publication.type);
    },
  );

  for (final (size, actorCount, lowerBound) in [
    (const Size(320, 600), 3, false),
    (const Size(600, 320), 3, true),
    (const Size(320, 600), 2, false),
  ]) {
    testWidgets(
      'group with $actorCount avatars fits and preserves navigation at $size',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final accounts = AccountSessionController(initialUserId: 'viewer');
        final repository = _Feed(
          visibleActors: actorCount,
          actorCountIsLowerBound: lowerBound,
        );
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
              RepositoryProvider<AccountSessionController>.value(
                value: accounts,
              ),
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
        final countStyle = tester.widget<Text>(find.text('2')).style!;
        expect(
          countStyle.fontWeight,
          AppTextStyles.navigationBadgeNumber.fontWeight,
        );
        expect(
          countStyle.fontVariations,
          AppTextStyles.navigationBadgeNumber.fontVariations,
        );
        expect(countStyle.fontSize, 11);
        await tester.tap(inboxButton);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(repository.listCalls, 0);
        await tester.pumpAndSettle();
        final more = lowerBound ? '125+' : '${5 - actorCount}';
        final notice = find.textContaining(
          actorCount == 3
              ? 'anna, dmitry with a very long name, eva and $more more commented: nice post'
              : 'anna, dmitry with a very long name and $more more commented: nice post',
          findRichText: true,
        );
        expect(notice, findsOneWidget);
        expect(
          find.textContaining(
            'your comment was hidden for breaking the rules',
            findRichText: true,
          ),
          findsOneWidget,
        );
        final row = find.ancestor(
          of: notice,
          matching: find.byType(FeedInboxRow),
        );
        expect(tester.getRect(row).left, 0);
        expect(tester.getRect(row).right, size.width);
        expect(tester.takeException(), isNull);

        final paragraph = tester.renderObject<RenderParagraph>(notice);
        expect(paragraph.text.toPlainText(), isNot(contains('·')));
        final spans = <TextSpan>[];
        paragraph.text.visitChildren((span) {
          if (span is TextSpan) spans.add(span);
          return true;
        });
        expect(
          spans.singleWhere((span) => span.text == ' commented:').style,
          isNull,
        );
        expect(
          spans.singleWhere((span) => span.text == ' nice post').style?.color,
          Theme.of(tester.element(notice)).colorScheme.onSurfaceVariant,
        );
        final avatars = find.descendant(
          of: row,
          matching: find.byType(UserAvatar),
        );
        expect(avatars, findsNWidgets(actorCount));
        final avatarRects = [
          for (final avatar in avatars.evaluate())
            tester.getRect(find.byWidget(avatar.widget)),
        ]..sort((a, b) => a.left.compareTo(b.left));
        final messageRect = tester.getRect(notice);
        expect(avatarRects.last.right - avatarRects.first.left, 38);
        expect(avatarRects.first.bottom - avatarRects.last.top, 38);
        expect(avatarRects.first.top, greaterThan(avatarRects.last.top));
        expect(messageRect.left, avatarRects.last.right + 8);
        expect(messageRect.top, lessThan(avatarRects.first.bottom));

        await tester.tapAt(avatarRects.last.topRight + const Offset(-4, 4));
        await tester.pumpAndSettle();
        expect(find.text('profile author-$actorCount'), findsOneWidget);
        router.innerRouterOf<StackRouter>(AuthGateRoute.name)!.pop();
        await tester.pumpAndSettle();

        Offset textPoint(int start, int end) => paragraph.localToGlobal(
          paragraph
              .getBoxesForSelection(
                TextSelection(baseOffset: start, extentOffset: end),
              )
              .first
              .toRect()
              .center,
        );
        await tester.tapAt(textPoint(0, 4));
        await tester.pumpAndSettle();
        expect(find.text('profile author-1'), findsOneWidget);
        router.innerRouterOf<StackRouter>(AuthGateRoute.name)!.pop();
        await tester.pumpAndSettle();
        final rowBounds = tester.getRect(row);
        await tester.tapAt(Offset(rowBounds.left + 2, rowBounds.center.dy));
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
          find.text('older'),
          140,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.pumpAndSettle();
        expect(
          tester.getTopLeft(find.text('older')).dy,
          greaterThan(
            tester
                .getBottomLeft(
                  find.textContaining('tail user', findRichText: true),
                )
                .dy,
          ),
        );
        expect(repository.receipts, ['page-receipt']);
        stack.pop();
        await tester.pumpAndSettle();
        expect(find.text('2'), findsNothing);
        expect(tester.getRect(inboxButton), buttonRect);
        expect(repository.summaryCalls, 2);
        await tester.pumpWidget(const SizedBox.shrink());
        scope.dispose();
      },
    );
  }

  testWidgets(
    'page retry stays in the same slot and does not reload the head',
    (tester) async {
      final accounts = AccountSessionController(initialUserId: 'viewer');
      final repository = _Feed(paginated: true);
      var online = true;
      final scope = FeedAccountScope(
        accounts,
        repository,
        networkAvailable: () => online,
      );
      addTearDown(scope.dispose);
      await tester.pumpWidget(
        MultiRepositoryProvider(
          providers: [
            RepositoryProvider<AccountSessionController>.value(value: accounts),
            RepositoryProvider<FeedAccountScope>.value(value: scope),
          ],
          child: const MaterialApp(
            locale: Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: FeedInboxScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final inbox = scope.inboxFor(accounts.capture())!;
      expect(inbox.state.cursor, 'older-cursor');
      expect(find.text('load more'), findsOneWidget);
      final pendingPage = Completer<FeedInboxPage>();
      repository.pendingPage = pendingPage.future;
      final append = inbox.loadMore();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      expect(find.text('load more'), findsNothing);
      final normalProgress = find.descendant(
        of: find.byKey(const ValueKey('inbox_paging')),
        matching: find.byType(PullRefreshIndicator),
      );
      expect(
        tester.widget<PullRefreshIndicator>(normalProgress).spinning,
        true,
      );
      expect(tester.widget<PullRefreshIndicator>(normalProgress).size, 22);
      expect(
        tester.widget<PullRefreshIndicator>(normalProgress).strokeWidth,
        2.5,
      );
      pendingPage.completeError(TimeoutException('test pagination timeout'));
      await append;
      repository.pendingPage = null;
      online = false;
      expect(inbox.state.status, FeedInboxStatus.pageFailed);
      await tester.pumpAndSettle();
      final retry = find.text('try again');
      expect(retry, findsOneWidget);
      final buttonCenter = tester.getCenter(retry, warnIfMissed: true);
      final indicator = find.byKey(
        const ValueKey('feed_footer_retry_indicator'),
      );
      await tester.tap(retry);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 180));
      expect(tester.widget<PullRefreshIndicator>(indicator).opacity, 1);
      expect(tester.getCenter(indicator), buttonCenter);
      expect(repository.cursors, [null, 'older-cursor']);
      await tester.pumpAndSettle();
      online = true;
      await tester.tap(retry);
      await tester.tap(retry);
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(repository.cursors, [null, 'older-cursor', 'older-cursor']);
      expect(inbox.state.entries.first.item.id, 'group');
      expect(inbox.state.entries.last.item.id, 'continued');
      await tester.pumpWidget(const SizedBox.shrink());
      scope.dispose();
    },
  );

  for (final warm in [false, true]) {
    testWidgets(
      'head retry keeps the footer and scroll position (warm=$warm)',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(380, 420));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final accounts = AccountSessionController(initialUserId: 'viewer');
        final repository = _Feed();
        if (!warm) {
          repository.respond = (_) async => throw TimeoutException('test head');
        }
        final scope = FeedAccountScope(accounts, repository);
        addTearDown(scope.dispose);
        await tester.pumpWidget(
          MultiRepositoryProvider(
            providers: [
              RepositoryProvider<AccountSessionController>.value(
                value: accounts,
              ),
              RepositoryProvider<FeedAccountScope>.value(value: scope),
            ],
            child: const MaterialApp(
              locale: Locale('en'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: FeedInboxScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final inbox = scope.inboxFor(accounts.capture())!;
        if (warm) {
          repository.respond = (_) async =>
              throw TimeoutException('test refresh');
          await inbox.refresh();
          await tester.pumpAndSettle();
        }
        final scroll = tester
            .state<ScrollableState>(find.byType(Scrollable))
            .position;
        if (warm) {
          scroll.jumpTo(scroll.maxScrollExtent);
          await tester.pumpAndSettle();
        }
        final offset = scroll.pixels;
        final retry = find.text('try again');
        final center = tester.getCenter(retry);
        final indicator = find.byKey(
          const ValueKey('feed_footer_retry_indicator'),
        );
        final pending = Completer<FeedInboxPage>();
        repository.respond = (_) => pending.future;
        await tester.tap(retry);
        await tester.tap(retry);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(tester.widget<PullRefreshIndicator>(indicator).spinning, isTrue);
        expect(tester.getCenter(indicator), center);
        expect(scroll.pixels, offset);
        expect(
          tester
              .widget<PullRefresh>(find.byType(PullRefresh))
              .showExternalProgress,
          isFalse,
        );
        expect(repository.cursors, [null, if (warm) null, null]);
        if (!warm) {
          await tester.dragFrom(const Offset(190, 160), const Offset(0, 170));
          await tester.pump(const Duration(milliseconds: 350));
          expect(repository.cursors, [null, null]);
        }
        pending.completeError(TimeoutException('test repeat'));
        await tester.pumpAndSettle();
        expect(tester.getCenter(retry), center);
        expect(scroll.pixels, offset);
        await tester.pumpWidget(const SizedBox.shrink());
        scope.dispose();
      },
    );
  }

  testWidgets(
    'older collapses and pull refresh inserts new rows without a jump',
    (tester) async {
      const size = Size(380, 520);
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final accounts = AccountSessionController(initialUserId: 'viewer');
      final repository = _Feed();
      final scope = FeedAccountScope(accounts, repository);
      addTearDown(scope.dispose);
      const ids = ['first', 'second', 'third', 'fourth'];
      repository.respond = (_) async =>
          repository.pageOf(ids, unread: {'first'});
      await tester.pumpWidget(
        MultiRepositoryProvider(
          providers: [
            RepositoryProvider<AccountSessionController>.value(value: accounts),
            RepositoryProvider<FeedAccountScope>.value(value: scope),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(),
            locale: const Locale('en'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const FeedInboxScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final label = find.text('older');
      final second = find.byKey(const ValueKey('second'));
      final before = tester.getTopLeft(second).dy;
      expect(tester.getCenter(label).dx, closeTo(size.width / 2, 0.5));
      final style = tester.widget<Text>(label).style!;
      expect(
        style.color,
        Theme.of(tester.element(label)).colorScheme.onSurface,
      );
      expect(style.fontWeight, FontWeight.w700);
      expect(style.fontSize, 16);

      repository.respond = (_) async => repository.pageOf(ids);
      await scope.inboxFor(accounts.capture())!.open();
      await tester.pump();
      expect(tester.getTopLeft(second).dy, closeTo(before, 0.5));
      await tester.pump(const Duration(milliseconds: 90));
      final during = tester.getTopLeft(second).dy;
      expect(during, lessThan(before));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(second).dy, lessThan(during));
      expect(label, findsNothing);

      final response = Completer<FeedInboxPage>();
      repository.respond = (_) => response.future;
      await tester.timedDragFrom(
        const Offset(180, 160),
        const Offset(0, 250),
        const Duration(milliseconds: 300),
      );
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 250));
      expect(repository.cursors, [null, null, null]);
      final first = find.byKey(const ValueKey('first'));
      final added = find.byKey(
        const ValueKey('new notice'),
        skipOffstage: false,
      );
      final previous = tester.getTopLeft(first).dy;
      final refresh = scope.inboxFor(accounts.capture())!.refresh();
      response.complete(
        repository.pageOf(['new notice', ...ids], unread: {'new notice'}),
      );
      await refresh;
      await tester.pump();
      await tester.pump();
      expect(tester.getTopLeft(first).dy, closeTo(previous, 0.5));
      expect(added, findsOneWidget);
      final initialHeight = tester.getSize(added).height;
      await tester.pump(const Duration(milliseconds: 60));
      final growingHeight = tester.getSize(added).height;
      expect(growingHeight, greaterThan(initialHeight));
      await tester.pumpAndSettle();
      expect(tester.getSize(added).height, greaterThan(growingHeight));
      expect(
        tester.getTopLeft(added).dy,
        lessThan(tester.getTopLeft(first).dy),
      );
      expect(repository.cursors, [null, null, null]);
      await tester.pumpWidget(const SizedBox.shrink());
      scope.dispose();
    },
  );

  testWidgets('cursor recovery keeps the nearest surviving row in place', (
    tester,
  ) async {
    const size = Size(380, 420);
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final accounts = AccountSessionController(initialUserId: 'viewer');
    final repository = _Feed();
    final scope = FeedAccountScope(accounts, repository);
    addTearDown(scope.dispose);
    final original = List.generate(40, (index) => 'row-$index');
    final expired = Completer<FeedInboxPage>();
    final freshHead = Completer<FeedInboxPage>();
    List<String>? freshIds;
    FeedInboxPage freshPage(int index) {
      final ids = freshIds!;
      return repository.pageOf(
        ids.skip(index * 20).take(20),
        next: (index + 1) * 20 < ids.length ? 'fresh-${index + 1}' : null,
      );
    }

    repository.respond = (cursor) async => switch (cursor) {
      null when freshIds == null => repository.pageOf(
        original.take(20),
        next: 'second',
      ),
      null => freshHead.future,
      'second' => repository.pageOf(original.skip(20), next: 'expired'),
      'expired' => expired.future,
      _ => freshPage(int.parse(cursor.substring('fresh-'.length))),
    };
    await tester.pumpWidget(
      MultiRepositoryProvider(
        providers: [
          RepositoryProvider<AccountSessionController>.value(value: accounts),
          RepositoryProvider<FeedAccountScope>.value(value: scope),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: FeedInboxScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final inbox = scope.inboxFor(accounts.capture())!;
    await inbox.loadMore();
    await tester.pumpAndSettle();
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position;
    position.jumpTo(position.maxScrollExtent - 100);
    await tester.pump();
    expect(repository.cursors, [null, 'second', 'expired']);
    expect(find.text('load more'), findsNothing);
    final top = FeedScreenHeader.extentOf(
      tester.element(find.byType(FeedInboxScreen)),
    );
    Finder row(String id) => find.byKey(ValueKey(id));
    final viewport = Rect.fromLTRB(0, top, size.width, size.height);
    final visible = original
        .where(
          (id) =>
              row(id).evaluate().isNotEmpty &&
              tester.getRect(row(id)).overlaps(viewport),
        )
        .take(2)
        .toList();
    expect(visible, hasLength(2));
    final [removed, retained] = visible;
    final originalPosition = tester.getTopLeft(row(retained));
    freshIds = [
      ...List.generate(6, (index) => 'new-$index'),
      ...original.where((id) => id != removed),
      ...List.generate(8, (index) => 'older-$index'),
    ];
    expired.completeError(
      const PostgrestException(message: 'expired', code: 'PT410'),
    );
    await tester.pump();
    expect(repository.cursors, [null, 'second', 'expired', null]);
    expect(tester.getTopLeft(row(retained)), originalPosition);

    freshHead.complete(freshPage(0));
    await tester.pump();
    expect(row(removed), findsNothing);
    expect(
      tester.getTopLeft(row(retained)).dy,
      closeTo(originalPosition.dy, 0.5),
    );
    await tester.pumpAndSettle();
    expect(row(removed), findsNothing);
    expect(
      tester.getTopLeft(row(retained)).dy,
      closeTo(originalPosition.dy, 0.5),
    );
    final visibleRows =
        ((size.height - originalPosition.dy) / FeedInboxRow.minimumHeight)
            .ceil();
    final lastRequiredIndex = freshIds.indexOf(retained) + visibleRows - 1;
    expect(repository.cursors, [
      null,
      'second',
      'expired',
      null,
      for (var index = 1; index <= lastRequiredIndex ~/ 20; index++)
        'fresh-$index',
    ]);
    await tester.pumpWidget(const SizedBox.shrink());
    scope.dispose();
  });

  testWidgets(
    'moderation details load on demand, retry and clear on account change',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(380, 740));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final accounts = AccountSessionController(initialUserId: 'viewer');
      final repository = _Feed();
      var online = true;
      final scope = FeedAccountScope(
        accounts,
        repository,
        networkAvailable: () => online,
      );
      addTearDown(scope.dispose);
      final lateResponse = Completer<FeedInboxModerationDetails?>();
      final retryResponse = Completer<FeedInboxModerationDetails?>();
      repository.moderation = () async => switch (repository.decisions.length) {
        1 => throw TimeoutException('test timeout'),
        2 => retryResponse.future,
        _ => lateResponse.future,
      };

      final router = await _mountModerationInbox(tester, accounts, scope);
      expect(repository.decisions, isEmpty);
      final row = find.byKey(const ValueKey('moderation'));
      await tester.tap(row);
      await tester.tap(row, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(router.current.name, FeedInboxModerationRoute.name);
      expect(repository.decisions, ['decision']);
      expect(find.text('couldn’t load the decision details'), findsOneWidget);

      final screen = find.byKey(const ValueKey('feed-moderation-screen'));
      expect(find.byType(BottomSheet), findsNothing);
      final bounds = tester.getRect(screen);
      final retry = find.text('try again');
      final buttonCenter = tester.getCenter(retry);
      final indicator = find.byKey(
        const ValueKey('feed_footer_retry_indicator'),
      );
      online = false;
      await tester.tap(retry);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 90));
      expect(repository.decisions, ['decision']);
      expect(tester.getRect(screen), bounds);
      expect(tester.getCenter(indicator), buttonCenter);
      expect(tester.widget<PullRefreshIndicator>(indicator).opacity, 1);
      expect(tester.widget<PullRefreshIndicator>(indicator).size, 22);
      expect(tester.widget<PullRefreshIndicator>(indicator).strokeWidth, 2.5);
      expect(retry.hitTestable(), findsNothing);
      await tester.pump(PullRefresh.minimumFeedbackDuration);
      await tester.pumpAndSettle();

      online = true;
      await tester.tap(retry);
      await tester.pump();
      expect(repository.decisions, ['decision', 'decision']);
      expect(tester.getRect(screen), bounds);
      retryResponse.complete(_moderationDetails('the identified post'));
      await tester.pump(PullRefresh.minimumFeedbackDuration);
      await tester.pumpAndSettle();
      expect(repository.decisions, ['decision', 'decision']);
      expect(find.text('deleted post'), findsOneWidget);
      expect(find.text('moderated author'), findsOneWidget);
      expect(find.text('the identified post'), findsOneWidget);
      expect(find.text('removed'), findsOneWidget);
      final identifier = find.text(_moderatedId);
      expect(identifier, findsOneWidget);
      final body = tester.widget<Text>(find.text('the identified post'));
      final first = (body.textSpan! as TextSpan).children!.first as TextSpan;
      expect(first.text, 'the');
      expect(first.style?.fontWeight, FontWeight.bold);

      final messages = <MethodCall>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        messages.add(call);
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.longPress(identifier);
      await tester.pumpAndSettle();
      expect(
        messages.where(
          (call) =>
              call.method == 'Clipboard.setData' ||
              call.method == 'HapticFeedback.vibrate',
        ),
        [
          isMethodCall('Clipboard.setData', arguments: {'text': _moderatedId}),
          isMethodCall(
            'HapticFeedback.vibrate',
            arguments: 'HapticFeedbackType.selectionClick',
          ),
        ],
      );
      expect(find.byType(SnackBar), findsNothing);
      expect(repository.decisions, hasLength(2));

      await tester.binding.setSurfaceSize(const Size(740, 380));
      await tester.pumpAndSettle();
      expect(tester.getCenter(find.text('deleted post')).dx, closeTo(370, 1));
      expect(find.text('the identified post'), findsOneWidget);
      expect(repository.decisions, hasLength(2));

      await tester.tap(
        find.descendant(of: screen, matching: find.byType(Tooltip)),
      );
      await tester.pumpAndSettle();
      expect(router.current.name, FeedInboxRoute.name);
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pump();
      expect(repository.decisions, ['decision', 'decision', 'decision']);
      expect(find.text('the identified post'), findsNothing);
      accounts.setAuthenticatedUser('other');
      lateResponse.complete(_moderationDetails('late protected text'));
      await tester.pumpAndSettle();
      expect(find.text('late protected text'), findsNothing);
      expect(find.text('decision details are unavailable'), findsOneWidget);
      expect(repository.decisions, hasLength(3));
      await tester.pumpWidget(const SizedBox.shrink());
      scope.dispose();
    },
  );

  testWidgets('review photos scroll edge to edge and keep the decision scope', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(380, 740);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final accounts = AccountSessionController(initialUserId: 'viewer');
    final repository = _Feed()
      ..moderation = () async =>
          _moderationDetails('hidden material', hiddenWithPhoto: true);
    final scope = FeedAccountScope(accounts, repository);
    addTearDown(scope.dispose);
    await _mountModerationInbox(tester, accounts, scope);
    expect(repository.reviewThumbnails, isEmpty);
    await tester.tap(find.byKey(const ValueKey('moderation')));
    await tester.pumpAndSettle();
    expect(find.byType(FeedModerationPhotos), findsOneWidget);
    expect(find.text('hidden material'), findsOneWidget);
    expect(repository.reviewThumbnails, [
      ('review-thumbnail.jpg', 'decision', 'viewer'),
      ('review-thumbnail-2.jpg', 'decision', 'viewer'),
    ]);
    final photos = find.byType(FeedModerationPhotos);
    final strip = find.descendant(of: photos, matching: find.byType(ListView));
    final scroller = find.descendant(
      of: strip,
      matching: find.byType(Scrollable),
    );
    expect(tester.getRect(strip).left, 0);
    expect(tester.getRect(strip).right, 380);
    expect(tester.getTopLeft(find.text('hidden material')).dx, greaterThan(0));
    await tester.drag(strip, const Offset(-100, 0));
    await tester.pumpAndSettle();
    expect(
      tester.state<ScrollableState>(scroller).position.pixels,
      greaterThan(0),
    );

    tester.view.physicalSize = const Size(740, 380);
    await tester.pumpAndSettle();
    expect(tester.getRect(strip).left, 0);
    expect(tester.getRect(strip).right, 740);
    expect(repository.reviewThumbnails, hasLength(2));
    accounts.setAuthenticatedUser('other');
    await tester.pumpAndSettle();
    expect(find.byType(FeedModerationPhotos), findsNothing);
    expect(repository.reviewThumbnails, hasLength(2));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final slow in [false, true]) {
    testWidgets(
      'opening progress appears only while the result is slow=$slow',
      (tester) async {
        final accounts = AccountSessionController(initialUserId: 'viewer');
        final response = Completer<FeedInboxModerationDetails?>();
        final repository = _Feed()..moderation = () => response.future;
        final scope = FeedAccountScope(accounts, repository);
        addTearDown(scope.dispose);
        await _mountModerationInbox(tester, accounts, scope);
        await tester.tap(find.byKey(const ValueKey('moderation')));
        await tester.pump();

        final screen = find.byKey(const ValueKey('feed-moderation-screen'));
        final progress = find.descendant(
          of: screen,
          matching: find.byType(PullRefreshIndicator),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(progress, findsNothing);
        if (slow) {
          await tester.pump(const Duration(milliseconds: 200));
          expect(progress, findsOneWidget);
        }

        response.complete(_moderationDetails('the decision'));
        await tester.pump();
        expect(find.text('the decision'), findsOneWidget);
        expect(progress, findsNothing);
        await tester.pumpAndSettle();
        expect(progress, findsNothing);
        expect(repository.decisions, ['decision']);
        await tester.pumpWidget(const SizedBox.shrink());
        scope.dispose();
      },
    );
  }

  testWidgets('a Russian comment title stays centered with asymmetric insets', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final accounts = AccountSessionController(initialUserId: 'viewer');
    final repository = _Feed()
      ..moderation = () async =>
          _moderationDetails('комментарий автора', materialKind: 'comment');
    final scope = FeedAccountScope(accounts, repository);
    addTearDown(scope.dispose);
    final router = await _mountModerationInbox(
      tester,
      accounts,
      scope,
      locale: const Locale('ru'),
    );

    unawaited(router.push<void>(FeedInboxModerationRoute()));
    await tester.pumpAndSettle();
    expect(repository.decisions, isEmpty);
    expect(find.text('комментарий автора'), findsNothing);
    await router.maybePop();
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('moderation')));
    await tester.pumpAndSettle();
    final title = find.text('удалённый комментарий');
    final box = tester.renderObject<RenderParagraph>(title);
    expect(box.maxLines, 1);
    expect(box.didExceedMaxLines, isFalse);
    final back = find.descendant(
      of: find.byType(FeedScreenHeader),
      matching: find.byType(Tooltip),
    );
    expect(tester.getRect(title).left, greaterThan(tester.getRect(back).right));
    expect(tester.getCenter(title).dx, closeTo(160, 1));

    tester.view.physicalSize = const Size(740, 380);
    tester.view.padding = const FakeViewPadding(left: 55, right: 10);
    addTearDown(tester.view.resetPadding);
    await tester.pumpAndSettle();
    expect(tester.getCenter(title).dx, closeTo(370, 1));
    expect(tester.getRect(title).left, greaterThan(tester.getRect(back).right));
    expect(tester.getTopLeft(back).dx, closeTo(71, 1));
    expect(box.didExceedMaxLines, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    scope.dispose();
  });

  testWidgets('a warm inbox defers thumbnails until its route has opened', (
    tester,
  ) async {
    final accounts = AccountSessionController(initialUserId: 'viewer');
    final repository = _ThumbnailFeed(
      client: _UnusedSupabaseClient(),
      accounts: accounts,
    );
    final scope = FeedAccountScope(accounts, repository);
    addTearDown(scope.dispose);
    await scope.inboxFor(accounts.capture())!.open();
    await tester.pumpWidget(
      MultiRepositoryProvider(
        providers: [
          RepositoryProvider<AccountSessionController>.value(value: accounts),
          RepositoryProvider<FeedAccountScope>.value(value: scope),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push<void>(
                  PageRouteBuilder<void>(
                    transitionDuration: const Duration(milliseconds: 220),
                    pageBuilder: (_, _, _) => const FeedInboxScreen(),
                    transitionsBuilder: (_, animation, _, child) =>
                        FadeTransition(opacity: animation, child: child),
                  ),
                ),
                child: const Text('open inbox'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open inbox'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('thumb-item')), findsOneWidget);
    final route = ModalRoute.of(tester.element(find.byType(FeedInboxScreen)))!;
    expect(route.animation?.status, AnimationStatus.forward);
    expect(repository.thumbnailCalls, 0);
    await tester.pumpAndSettle();
    expect(repository.thumbnailCalls, 1);
    await tester.pumpWidget(const SizedBox.shrink());
    scope.dispose();
  });
}

Future<StackRouter> _mountModerationInbox(
  WidgetTester tester,
  AccountSessionController accounts,
  FeedAccountScope scope, {
  Locale locale = const Locale('en'),
}) async {
  final app = AppRouter();
  addTearDown(app.dispose);
  final moderation = app.routes.single.children!.singleWhere(
    (route) => route.page.name == FeedInboxModerationRoute.name,
  );
  final router = RootStackRouter.build(
    routes: [
      NamedRouteDef(
        name: AuthGateRoute.name,
        path: '/',
        builder: (_, _) => const AutoRouter(),
        children: [
          AutoRoute(page: FeedInboxRoute.page, path: ''),
          moderation,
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
      ],
      child: MaterialApp.router(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        routerConfig: router.config(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router.innerRouterOf<StackRouter>(AuthGateRoute.name)!;
}

FeedInboxModerationDetails _moderationDetails(
  String excerpt, {
  bool hiddenWithPhoto = false,
  String materialKind = 'post',
}) => FeedInboxModerationDetails.fromJson({
  'material_id': _moderatedId,
  'material_kind': materialKind,
  'reason_code': 'spam',
  'state': hiddenWithPhoto ? 'hidden' : 'removed',
  'decided_at': DateTime.now().toUtc().toIso8601String(),
  'published_at': '2026-12-03T18:00:00Z',
  'photo_count': 2,
  'excerpt': excerpt,
  'author': {'id': 'viewer', 'display_name': 'moderated author'},
  if (hiddenWithPhoto)
    'review_photos': [
      {
        'id': 'photo',
        'thumbnail_path': 'review-thumbnail.jpg',
        'width': 512,
        'height': 512,
      },
      {
        'id': 'photo-2',
        'thumbnail_path': 'review-thumbnail-2.jpg',
        'width': 1024,
        'height': 512,
      },
    ],
  'formatting': {
    'version': 1,
    'spans': [
      {'start': 0, 'end': 3, 'style': 'bold'},
    ],
  },
});

class _UnusedSupabaseClient extends Fake implements SupabaseClient {}

class _ThumbnailFeed extends FeedRepository {
  _ThumbnailFeed({required super.client, required super.accounts});

  int thumbnailCalls = 0;
  final _page = FeedInboxPage.fromJson({
    'items': [
      {
        'id': 'thumb-item',
        'post_id': 'post',
        'kind': 'post_like',
        'occurred_at': '2026-12-03T19:00:00Z',
        'unread': false,
        'actor_count': 1,
        'actors': [
          {'id': 'actor', 'display_name': 'reader'},
        ],
        'thumbnail': {
          'id': 'photo',
          'post_id': 'post',
          'author_id': 'viewer',
          'audience': 'public',
          'path': 'post/preview.jpg',
        },
      },
    ],
    'page_unread_count': 0,
  });

  @override
  Future<FeedInboxPage> getInbox(
    AccountSessionSnapshot account, {
    String? cursor,
    int limit = 20,
  }) async => _page;

  @override
  Future<Uint8List> downloadInboxThumbnail(
    FeedInboxThumbnail thumbnail, {
    required AccountSessionSnapshot account,
    required bool Function() stillNeeded,
    bool? Function()? networkAvailable,
  }) async {
    expect(stillNeeded(), isTrue);
    thumbnailCalls++;
    throw StateError('The test measures when thumbnail work starts');
  }
}

class _Feed extends Fake
    implements
        IFeedRepository,
        IFeedInboxRepository,
        IFeedInboxModerationRepository,
        IFeedModerationMediaRepository {
  _Feed({
    this.paginated = false,
    this.visibleActors = 3,
    this.actorCountIsLowerBound = false,
  });

  final bool paginated;
  final int visibleActors;
  final bool actorCountIsLowerBound;
  Future<FeedInboxPage>? pendingPage;
  Future<FeedInboxPage> Function(String?)? respond;
  int listCalls = 0;
  int summaryCalls = 0;
  final decisions = <String>[];
  final reviewThumbnails = <(String, String, String)>[];
  Future<FeedInboxModerationDetails?> Function()? moderation;
  final receipts = <String>[];
  final cursors = <String?>[];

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
    cursors.add(cursor);
    if (respond case final fetch?) return fetch(cursor);
    if (pendingPage case final pending? when cursor != null) return pending;
    return FeedInboxPage.fromJson({
      'items': [
        if (cursor != null)
          _like('continued', 'continued user')
        else ...[
          {
            'kind': 'post_comment',
            'id': 'group',
            'post_id': 'publication',
            'comment_id': _commentId,
            'comment_preview': 'nice post',
            'occurred_at': DateTime.now().toIso8601String(),
            'unread': true,
            'actor_count': actorCountIsLowerBound ? 128 : 5,
            if (actorCountIsLowerBound) 'actor_count_is_lower_bound': true,
            'actors': [
              {'id': 'author-1', 'display_name': 'anna'},
              {
                'id': 'author-2',
                'display_name': 'dmitry with a very long name',
              },
              if (visibleActors == 3) {'id': 'author-3', 'display_name': 'eva'},
            ],
          },
          {
            'kind': 'comment_moderated',
            'id': 'moderation',
            'decision_id': 'decision',
            'occurred_at': DateTime.now().toIso8601String(),
            'unread': false,
          },
          for (var index = 0; index < (paginated ? 1 : 10); index++)
            _like(
              'more-$index',
              index == 8 ? 'tail user' : 'another user',
              unread: index == 8,
            ),
        ],
      ],
      'page_unread_count': cursor == null ? 2 : 0,
      if (cursor == null) ...{
        'read_receipt': 'page-receipt',
        if (paginated) 'next_cursor': 'older-cursor',
      },
    });
  }

  Map<String, Object> _like(String id, String author, {bool unread = false}) =>
      {
        'kind': 'post_like',
        'id': id,
        'post_id': 'publication-$id',
        'occurred_at': DateTime.now().toIso8601String(),
        'unread': unread,
        'actor_count': 1,
        'actors': [
          {'id': 'author-$id', 'display_name': author},
        ],
      };

  FeedInboxPage pageOf(
    Iterable<String> ids, {
    String? next,
    Set<String> unread = const {},
  }) => FeedInboxPage.fromJson({
    'items': [for (final id in ids) _like(id, id, unread: unread.contains(id))],
    'next_cursor': next,
    'page_unread_count': 0,
  });

  @override
  Future<FeedInboxModerationDetails?> getInboxModeration(
    String decisionId,
    AccountSessionSnapshot account,
  ) {
    decisions.add(decisionId);
    return moderation?.call() ?? Future.value();
  }

  @override
  Future<Uint8List> downloadModerationThumbnail(
    FeedPhoto photo, {
    required String decisionId,
    required AccountSessionSnapshot account,
    required bool Function() stillNeeded,
    bool? Function()? networkAvailable,
  }) async {
    reviewThumbnails.add((photo.thumbnailPath, decisionId, account.userId));
    throw StateError('Test file is unavailable');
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
