import 'dart:async';
import 'dart:ui' as ui;

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:yap_chat/app/location_tracking_coordinator.dart';
import 'package:yap_chat/core/services/services.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/features/recommendations/recommendations.dart';
import 'package:yap_chat/features/recommendations/view/feed_post_controls.dart';
import 'package:yap_chat/l10n/app_localizations.dart';
import 'package:yap_chat/repositories/chat/chat.dart';
import 'package:yap_chat/repositories/feed/feed.dart';
import 'package:yap_chat/ui/ui.dart';

void main() {
  testWidgets('nearby uses the published location and the shared gate', (
    tester,
  ) async {
    final feed = _Feed();
    final location = _Location();
    await _mount(tester, feed, location: location);
    await tester.tap(find.text('nearby'));
    await tester.pumpAndSettle();
    expect(find.byType(LocationRequiredOverlay), findsOneWidget);
    expect(find.byType(LocationRequiredBackdrop), findsOneWidget);
    expect(location.maxAge, nearbyLocationMaxAge);
    expect(feed.calls, [FeedTab.forYou]);
  });

  testWidgets('expiry blocks a visible nearby tab without a new feed request', (
    tester,
  ) async {
    final feed = _Feed();
    const remaining = Duration(seconds: 30);
    final location = _Location()
      ..publishedAt = DateTime.now().subtract(nearbyLocationMaxAge - remaining);
    await _mount(tester, feed, location: location);
    await tester.tap(find.text('nearby'));
    await tester.pumpAndSettle();
    expect(find.text('nearby post 0'), findsOneWidget);
    expect(find.byType(LocationRequiredOverlay), findsNothing);
    location.publishedAt = null;
    await tester.pump(remaining);
    await tester.pumpAndSettle();
    expect(find.byType(LocationRequiredOverlay), findsOneWidget);
    expect(
      find.ancestor(
        of: find.text('nearby post 0'),
        matching: find.byWidgetPredicate(
          (widget) => widget is AbsorbPointer && widget.absorbing,
        ),
      ),
      findsOneWidget,
    );
    expect(feed.calls, [FeedTab.forYou, FeedTab.nearby]);
  });

  for (final cacheResponds in [true, false]) {
    testWidgets(
      'cached nearby rows wait for the location check (response=$cacheResponds)',
      (tester) async {
        final feed = _Feed();
        final accounts = AccountSessionController(initialUserId: 'viewer');
        final cached = _PreparedTimelineStore((
          posts: [
            FeedPost(
              id: 'nearby-cached',
              authorId: 'author',
              authorName: 'Test author',
              text: 'cached nearby row',
              createdAt: DateTime.utc(2026, 11, 13),
            ),
          ],
          loadedAt: DateTime.now(),
          cursor: null,
          cursorExpiresAt: null,
        ), tab: FeedTab.nearby);
        final scope = FeedAccountScope(accounts, feed, timelines: cached);
        addTearDown(scope.dispose);
        final check = Completer<CachedTrackedLocation?>();
        final location = _Location();
        await _mount(
          tester,
          feed,
          accounts: accounts,
          scope: scope,
          location: location,
        );
        location.nextSnapshot = check.future;

        await tester.tap(find.text('nearby'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(find.byType(LocationRequiredBackdrop), findsNothing);
        final cachedRow = find.text('cached nearby row');
        expect(
          find.ancestor(
            of: cachedRow,
            matching: find.byWidgetPredicate(
              (widget) => widget is Opacity && widget.opacity == 0,
            ),
          ),
          findsWidgets,
        );
        expect(cachedRow.hitTestable(), findsNothing);
        expect(feed.calls, [FeedTab.forYou]);
        final progress = find.byKey(
          const ValueKey('feed_nearby_location_check'),
        );
        expect(
          tester.getCenter(progress).dy,
          lessThan(tester.view.physicalSize.height / 2),
        );

        if (!cacheResponds) {
          await tester.pump(const Duration(milliseconds: 600));
          await tester.pumpAndSettle();
          expect(progress, findsNothing);
          expect(find.byType(LocationRequiredBackdrop), findsOneWidget);
          expect(cachedRow, findsOneWidget);
          expect(
            find.ancestor(
              of: cachedRow,
              matching: find.byWidgetPredicate(
                (widget) => widget is Opacity && widget.opacity == 0,
              ),
            ),
            findsNothing,
          );
          expect(cachedRow.hitTestable(), findsNothing);
          expect(feed.calls, [FeedTab.forYou]);
          return;
        }

        final incoming = Completer<FeedPageResult>();
        feed.next = incoming.future;
        check.complete(
          CachedTrackedLocation(
            latitude: 1,
            longitude: 1,
            updatedAt: DateTime.now(),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(LocationRequiredOverlay), findsNothing);
        expect(cachedRow.hitTestable(), findsOneWidget);
        expect(feed.calls, [FeedTab.forYou, FeedTab.nearby]);
        incoming.complete(const FeedPageResult(posts: []));
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets('nearby waits for the existing publication on resume', (
    tester,
  ) async {
    final feed = _Feed();
    final location = _Location()..publishedAt = DateTime.now();
    final tracking = LocationTrackingCoordinator(
      locationRepository: location,
      talker: Talker(),
    );
    await tracking.setAuthenticatedUser('viewer');
    addTearDown(tracking.dispose);
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(
      () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
    );
    await _mount(tester, feed, location: location, tracking: tracking);
    await tester.tap(find.text('nearby'));
    await tester.pumpAndSettle();
    expect(find.text('nearby post 0'), findsOneWidget);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tracking.setForeground(false);
    await tester.pump();
    final publication = Completer<TrackedLocationRefreshResult>();
    location
      ..publishedAt = null
      ..nextSilentRefresh = publication.future;
    final resume = tracking.setForeground(true);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.byType(LocationRequiredBackdrop), findsNothing);
    expect(find.text('nearby post 0').hitTestable(), findsNothing);
    expect(location.silentRefreshes, 2);
    expect(feed.calls, [FeedTab.forYou, FeedTab.nearby]);

    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('feed_nearby_location_check')),
      findsNothing,
    );
    expect(find.byType(LocationRequiredBackdrop), findsOneWidget);
    expect(find.text('nearby post 0'), findsOneWidget);
    expect(find.text('nearby post 0').hitTestable(), findsNothing);
    expect(feed.calls, [FeedTab.forYou, FeedTab.nearby]);

    location.publishedAt = DateTime.now();
    publication.complete(TrackedLocationRefreshResult.updated);
    await resume;
    await tester.pumpAndSettle();
    expect(find.text('nearby post 0').hitTestable(), findsOneWidget);
    expect(find.byType(LocationRequiredOverlay), findsNothing);
    expect(feed.calls, [FeedTab.forYou, FeedTab.nearby]);
    expect(location.silentRefreshes, 2);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tracking.setForeground(false);
    await tester.pump();
    final oldRead = Completer<CachedTrackedLocation?>();
    final nextPublication = Completer<TrackedLocationRefreshResult>();
    location
      ..nextSnapshot = oldRead.future
      ..nextSilentRefresh = nextPublication.future;
    final nextResume = tracking.setForeground(true);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    location.publishedAt = DateTime.now();
    nextPublication.complete(TrackedLocationRefreshResult.updated);
    await nextResume;
    oldRead.complete(null);
    await tester.pumpAndSettle();
    expect(find.byType(LocationRequiredOverlay), findsNothing);
    expect(find.text('nearby post 0').hitTestable(), findsOneWidget);
    expect(feed.calls, [FeedTab.forYou, FeedTab.nearby]);
    expect(location.silentRefreshes, 3);
    await tracking.dispose();
  });

  testWidgets('nearby location feedback replaces the button in place', (
    tester,
  ) async {
    final location = _Location();
    final tracking = LocationTrackingCoordinator(
      locationRepository: location,
      talker: Talker(),
    );
    await tracking.setAuthenticatedUser('viewer');
    addTearDown(tracking.dispose);
    await _mount(tester, _Feed(), location: location, tracking: tracking);
    await tester.tap(find.text('nearby'));
    await tester.pumpAndSettle();
    final button = find.widgetWithText(FilledButton, 'update');
    final position = tester.getCenter(button);
    final pending = Completer<TrackedLocationRefreshResult>();
    location.nextInteractiveRefresh = pending.future;
    await tester.tap(button);
    await tester.tap(button);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final indicator = find.byKey(const ValueKey('location_update_progress'));
    expect(tester.getCenter(indicator), position);
    expect(button.hitTestable(), findsNothing);
    expect(location.interactiveRefreshes, 1);

    pending.complete(TrackedLocationRefreshResult.unavailable);
    await tester.pumpAndSettle();
    expect(button.hitTestable(), findsOneWidget);
    expect(tester.getCenter(button), position);
    expect(find.byType(SnackBar), findsNothing);

    final denied = Completer<TrackedLocationRefreshResult>();
    location.nextInteractiveRefresh = denied.future;
    await tester.tap(button);
    await tester.pump();
    denied.completeError(LocationServiceDisabledFailure());
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    await tracking.dispose();
  });

  testWidgets(
    'a prepared point reveals cached nearby rows during the tab transition',
    (tester) async {
      final feed = _Feed();
      final location = _Location()..publishedAt = DateTime.now();
      final accounts = AccountSessionController(initialUserId: 'viewer');
      final scope = FeedAccountScope(
        accounts,
        feed,
        timelines: _PreparedTimelineStore((
          posts: [
            FeedPost(
              id: 'cached-nearby',
              authorId: 'author',
              authorName: 'Test author',
              text: 'prepared nearby post',
              createdAt: DateTime.utc(2026),
            ),
          ],
          loadedAt: DateTime.now(),
          cursor: null,
          cursorExpiresAt: null,
        ), tab: FeedTab.nearby),
      );
      addTearDown(scope.dispose);
      await _mount(
        tester,
        feed,
        accounts: accounts,
        scope: scope,
        location: location,
      );
      expect(location.maxAge, nearbyLocationMaxAge);

      await tester.tap(find.text('nearby'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      final cachedRow = find.text('prepared nearby post');
      expect(cachedRow, findsOneWidget);
      expect(
        find.ancestor(
          of: cachedRow,
          matching: find.byWidgetPredicate(
            (widget) => widget is Opacity && widget.opacity == 0,
          ),
        ),
        findsNothing,
      );
      expect(find.byType(LocationRequiredBackdrop), findsNothing);
      expect(feed.calls, [FeedTab.forYou]);
      await tester.pumpAndSettle();
      expect(feed.calls, [FeedTab.forYou, FeedTab.nearby]);
    },
  );

  testWidgets('uncached nearby keeps one top indicator into the first page', (
    tester,
  ) async {
    final feed = _Feed();
    final location = _Location()..publishedAt = DateTime.now();
    await _mount(tester, feed, location: location);
    final page = Completer<FeedPageResult>();
    feed.next = page.future;

    await tester.tap(find.text('nearby'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    final indicator = find.byKey(const ValueKey('feed_nearby_location_check'));
    final paintedIndicator = tester.element(indicator);
    expect(feed.calls, [FeedTab.forYou]);
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump();
    expect(feed.calls, [FeedTab.forYou, FeedTab.nearby]);
    expect(tester.element(indicator), same(paintedIndicator));
    expect(find.byType(LocationRequiredBackdrop), findsNothing);

    page.complete(const FeedPageResult(posts: []));
    await tester.pumpAndSettle();
    expect(indicator, findsNothing);
    expect(find.text('no posts yet'), findsOneWidget);
  });

  testWidgets(
    'nearby keeps the update indicator through resume and until the first page',
    (tester) async {
      final binding = tester.binding;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      addTearDown(
        () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
      );
      final feed = _Feed();
      final location = _Location();
      final tracking = LocationTrackingCoordinator(
        locationRepository: location,
        talker: Talker(),
      );
      await tracking.setAuthenticatedUser('viewer');
      addTearDown(tracking.dispose);
      await _mount(tester, feed, location: location, tracking: tracking);
      await tester.tap(find.text('nearby'));
      await tester.pumpAndSettle();

      final publication = Completer<TrackedLocationRefreshResult>();
      final page = Completer<FeedPageResult>();
      location.nextInteractiveRefresh = publication.future;
      feed.next = page.future;
      await tester.tap(find.widgetWithText(FilledButton, 'update'));
      await tester.pump();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      location.publishedAt = DateTime.now();
      publication.complete(TrackedLocationRefreshResult.updated);
      await tester.pump(const Duration(milliseconds: 350));
      expect(feed.calls, [FeedTab.forYou]);

      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final indicator = find.byKey(const ValueKey('location_update_progress'));
      expect(indicator, findsOneWidget);
      expect(find.byType(LocationRequiredOverlay), findsOneWidget);
      expect(
        find.byKey(const ValueKey('feed_nearby_location_check')),
        findsNothing,
      );
      expect(feed.calls, [FeedTab.forYou, FeedTab.nearby]);
      await tester.pump(const Duration(milliseconds: 350));
      expect(indicator, findsOneWidget);

      page.complete(
        FeedPageResult(
          posts: [
            FeedPost(
              id: 'nearby-first',
              authorId: 'author',
              authorName: 'Test author',
              text: 'first nearby article',
              createdAt: DateTime.utc(2026),
            ),
          ],
        ),
      );
      await tester.pump();
      expect(find.text('first nearby article').hitTestable(), findsOneWidget);
      expect(indicator, findsNothing);
      expect(feed.calls, [FeedTab.forYou, FeedTab.nearby]);
      expect(location.interactiveRefreshes, 1);
      await tracking.dispose();
    },
  );

  testWidgets(
    'long text expands inline without starting another feed request',
    (tester) async {
      final feed = _Feed();
      final text = List.filled(14, 'long text with emoji 🚀').join('\n');
      feed.next = Future.value(
        FeedPageResult(
          posts: [
            FeedPost(
              id: 'long-post',
              authorId: 'author',
              authorName: 'author',
              text: text,
              createdAt: DateTime.utc(2026),
            ),
          ],
        ),
      );
      await _mount(tester, feed);
      final collapsed = find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            (widget.textSpan?.toPlainText().endsWith('more…') ?? false),
      );
      expect(collapsed, findsOneWidget);
      await tester.tap(collapsed);
      await tester.pumpAndSettle();
      expect(find.text(text), findsOneWidget);
      expect(collapsed, findsNothing);
      expect(feed.calls, [FeedTab.forYou]);
    },
  );
  testWidgets('loads only visited tabs and restores the scroll offset', (
    tester,
  ) async {
    final feed = _Feed();
    await _mount(tester, feed);
    expect(feed.calls, [FeedTab.forYou]);
    expect(find.byType(ConnectionStatusTitle), findsOneWidget);
    expect(find.text('feed'), findsOneWidget);
    expect(tester.getSize(find.byTooltip('inbox')), const Size(42, 42));
    expect(find.byTooltip('new post'), findsOneWidget);
    final list = find.byType(CustomScrollView);
    await tester.drag(list, const Offset(0, -650));
    await tester.pumpAndSettle();
    await tester.timedDragFrom(
      const Offset(180, 335),
      const Offset(0, 185),
      const Duration(milliseconds: 650),
    );
    await tester.pumpAndSettle();
    final offset = tester.widget<CustomScrollView>(list).controller!.offset;
    expect(offset, greaterThan(100));

    await tester.tap(find.text('friends'));
    await tester.pumpAndSettle();
    expect(feed.calls, [FeedTab.forYou, FeedTab.friends]);
    expect(tester.widget<CustomScrollView>(list).controller!.offset, 0);

    await tester.tap(find.text('for you'));
    await tester.pumpAndSettle();
    expect(tester.widget<CustomScrollView>(list).controller!.offset, offset);
    expect(feed.calls, [FeedTab.forYou, FeedTab.friends]);
  });

  testWidgets('the header collapses and floats back on a reverse drag', (
    tester,
  ) async {
    await _mount(tester, _Feed());
    final list = find.byType(CustomScrollView);
    final tabs = find.byType(PrimarySegmentedControl);
    final firstCard = find.ancestor(
      of: find.text('forYou post 0'),
      matching: find.byType(Card),
    );
    final tabsRect = tester.getRect(tabs);
    expect(tabsRect.top, PrimaryHeaderGeometry.compactTabsTop);
    expect(tester.getTopLeft(list).dy, lessThan(tabsRect.top));
    expect(tester.getTopLeft(firstCard).dy, greaterThan(tabsRect.bottom));
    final avatar = find.descendant(
      of: firstCard,
      matching: find.byType(FeedPostAuthorAvatar),
    );
    expect(tester.getTopLeft(avatar).dx, 16);
    expect(
      tester.getTopLeft(find.text('forYou post 0')).dx,
      greaterThan(tester.getTopRight(avatar).dx),
    );
    final divider = find.descendant(
      of: firstCard,
      matching: find.byType(Divider),
    );
    expect(tester.getSize(divider).width, 360);
    final controller = tester.widget<CustomScrollView>(list).controller!;
    controller.jumpTo(620);
    await tester.pumpAndSettle();
    expect(find.text('friends').hitTestable(), findsNothing);
    await tester.timedDragFrom(
      const Offset(180, 330),
      const Offset(0, 215),
      const Duration(milliseconds: 650),
    );
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(100));
    expect(find.text('friends').hitTestable(), findsOneWidget);
  });

  testWidgets('swipe moves the selected segment before making one request', (
    tester,
  ) async {
    final feed = _Feed();
    await _mount(tester, feed);
    final pages =
        tester.widget<PageView>(find.byType(PageView)).controller!
            as SwipeTabController;
    final tabs = find.byType(PrimarySegmentedControl);
    final bar = tester.getRect(tabs);
    final indicator = find.descendant(
      of: tabs,
      matching: find.byType(FractionallySizedBox),
    );
    final indicatorLeft = tester.getTopLeft(indicator).dx;
    final gesture = await tester.startGesture(const Offset(320, 330));
    await gesture.moveBy(const Offset(-30, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await gesture.moveBy(const Offset(-145, 0));
    await tester.pump(const Duration(milliseconds: 100));
    expect(pages.progress, inExclusiveRange(0, 1));
    expect(tester.getRect(tabs).left, closeTo(bar.left, .01));
    expect(tester.getTopLeft(indicator).dx, greaterThan(indicatorLeft));
    expect(feed.calls, [FeedTab.forYou]);
    await gesture.moveBy(const Offset(-135, 0));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(feed.calls, [FeedTab.forYou, FeedTab.nearby]);
    expect(find.text('nearby post 0'), findsOneWidget);
  });

  for (final empty in [false, true]) {
    testWidgets('a collapsed header stays collapsed on swipe (empty=$empty)', (
      tester,
    ) async {
      final feed = _Feed();
      await _mount(tester, feed);
      final first = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!;
      first.jumpTo(620);
      await tester.pumpAndSettle();
      expect(find.byTooltip('inbox').hitTestable(), findsNothing);
      if (empty) feed.next = Future.value(const FeedPageResult(posts: []));

      final gesture = await tester.startGesture(const Offset(320, 330));
      await gesture.moveBy(const Offset(-30, 0));
      await tester.pump();
      await gesture.moveBy(const Offset(-145, 0));
      await tester.pump();
      final incoming = tester
          .widget<CustomScrollView>(
            find.byKey(
              PageStorageKey((
                FeedTimelineStore.recommendationKey(FeedTab.nearby),
                0,
              )),
            ),
          )
          .controller!;
      expect(incoming.offset, PrimaryHeaderGeometry.compactTabsContentTop);
      expect(find.byTooltip('inbox').hitTestable(), findsNothing);
      expect(feed.calls, [FeedTab.forYou]);

      await gesture.moveBy(const Offset(-135, 0));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(incoming.offset, PrimaryHeaderGeometry.compactTabsContentTop);
      expect(find.byTooltip('inbox').hitTestable(), findsNothing);
      expect(feed.calls, [FeedTab.forYou, FeedTab.nearby]);
      expect(
        find.text(empty ? 'no posts yet' : 'nearby post 0'),
        findsOneWidget,
      );

      await tester.dragFrom(const Offset(45, 350), const Offset(270, 0));
      await tester.pumpAndSettle();
      expect(first.offset, 620);
      expect(find.byTooltip('inbox').hitTestable(), findsNothing);
      expect(feed.calls, [FeedTab.forYou, FeedTab.nearby]);
    });
  }

  testWidgets(
    'previously visited tabs use the same header in both directions',
    (tester) async {
      final feed = _Feed();
      await _mount(tester, feed);
      final inbox = find.byTooltip('inbox').hitTestable();
      final expanded = tester.getRect(inbox);
      await tester.tap(find.text('nearby'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('for you'));
      await tester.pumpAndSettle();

      final controller = tester
          .widget<CustomScrollView>(find.byType(CustomScrollView))
          .controller!;
      controller.jumpTo(620);
      await tester.pumpAndSettle();
      expect(inbox, findsNothing);
      final toNearby = await tester.startGesture(const Offset(320, 330));
      await toNearby.moveBy(const Offset(-30, 0));
      await tester.pump();
      await toNearby.moveBy(const Offset(-145, 0));
      await tester.pump();
      final firstNearby = find.ancestor(
        of: find.text('nearby post 0'),
        matching: find.byType(Card),
      );
      expect(tester.getTopLeft(firstNearby).dy, closeTo(0, .01));
      expect(inbox, findsNothing);
      await toNearby.moveBy(const Offset(-135, 0));
      await toNearby.up();
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(firstNearby).dy, closeTo(0, .01));
      expect(inbox, findsNothing);

      await tester.timedDragFrom(
        const Offset(180, 330),
        const Offset(0, 215),
        const Duration(milliseconds: 650),
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(inbox), expanded);
      final back = await tester.startGesture(const Offset(45, 330));
      await back.moveBy(const Offset(30, 0));
      await tester.pump();
      await back.moveBy(const Offset(145, 0));
      await tester.pump();
      expect(tester.getRect(inbox), expanded);
      await back.moveBy(const Offset(135, 0));
      await back.up();
      await tester.pumpAndSettle();
      expect(tester.getRect(inbox), expanded);
      expect(controller.offset, 620);
      expect(feed.calls, [FeedTab.forYou, FeedTab.nearby]);
    },
  );

  testWidgets('rotation keeps a collapsed header aligned with the list', (
    tester,
  ) async {
    await _mount(tester, _Feed(), size: const Size(844, 390));
    final list = find.byType(CustomScrollView);
    final controller = tester.widget<CustomScrollView>(list).controller!;
    controller.jumpTo(PrimaryHeaderGeometry.compactHeight);
    await tester.pumpAndSettle();
    expect(find.byTooltip('inbox').hitTestable(), findsNothing);

    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpAndSettle();
    expect(find.byTooltip('inbox').hitTestable(), findsNothing);
    final firstCard = find.ancestor(
      of: find.text('forYou post 0'),
      matching: find.byType(Card),
    );
    expect(tester.getTopLeft(firstCard).dy, closeTo(0, .01));
  });

  testWidgets('the divider leaves equal space between consecutive posts', (
    tester,
  ) async {
    await _mount(tester, _Feed());
    final like = find.byIcon(Icons.favorite_border).first;
    final divider = find.byType(Divider).first;
    final avatar = find.byType(FeedPostAuthorAvatar).at(1);
    final line = tester.getCenter(divider).dy;
    final before = line - tester.getBottomLeft(like).dy;
    final after = tester.getTopLeft(avatar).dy - line;
    expect(before, greaterThanOrEqualTo(14));
    expect(before, closeTo(after, .01));
  });

  testWidgets('a swipe on the media strip stays inside that post', (
    tester,
  ) async {
    final feed = _Feed();
    feed.next = Future.value(
      FeedPageResult(
        posts: [
          FeedPost(
            id: 'media-post',
            authorId: 'author',
            authorName: 'author',
            text: 'media body',
            createdAt: DateTime.utc(2026),
            photos: const [
              FeedPhoto(id: '0', thumbnailPath: '0', width: 800, height: 1200),
              FeedPhoto(id: '1', thumbnailPath: '1', width: 1200, height: 800),
              FeedPhoto(id: '2', thumbnailPath: '2', width: 800, height: 800),
            ],
          ),
        ],
      ),
    );
    await _mount(tester, feed);
    final photos = find.byKey(
      const PageStorageKey(('feed-photos', 'media-post')),
    );
    expect(tester.getSize(photos).width, 360);
    final firstPhoto = find.descendant(
      of: photos,
      matching: find.byKey(const ValueKey('0')),
    );
    expect(
      tester.getTopLeft(firstPhoto).dx,
      tester.getTopLeft(find.text('media body')).dx,
    );
    final landscapePhoto = find.descendant(
      of: photos,
      matching: find.byKey(const ValueKey('1')),
    );
    expect(
      tester.getSize(firstPhoto).height,
      tester.getSize(landscapePhoto).height,
    );
    expect(tester.getSize(firstPhoto).aspectRatio, closeTo(2 / 3, .01));
    expect(tester.getSize(landscapePhoto).aspectRatio, closeTo(1.5, .01));
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: photos, matching: find.byType(Scrollable)),
        )
        .position;
    await tester.drag(photos, const Offset(-220, 0));
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));
    expect(feed.calls, [FeedTab.forYou]);
    expect(find.text('media body'), findsOneWidget);
  });

  testWidgets('returning across tabs keeps the first preview painted', (
    tester,
  ) async {
    final feed = _FeedWithPhotos();
    final accounts = AccountSessionController(initialUserId: 'viewer');
    final scope = FeedAccountScope(accounts, feed);
    addTearDown(scope.dispose);
    final post = FeedPost(
      id: 'cached',
      authorId: 'author',
      authorName: 'author',
      text: 'cached picture',
      createdAt: DateTime.utc(2026),
      photos: const [FeedPhoto(id: 'picture', thumbnailPath: 'thumb')],
    );
    feed.next = Future.value(FeedPageResult(posts: [post]));
    final image = (await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawPaint(ui.Paint()..color = Colors.blue);
      final picture = recorder.endRecording();
      try {
        return await picture.toImage(24, 24);
      } finally {
        picture.dispose();
      }
    }))!;
    addTearDown(image.dispose);
    final frames = scope.actionsFor(accounts.capture())!.thumbnailFrames;
    const viewport = Size(500, 900);
    final previewWidth =
        viewport.width - PrimaryHeaderGeometry.horizontalPadding * 2 - 40 - 10;
    frames.store(post, 'thumb', previewWidth.ceil(), image);
    final router = _FeedTabsRouter();
    addTearDown(router.dispose);
    await _mount(
      tester,
      feed,
      accounts: accounts,
      scope: scope,
      size: viewport,
      router: router,
    );
    final preview = find.descendant(
      of: find.byKey(const PageStorageKey(('feed-photos', 'cached'))),
      matching: find.byType(RawImage),
    );
    expect(preview, findsOneWidget);
    final mountedPreview = tester.element(preview);
    expect(feed.thumbnailReads, isEmpty);
    frames.clear();

    await tester.tap(find.text('friends'));
    await tester.pumpAndSettle();
    expect(find.text('friends post 0'), findsOneWidget);
    await tester.tap(find.text('for you'));
    await tester.pump();
    expect(tester.element(preview), same(mountedPreview));
    await tester.pumpAndSettle();
    final tabs = AutoTabsRouter.of(tester.element(find.text('feed')));
    tabs.setActiveIndex(1);
    await tester.pumpAndSettle();
    expect(find.text('other main tab'), findsOneWidget);
    tabs.setActiveIndex(0);
    await tester.pump();
    expect(tester.element(preview), same(mountedPreview));
    await tester.pumpAndSettle();
    expect(feed.calls, [FeedTab.forYou, FeedTab.friends]);
    expect(feed.thumbnailReads, isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('landscape puts the tabs between title and inbox', (
    tester,
  ) async {
    await _mount(tester, _Feed(), size: const Size(844, 390));
    final tabs = find.byType(PrimarySegmentedControl);
    expect(
      find.ancestor(of: tabs, matching: find.byType(PrimaryAppBar)),
      findsOneWidget,
    );
    final title = tester.getRect(find.byType(ConnectionStatusTitle));
    final inbox = tester.getRect(find.byTooltip('inbox'));
    final tabBar = tester.getRect(tabs);
    expect(tabBar.left, greaterThan(title.right));
    expect(tabBar.right, lessThan(inbox.left));
  });

  testWidgets(
    'return to top affects only the current feed and makes no request',
    (tester) async {
      final feed = _Feed();
      final navigation = NavigationScrollToTopController();
      addTearDown(navigation.dispose);
      await _mount(tester, feed, navigation: navigation);
      final list = find.byType(CustomScrollView);
      final controller = tester.widget<CustomScrollView>(list).controller!;
      controller.jumpTo(600);
      await tester.pump();
      final done = navigation.scrollToTop(
        NavigationScrollTarget.recommendations,
      );
      await tester.pumpAndSettle();
      await done;
      expect(controller.offset, 0);
      expect(find.text('friends').hitTestable(), findsOneWidget);
      expect(feed.calls, [FeedTab.forYou]);
    },
  );

  testWidgets('refresh emits one haptic and keeps cards while waiting', (
    tester,
  ) async {
    final feed = _Feed();
    await _mount(tester, feed);
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    // Respect the short cooldown between opening the feed and refreshing it.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 2)),
    );
    final pending = Completer<FeedPageResult>();
    feed.next = pending.future;
    final firstCard = find.ancestor(
      of: find.text('forYou post 0'),
      matching: find.byType(Card),
    );
    final restTop = tester.getTopLeft(firstCard).dy;
    final tabs = find.byType(PrimarySegmentedControl);
    final tabsTop = tester.getTopLeft(tabs).dy;
    final gesture = await tester.startGesture(const Offset(200, 280));
    await gesture.moveBy(const Offset(0, 42));
    await tester.pump();
    await gesture.moveBy(const Offset(0, 32));
    await tester.pump();
    expect(tester.getTopLeft(firstCard).dy, greaterThan(restTop));
    expect(tester.getTopLeft(tabs).dy, closeTo(tabsTop, .01));
    expect(feed.calls, [FeedTab.forYou]);
    await gesture.moveBy(const Offset(0, 340));
    await tester.pump();
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(
      calls.where((call) => call.method == 'HapticFeedback.vibrate'),
      hasLength(1),
    );
    expect(feed.calls, [FeedTab.forYou, FeedTab.forYou]);
    expect(find.text('forYou post 0'), findsOneWidget);
    expect(tester.getTopLeft(firstCard).dy, greaterThan(restTop + 40));
    pending.complete(const FeedPageResult(posts: []));
    await tester.pumpAndSettle();
    expect(find.text('no posts yet'), findsOneWidget);
  });

  testWidgets('resuming the feed keeps its scroll position without a refresh', (
    tester,
  ) async {
    final feed = _Feed();
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(
      () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
    );
    await _mount(tester, feed);
    final list = find.byType(CustomScrollView);
    final controller = tester.widget<CustomScrollView>(list).controller!;
    controller.jumpTo(620);
    await tester.pumpAndSettle();
    final offset = controller.offset;

    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(feed.calls, [FeedTab.forYou]);
    expect(tester.widget<CustomScrollView>(list).controller, same(controller));
    expect(controller.offset, offset);
    expect(
      tester.widget<PullRefresh>(find.byType(PullRefresh)).refreshing,
      isFalse,
    );
  });

  for (final stale in [false, true]) {
    testWidgets(
      'new posts on resume reflects freshness and scrolls a long feed (stale=$stale)',
      (tester) async {
        final binding = tester.binding;
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        addTearDown(
          () =>
              binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
        );
        final accounts = AccountSessionController(initialUserId: 'viewer');
        final navigation = NavigationScrollToTopController();
        addTearDown(navigation.dispose);
        final feed = _Feed();
        final first = Completer<FeedPageResult>();
        feed.next = first.future;
        final scope = FeedAccountScope(
          accounts,
          feed,
          timelines: _PreparedTimelineStore((
            posts: _longFeed(),
            loadedAt: DateTime.now().subtract(Duration(minutes: stale ? 5 : 4)),
            cursor: null,
            cursorExpiresAt: null,
          )),
        );
        addTearDown(scope.dispose);
        await _mount(
          tester,
          feed,
          accounts: accounts,
          scope: scope,
          navigation: navigation,
          settle: false,
        );
        await tester.pump();
        first.completeError(StateError('offline'));
        await tester.pumpAndSettle();
        final shortcut = find.byKey(const ValueKey('feed_new_posts_shortcut'));
        expect(shortcut, findsNothing);
        binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();
        expect(shortcut, findsNothing);

        final list = find.byType(CustomScrollView);
        final controller = tester.widget<CustomScrollView>(list).controller!;
        controller.jumpTo(16000);
        await tester.pumpAndSettle();
        final start = controller.offset;
        expect(start, greaterThan(10000));
        binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pumpAndSettle();

        expect(feed.calls, [FeedTab.forYou]);
        expect(controller.offset, start);
        if (!stale) {
          expect(shortcut, findsNothing);
          return;
        }
        final button = tester.widget<FilledButton>(shortcut);
        expect(button.style!.shape!.resolve({}), isA<StadiumBorder>());
        expect(
          button.style!.textStyle!.resolve({})!.fontWeight,
          FontWeight.w800,
        );
        final icon = tester.getRect(find.byIcon(Icons.arrow_upward_rounded));
        final label = tester.getRect(find.text('new posts'));
        final center = tester.getCenter(shortcut);
        expect(icon.right, lessThan(label.left));
        expect(icon.center.dy, closeTo(label.center.dy, .01));
        expect(icon.expandToInclude(label).center.dx, closeTo(center.dx, .01));
        expect(center.dx, closeTo(180, .01));

        await tester.tap(shortcut);
        await tester.pump();
        await _expectSmoothScrollToStart(tester, controller);
        expect(find.text('long feed 0'), findsOneWidget);
        expect(shortcut, findsNothing);
        expect(feed.calls, [FeedTab.forYou]);
      },
    );
  }

  testWidgets('new posts fades and waits for a return after the cooldown', (
    tester,
  ) async {
    final binding = tester.binding;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    addTearDown(
      () => binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
    );
    final feed = _Feed();
    var now = DateTime.utc(2026, 11, 22);
    await _mount(tester, feed, now: () => now);
    final shortcut = find.byKey(const ValueKey('feed_new_posts_shortcut'));
    final transition = find
        .ancestor(of: shortcut, matching: find.byType(FadeTransition))
        .first;
    double opacity() => tester.widget<FadeTransition>(transition).opacity.value;

    Future<void> returnFromBackground() async {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    }

    now = now.add(const Duration(minutes: 5));
    await tester.pumpAndSettle();
    expect(shortcut, findsNothing);
    await returnFromBackground();
    expect(opacity(), 0);
    await tester.pump(const Duration(milliseconds: 90));
    expect(opacity(), allOf(greaterThan(0), lessThan(1)));
    await tester.pumpAndSettle();
    expect(opacity(), 1);

    await tester.tap(shortcut);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(opacity(), allOf(greaterThan(0), lessThan(1)));
    expect(shortcut.hitTestable(), findsNothing);
    await tester.pumpAndSettle();
    expect(shortcut, findsNothing);

    now = now.add(const Duration(minutes: 4, seconds: 59));
    await returnFromBackground();
    await tester.pumpAndSettle();
    expect(shortcut, findsNothing);
    now = now.add(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(shortcut, findsNothing);
    await returnFromBackground();
    await tester.pumpAndSettle();
    expect(shortcut, findsOneWidget);
    expect(feed.calls, [FeedTab.forYou]);

    await tester.dragFrom(const Offset(180, 300), const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(feed.calls, [FeedTab.forYou, FeedTab.forYou]);
    expect(shortcut, findsNothing);
    now = now.add(const Duration(minutes: 4, seconds: 59));
    await returnFromBackground();
    await tester.pumpAndSettle();
    expect(shortcut, findsNothing);
    now = now.add(const Duration(seconds: 1));
    await returnFromBackground();
    await tester.pumpAndSettle();
    expect(shortcut, findsOneWidget);
    expect(feed.calls, [FeedTab.forYou, FeedTab.forYou]);
  });

  testWidgets('tapping the selected upper tab scrolls it to the start', (
    tester,
  ) async {
    final navigation = NavigationScrollToTopController();
    addTearDown(navigation.dispose);
    final feed = _Feed()
      ..next = Future.value(FeedPageResult(posts: _longFeed()));
    await _mount(tester, feed, navigation: navigation);
    final controller = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;
    controller.jumpTo(16000);
    await tester.pumpAndSettle();
    await tester.timedDragFrom(
      const Offset(180, 335),
      const Offset(0, 185),
      const Duration(milliseconds: 650),
    );
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(10000));
    final selectedTab = find.text('for you').hitTestable();
    expect(selectedTab, findsOneWidget);
    await tester.tap(selectedTab);
    await tester.pump();
    await _expectSmoothScrollToStart(tester, controller);
    expect(find.text('long feed 0'), findsOneWidget);
    expect(feed.calls, [FeedTab.forYou]);
  });

  testWidgets('first online opening pulls cached rows before swapping them', (
    tester,
  ) async {
    final feed = _Feed();
    final accounts = AccountSessionController(initialUserId: 'viewer');
    final store = _PreparedTimelineStore((
      posts: [
        FeedPost(
          id: 'cached',
          authorId: 'author',
          authorName: 'Test author',
          text: 'cached row',
          createdAt: DateTime.utc(2026, 11, 13),
        ),
      ],
      loadedAt: DateTime.now(),
      cursor: null,
      cursorExpiresAt: null,
    ));
    final scope = FeedAccountScope(accounts, feed, timelines: store);
    addTearDown(scope.dispose);
    final pending = Completer<FeedPageResult>();
    feed.next = pending.future;
    await _mount(tester, feed, accounts: accounts, scope: scope, settle: false);
    final old = find.ancestor(
      of: find.text('cached row'),
      matching: find.byType(Card),
    );
    final rest = tester.getTopLeft(old).dy;
    final tabs = find.byType(PrimarySegmentedControl);
    final header = tester.getRect(tabs);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 85));
    expect(tester.getTopLeft(old).dy, greaterThan(rest + 36));
    expect(tester.getRect(tabs), header);
    final ring = find.byKey(const ValueKey('feed_pull_indicator'));
    expect(tester.widget<PullRefreshIndicator>(ring).spinning, isTrue);
    expect(tester.getBottomLeft(ring).dy, lessThan(tester.getTopLeft(old).dy));
    expect(feed.calls, [FeedTab.forYou]);

    pending.complete(
      FeedPageResult(
        posts: [
          FeedPost(
            id: 'fresh',
            authorId: 'author',
            authorName: 'Test author',
            text: 'fresh row',
            createdAt: DateTime.utc(2026, 11, 13),
          ),
        ],
      ),
    );
    await tester.pump(const Duration(milliseconds: 40));
    expect(old, findsOneWidget);
    expect(find.text('fresh row'), findsNothing);
    await tester.pump(const Duration(milliseconds: 160));
    expect(old, findsNothing);
    final fresh = find.ancestor(
      of: find.text('fresh row'),
      matching: find.byType(Card),
    );
    expect(tester.getTopLeft(fresh).dy, greaterThan(rest + 60));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(fresh).dy, closeTo(rest, .01));
    expect(tester.getRect(tabs), header);
  });

  testWidgets(
    'account replacement clears old posts while the new account loads',
    (tester) async {
      final feed = _Feed();
      final accounts = await _mount(tester, feed);
      expect(find.text('forYou post 0'), findsOneWidget);
      await tester.tap(find.text('friends'));
      await tester.pumpAndSettle();
      expect(find.text('friends post 0'), findsOneWidget);
      final pending = Completer<FeedPageResult>();
      feed.next = pending.future;
      accounts.setAuthenticatedUser('new-viewer');
      await tester.pump();
      await tester.pump();
      expect(find.text('forYou post 0'), findsNothing);
      expect(find.text('friends post 0'), findsNothing);
      expect(feed.calls, [FeedTab.forYou, FeedTab.friends, FeedTab.forYou]);
      final indicator = tester.widget<PullRefreshIndicator>(
        find.byKey(const ValueKey('feed_pull_indicator')),
      );
      expect(indicator.opacity, 1);
      expect(indicator.size, 36);
      expect(indicator.spinning, isTrue);
      pending.complete(const FeedPageResult(posts: []));
      await tester.pumpAndSettle();
      final empty = find.text('no posts yet');
      expect(tester.widget<Text>(empty).style!.fontWeight, FontWeight.w700);
      expect(
        tester.widget<EmptyChatState>(find.byType(EmptyChatState)).showImage,
        isFalse,
      );
    },
  );

  testWidgets('failed feed uses the shared retry pill on the active tab', (
    tester,
  ) async {
    final feed = _Feed();
    await _mount(tester, feed);
    final pending = Completer<FeedPageResult>();
    feed.next = pending.future;
    await tester.tap(find.text('friends'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    pending.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    final button = find.widgetWithText(FilledButton, 'try again');
    final style = tester.widget<FilledButton>(button).style!;
    expect(style.shape!.resolve({}), isA<StadiumBorder>());
    expect(
      style.backgroundColor!.resolve({}),
      Theme.of(tester.element(button)).colorScheme.primary,
    );
    final replacement = Completer<FeedPageResult>();
    feed.next = replacement.future;
    await tester.tap(button);
    await tester.tap(button);
    await tester.pump();
    await tester.dragFrom(const Offset(180, 290), const Offset(0, 400));
    await tester.pump(const Duration(milliseconds: 240));
    expect(feed.calls, [FeedTab.forYou, FeedTab.friends, FeedTab.friends]);
    final running = tester
        .widgetList<PullRefreshIndicator>(
          find.byKey(const ValueKey('feed_pull_indicator')),
        )
        .where((indicator) => indicator.spinning);
    expect(running, hasLength(1));
    expect(button.hitTestable(), findsNothing);
    replacement.complete(
      FeedPageResult(
        posts: [
          FeedPost(
            id: 'friend',
            authorId: 'author',
            authorName: 'Test author',
            text: 'friends post 0',
            createdAt: DateTime.utc(2026, 11, 13),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(feed.calls, [FeedTab.forYou, FeedTab.friends, FeedTab.friends]);
    expect(find.text('friends post 0'), findsOneWidget);
  });

  testWidgets('failed continuation retries in place with the same cursor', (
    tester,
  ) async {
    const cursor = (sessionId: 'feed', token: 'next', position: null);
    final feed = _Feed()
      ..next = Future.value(
        FeedPageResult(
          posts: [
            FeedPost(
              id: 'anchor',
              authorId: 'author',
              authorName: 'Test author',
              text: 'anchor row',
              createdAt: DateTime.utc(2026, 11, 13),
            ),
          ],
          nextCursor: cursor,
        ),
      );
    await _mount(tester, feed);
    final failed = Completer<FeedPageResult>();
    feed.next = failed.future;
    expect(find.text('load more'), findsNothing);
    await tester.timedDragFrom(
      const Offset(180, 340),
      const Offset(0, -90),
      const Duration(milliseconds: 300),
    );
    await tester.pump();
    expect(feed.cursors, [null, cursor]);
    failed.completeError(StateError('offline'));
    await tester.pumpAndSettle();

    final button = find.widgetWithText(FilledButton, 'try again');
    final buttonLocation = tester.getCenter(button);
    final anchor = find.text('anchor row');
    final anchorLocation = tester.getTopLeft(anchor);
    final controller = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView))
        .controller!;
    final offset = controller.offset;
    final retry = Completer<FeedPageResult>();
    feed.next = retry.future;
    await tester.tap(button);
    await tester.tap(button);
    await tester.pump();
    retry.complete(
      FeedPageResult(
        posts: [
          FeedPost(
            id: 'continued',
            authorId: 'author',
            authorName: 'Test author',
            text: 'continued row',
            createdAt: DateTime.utc(2026, 11, 13),
          ),
        ],
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));
    final ring = find.byKey(const ValueKey('feed_footer_retry_indicator'));
    expect(tester.widget<PullRefreshIndicator>(ring).spinning, isTrue);
    expect(
      tester.widget<PullRefresh>(find.byType(PullRefresh)).refreshing,
      isFalse,
    );
    expect(tester.getCenter(ring), buttonLocation);
    expect(tester.getTopLeft(anchor), anchorLocation);
    expect(controller.offset, offset);
    expect(button.hitTestable(), findsNothing);
    expect(feed.cursors, [null, cursor, cursor]);

    expect(find.text('continued row'), findsNothing);
    await tester.pumpAndSettle();
    expect(find.text('anchor row'), findsOneWidget);
    expect(find.text('continued row'), findsOneWidget);
    expect(button, findsNothing);
  });
}

Future<AccountSessionController> _mount(
  WidgetTester tester,
  _Feed feed, {
  Size size = const Size(360, 800),
  NavigationScrollToTopController? navigation,
  ILocationRepository? location,
  LocationTrackingCoordinator? tracking,
  AccountSessionController? accounts,
  FeedAccountScope? scope,
  RootStackRouter? router,
  DateTime Function()? now,
  bool settle = true,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  accounts ??= AccountSessionController(initialUserId: 'viewer');
  await tester.pumpWidget(
    MultiRepositoryProvider(
      providers: [
        RepositoryProvider<AccountSessionController>.value(value: accounts),
        RepositoryProvider<IFeedRepository>.value(value: feed),
        if (scope != null) RepositoryProvider.value(value: scope),
        if (location != null) RepositoryProvider.value(value: location),
        if (tracking != null) RepositoryProvider.value(value: tracking),
        if (navigation != null) RepositoryProvider.value(value: navigation),
      ],
      child: router == null
          ? MaterialApp(
              locale: const Locale('en'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: now == null
                  ? const RecommendationsPage()
                  : RecommendationsPage.withClock(now),
            )
          : MaterialApp.router(
              locale: const Locale('en'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              routerConfig: router.config(),
            ),
    ),
  );
  if (settle) await tester.pumpAndSettle();
  return accounts;
}

class _Location implements ILocationRepository {
  DateTime? publishedAt;
  Duration? maxAge;
  Future<CachedTrackedLocation?>? nextSnapshot;
  Future<TrackedLocationRefreshResult>? nextSilentRefresh;
  Future<TrackedLocationRefreshResult>? nextInteractiveRefresh;
  int silentRefreshes = 0;
  int interactiveRefreshes = 0;

  @override
  Future<CachedTrackedLocation?> getCachedCurrentLocation({
    Duration maxAge = const Duration(hours: 24),
  }) async {
    this.maxAge = maxAge;
    final pending = nextSnapshot;
    nextSnapshot = null;
    if (pending != null) return pending;
    final at = publishedAt;
    return at == null
        ? null
        : CachedTrackedLocation(latitude: 1, longitude: 1, updatedAt: at);
  }

  @override
  Future<TrackedLocationRefreshResult> refreshTrackedLocation(
    String userId, {
    bool forcePublish = false,
  }) async {
    silentRefreshes++;
    final pending = nextSilentRefresh;
    nextSilentRefresh = null;
    return pending == null
        ? TrackedLocationRefreshResult.unchanged
        : await pending;
  }

  @override
  Future<TrackedLocationRefreshResult> refreshTrackedLocationWithPermission(
    String userId, {
    bool forcePublish = false,
  }) async {
    interactiveRefreshes++;
    final pending = nextInteractiveRefresh;
    nextInteractiveRefresh = null;
    return pending == null
        ? TrackedLocationRefreshResult.unavailable
        : await pending;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PreparedTimelineStore extends Fake implements FeedTimelineStore {
  _PreparedTimelineStore(this.snapshot, {this.tab = FeedTab.forYou});

  final FeedTimelineSnapshot snapshot;
  final FeedTab tab;

  @override
  Map<String, FeedTimelineSnapshot> takeRecommendations(
    AccountSessionSnapshot account,
  ) => {FeedTimelineStore.recommendationKey(tab): snapshot};

  @override
  Future<void> write(
    AccountSessionSnapshot account,
    String key,
    FeedTimelineSnapshot snapshot, {
    required bool Function() allowed,
    FeedCursor? after,
  }) async {}
}

List<FeedPost> _longFeed() => [
  for (var i = 0; i < 160; i++)
    FeedPost(
      id: 'long-$i',
      authorId: 'author',
      authorName: 'Test author',
      text: i.isEven ? 'long feed $i' : 'long feed $i\nsecond line',
      createdAt: DateTime.utc(2026),
    ),
];

Future<void> _expectSmoothScrollToStart(
  WidgetTester tester,
  ScrollController controller,
) async {
  var previous = controller.offset;
  var intermediateFrames = 0;
  for (var frame = 0; frame < 42 && controller.offset > 0; frame++) {
    await tester.pump(const Duration(milliseconds: 16));
    final offset = controller.offset;
    expect(offset, lessThanOrEqualTo(previous));
    if (offset > 0 && offset < previous) intermediateFrames++;
    previous = offset;
  }
  expect(intermediateFrames, greaterThan(5));
  expect(controller.offset, 0);
}

class _Feed implements IFeedRepository, IFeedInboxRepository {
  final calls = <FeedTab>[];
  final cursors = <FeedCursor?>[];
  Future<FeedPageResult>? next;

  @override
  Future<FeedPageResult> fetch(
    FeedTab tab, {
    required AccountSessionSnapshot account,
    FeedCursor? cursor,
  }) async {
    calls.add(tab);
    cursors.add(cursor);
    final pending = next;
    next = null;
    return pending ??
        FeedPageResult(
          posts: [
            for (var i = 0; i < 20; i++)
              FeedPost(
                id: '${tab.name}-$i',
                authorId: 'author',
                authorName: 'Test author',
                text: '${tab.name} post $i',
                createdAt: DateTime.utc(2026, 11, 13),
              ),
          ],
        );
  }

  @override
  Future<Uint8List> downloadThumbnail(
    FeedPhoto photo, {
    required FeedPost post,
    required AccountSessionSnapshot account,
    required bool Function() stillNeeded,
  }) async => throw UnimplementedError();

  @override
  Future<FeedInboxPage> getInbox(
    AccountSessionSnapshot account, {
    String? cursor,
    int limit = 20,
  }) async => throw UnimplementedError();

  @override
  Future<FeedInboxUnreadPage> getInboxUnread(
    AccountSessionSnapshot account, {
    String? cursor,
  }) async => throw UnimplementedError();

  @override
  Future<bool> markInboxRead(String receipt, AccountSessionSnapshot account) async =>
      throw UnimplementedError();
}

class _FeedWithPhotos extends _Feed implements IFeedPostRepository {
  final thumbnailReads = <String>[];

  @override
  Future<Uint8List> downloadThumbnail(
    FeedPhoto photo, {
    required FeedPost post,
    required AccountSessionSnapshot account,
    required bool Function() stillNeeded,
  }) {
    thumbnailReads.add(photo.thumbnailPath);
    return super.downloadThumbnail(
      photo,
      post: post,
      account: account,
      stillNeeded: stillNeeded,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FeedTabsRouter extends RootStackRouter {
  @override
  List<AutoRoute> get routes => [
    NamedRouteDef(
      name: 'Shell',
      path: '/',
      initial: true,
      builder: (_, _) => AutoTabsRouter(
        routes: const [
          PageRouteInfo('RecommendationsRoute'),
          PageRouteInfo('OtherTab'),
        ],
        duration: Duration.zero,
        transitionBuilder: (_, child, _) => child,
      ),
      children: [
        NamedRouteDef(
          name: 'RecommendationsRoute',
          path: 'feed',
          initial: true,
          builder: (_, _) => const RecommendationsPage(),
        ),
        NamedRouteDef(
          name: 'OtherTab',
          path: 'other',
          builder: (_, _) => const Scaffold(body: Text('other main tab')),
        ),
      ],
    ),
  ];
}
