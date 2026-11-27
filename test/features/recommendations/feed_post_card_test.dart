import 'dart:async';
import 'dart:ui' as ui;

import 'package:auto_route/auto_route.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yap_chat/core/services/services.dart';
import 'package:yap_chat/features/profile/widgets/widgets.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/features/recommendations/view/feed_post_card.dart';
import 'package:yap_chat/features/recommendations/view/feed_post_controls.dart';
import 'package:yap_chat/l10n/app_localizations.dart';
import 'package:yap_chat/repositories/feed/feed.dart';
import 'package:yap_chat/router/router.dart';
import 'package:yap_chat/router/router.gr.dart';
import 'package:yap_chat/ui/ui.dart';

void main() {
  late _Posts repository;
  late FeedActionsCubit actions;
  late FeedCubit timeline;

  setUp(() {
    repository = _Posts();
    final account = AccountSessionController(initialUserId: 'viewer').capture();
    actions = FeedActionsCubit(repository, account, () => true);
    timeline = FeedCubit(
      tab: FeedTab.forYou,
      repository: repository,
      account: account,
      isCurrentAccount: () => true,
      actions: actions,
    );
    addTearDown(actions.close);
    addTearDown(timeline.close);
  });

  Future<void> mount(
    WidgetTester tester,
    List<FeedPost> posts, {
    required ValueChanged<String> onOpen,
    double scale = 1,
    Locale locale = const Locale('en'),
    Size viewport = const Size(320, 760),
    bool details = false,
    FeedCubit? source,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = viewport;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: ListView(
            children: [
              for (final post in posts)
                FeedPostCard(
                  key: ValueKey(post.id),
                  post: post,
                  timeline: source ?? timeline,
                  visible: true,
                  details: details,
                  onOpenPost: onOpen,
                ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'post like rolls before acknowledgement and rolls back on failure',
    (tester) async {
      final reply = repository.pendingReaction = Completer();
      final haptics = <Object?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          haptics.add(call.arguments);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final post = _post(
        'author',
        reaction: (version: 0, liked: false, likes: 8),
        delivery: (
          id: 'delivery',
          expiresAt: DateTime.now().add(const Duration(minutes: 1)),
        ),
      );
      final opened = <String>[];
      await mount(tester, [post], onOpen: opened.add);
      final footer = find.byType(FeedPostFooter);
      final area = tester.getRect(footer);
      final tap = tester.getCenter(find.byIcon(Icons.favorite_border));
      await tester.tapAt(tap);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 70));
      expect(find.byIcon(Icons.favorite), findsOneWidget);
      expect(
        find.descendant(of: footer, matching: find.text('8')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: footer, matching: find.text('9')),
        findsOneWidget,
      );
      expect(actions.reactionFor(post), post.reaction);
      await tester.tapAt(tap);
      expect(haptics, ['HapticFeedbackType.lightImpact']);
      expect(repository.reactionWrites, hasLength(1));
      expect(opened, isEmpty);
      expect(tester.getRect(footer), area);

      reply.completeError(StateError('test write failure'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.favorite_border), findsOneWidget);
      expect(
        find.descendant(of: footer, matching: find.text('8')),
        findsOneWidget,
      );
      expect(haptics, hasLength(1));
      expect(repository.postReads, isEmpty);
    },
  );

  testWidgets(
    'repost attribution uses theme colors outside friends and details',
    (tester) async {
      final post = _post(
        'author',
        repostedBy: (username: 'reposter', authorId: 'resharer-id'),
      );
      const ru = Locale('ru');
      final label = find.byWidgetPredicate(
        (widget) =>
            widget is Text &&
            widget.textSpan?.toPlainText() == '@reposter поделился',
      );
      await mount(tester, [post], onOpen: (_) {}, locale: ru);
      final attribution = tester.widget<Text>(label);
      final colors = Theme.of(tester.element(label)).colorScheme;
      final span = attribution.textSpan! as TextSpan;
      final handle = span.children!.first as TextSpan;
      expect(handle.style?.color, colors.primary);
      expect(attribution.style?.color, colors.outline);
      expect(attribution.style?.fontWeight, FontWeight.w500);

      await mount(tester, [post], onOpen: (_) {}, locale: ru, details: true);
      expect(label, findsNothing);

      final friends = FeedCubit(
        tab: FeedTab.friends,
        repository: repository,
        account: timeline.account,
        isCurrentAccount: () => true,
        actions: actions,
      );
      addTearDown(friends.close);
      await mount(tester, [post], onOpen: (_) {}, locale: ru, source: friends);
      expect(label, findsNothing);
    },
  );

  testWidgets('tapping the repost handle opens the reposter profile', (
    tester,
  ) async {
    final post = _post(
      'author',
      repostedBy: (username: 'reposter', authorId: 'resharer-id'),
    );
    final opened = <String>[];
    final router = RootStackRouter.build(
      routes: [
        NamedRouteDef(
          name: AuthGateRoute.name,
          path: '/',
          builder: (_, _) => const AutoRouter(),
          children: [
            NamedRouteDef(
              name: 'FeedFixture',
              path: '',
              builder: (_, _) => Scaffold(
                body: FeedPostCard(
                  post: post,
                  timeline: timeline,
                  visible: true,
                  onOpenPost: opened.add,
                ),
              ),
            ),
            NamedRouteDef(
              name: ViewedProfileRoute.name,
              path: 'profile',
              builder: (_, data) => Scaffold(
                body: Text(data.argsAs<ViewedProfileRouteArgs>().userId),
              ),
            ),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp.router(
        locale: const Locale('en'),
        routerConfig: router.config(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    );
    await tester.pumpAndSettle();
    final text = find.text('@reposter shared', findRichText: true);
    final paragraph = tester.renderObject<RenderParagraph>(text);
    final handle = paragraph
        .getBoxesForSelection(
          const TextSelection(baseOffset: 0, extentOffset: 9),
        )
        .single
        .toRect();
    await tester.tapAt(paragraph.localToGlobal(handle.center));
    await tester.pumpAndSettle();
    expect(find.text('resharer-id'), findsOneWidget);
    expect(opened, isEmpty);
  });

  testWidgets('quoted preview opens and reacts to the correct post', (
    tester,
  ) async {
    const liked = (version: 2, liked: true, likes: 9);
    final original = _post('original', text: 'original body', reaction: liked);
    final quote = _post('quote', text: 'quote body', original: original);
    final opened = <String>[];
    await mount(tester, [quote], onOpen: opened.add);

    final preview = find.byType(FeedQuotePreview);
    final like = find.descendant(
      of: preview,
      matching: find.byIcon(Icons.favorite),
    );
    expect(repository.postReads, isEmpty);
    expect(find.descendant(of: preview, matching: find.text('9')), findsOne);

    await tester.tap(find.text('original body', findRichText: true));
    await tester.tap(
      find.descendant(
        of: preview,
        matching: find.byIcon(Icons.chat_bubble_outline),
      ),
    );
    await tester.tap(find.text('quote body', findRichText: true));
    expect(opened, [original.id, original.id, quote.id]);

    final likePosition = tester.getCenter(like);
    await tester.tapAt(likePosition);
    await tester.pump();
    await tester.tapAt(likePosition);
    expect(repository.postReads, [original.id]);
    expect(repository.reactionWrites, isEmpty);
    repository.postRead.complete(
      _post(
        'original',
        reaction: liked,
        delivery: (
          id: 'original-delivery',
          expiresAt: DateTime.now().add(const Duration(minutes: 1)),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(repository.reactionWrites, [
      ('original-delivery', FeedPostAction.unlike, 2),
    ]);
    expect(find.descendant(of: preview, matching: find.text('8')), findsOne);
    expect(opened, hasLength(3));
    expect(actions.reactionFor(quote), quote.reaction);
  });

  testWidgets('a plain repost opens its own post outside the shared preview', (
    tester,
  ) async {
    final original = _post('original', text: 'original body');
    final repost = _post('reposter', text: '', original: original);
    final opened = <String>[];
    await mount(tester, [repost], onOpen: opened.add);

    final preview = find.byType(FeedQuotePreview);
    expect(preview, findsOneWidget);
    await tester.tap(find.text('original body', findRichText: true));
    final outsidePreview = tester.getTopLeft(preview) + const Offset(-8, 20);
    await tester.tapAt(outsidePreview);
    expect(opened, [original.id, repost.id]);
    expect(repository.postReads, isEmpty);
  });

  testWidgets('an absent quoted post has an unavailable frame', (tester) async {
    final quote = FeedPost(
      id: 'quote',
      authorId: 'author',
      authorName: 'author',
      text: 'quote body',
      createdAt: DateTime.utc(2026),
      isRepost: true,
    );
    await mount(tester, [quote], onOpen: (_) {});
    expect(
      find.descendant(
        of: find.byType(FeedQuotePreview),
        matching: find.text('post unavailable'),
      ),
      findsOneWidget,
    );
    expect(repository.postReads, isEmpty);
  });

  testWidgets('losing access to the quote stops a pending nested action', (
    tester,
  ) async {
    final original = _post('original', text: 'original body');
    final quote = _post('quote', original: original);
    await mount(tester, [quote], onOpen: (_) {});
    await tester.tap(
      find.descendant(
        of: find.byType(FeedQuotePreview),
        matching: find.byIcon(Icons.favorite),
      ),
    );
    expect(repository.postReads, [original.id]);

    actions.peerBlocked(quote.authorId);
    repository.postRead.complete(
      _post(
        'original',
        reaction: (version: 1, liked: true, likes: 2),
        delivery: (
          id: 'original-delivery',
          expiresAt: DateTime.now().add(const Duration(minutes: 1)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(repository.reactionWrites, isEmpty);
    expect(find.text('original body', findRichText: true), findsNothing);
  });

  for (final revokeDuringRefresh in [false, true]) {
    testWidgets(
      revokeDuringRefresh
          ? 'the quoted gallery hides a photo removed by a fresh projection'
          : 'the quoted gallery hides a photo after blocking its author',
      (tester) async {
        const photo = FeedPhoto(id: 'photo', thumbnailPath: 'quote-preview');
        final original = _post(
          'original',
          name: 'original author',
          photos: [photo],
        );
        final quote = _post('quote', name: 'quote author', original: original);
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder).drawPaint(ui.Paint()..color = Colors.blue);
        final picture = recorder.endRecording();
        final preview = picture.toImageSync(16, 16);
        actions.thumbnailFrames.store(
          original,
          photo.thumbnailPath,
          16,
          preview,
        );
        preview.dispose();
        picture.dispose();

        final opened = <String>[];
        await mount(tester, [quote], onOpen: opened.add);
        await tester.tap(find.bySemanticsLabel('open photo'));
        await tester.pumpAndSettle();
        final header = tester.widget<MediaGalleryHeader>(
          find.byType(MediaGalleryHeader),
        );
        expect(header.name, original.authorName);
        expect(repository.galleryPosts, [original.id]);
        expect(opened, isEmpty);

        if (revokeDuringRefresh) {
          final visible = quote.retainVisible(
            (post) => post.id != original.id,
          )!;
          await mount(tester, [visible], onOpen: opened.add);
        } else {
          actions.peerBlocked(original.authorId);
        }
        await tester.pumpAndSettle();
        expect(find.byType(MediaGalleryHeader), findsNothing);
      },
    );
  }

  testWidgets('quoted photos scroll to the frame through the initial insets', (
    tester,
  ) async {
    const photos = [
      FeedPhoto(id: 'wide', thumbnailPath: 'wide', width: 1600, height: 900),
      FeedPhoto(id: 'tall', thumbnailPath: 'tall', width: 900, height: 1200),
      FeedPhoto(id: 'square', thumbnailPath: 'square', width: 900, height: 900),
    ];
    final original = _post('original', photos: photos);
    final quote = _post('quote', original: original);
    final opened = <String>[];
    await mount(tester, [quote], onOpen: opened.add);
    final preview = find.byType(FeedQuotePreview);
    final viewport = find.descendant(
      of: preview,
      matching: find.byType(ListView),
    );
    final frame = find.descendant(of: preview, matching: find.byType(Card));
    final bounds = tester.getRect(viewport);
    final shape = tester.widget<Card>(frame).shape! as RoundedRectangleBorder;
    final colors = Theme.of(tester.element(frame)).colorScheme;
    expect(shape.side, BorderSide(color: colors.primary, width: .5));
    expect(bounds.left, tester.getTopLeft(frame).dx);
    expect(bounds.right, tester.getTopRight(frame).dx);
    expect(bounds.height, greaterThan(120));
    final timestamp = find.descendant(
      of: preview,
      matching: find.byType(FeedTimestamp),
    );
    expect(timestamp, findsOneWidget);
    expect(
      tester.widget<FeedTimestamp>(timestamp).timestamp,
      feedRelativeTime(tester.element(timestamp), original.createdAt),
    );
    final row = find.descendant(
      of: preview,
      matching: find.byType(FeedPostAuthorAvatar),
    );
    final likeButton = find.descendant(
      of: preview,
      matching: find.widgetWithIcon(FeedActionButton, Icons.favorite),
    );
    final like = find.descendant(
      of: likeButton,
      matching: find.byIcon(Icons.favorite),
    );
    final count = find.descendant(of: likeButton, matching: find.byType(Text));
    final margin = tester
        .widget<Card>(frame)
        .margin!
        .resolve(TextDirection.ltr);
    final topInset =
        tester.getTopLeft(row).dy - tester.getTopLeft(frame).dy - margin.top;
    final iconBottom = tester.getBottomLeft(like).dy;
    final countBottom = tester.getBottomLeft(count).dy;
    final bottomInset =
        tester.getBottomLeft(frame).dy -
        (iconBottom > countBottom ? iconBottom : countBottom);
    expect(bottomInset, closeTo(topInset, 1));

    final wide = find.byKey(const ValueKey('wide'));
    final tall = find.byKey(const ValueKey('tall'));
    expect(tester.getTopLeft(wide).dx, closeTo(bounds.left + 10, .01));
    expect(tester.getSize(wide).height, tester.getSize(tall).height);
    expect(tester.getSize(wide).aspectRatio, greaterThan(1));
    expect(tester.getSize(tall).aspectRatio, closeTo(.75, .01));
    await tester.drag(viewport, const Offset(-75, 0));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(wide).dx, lessThan(bounds.left));
    expect(tester.getTopRight(wide).dx, greaterThan(bounds.left));
    expect(opened, isEmpty);

    await mount(
      tester,
      [quote],
      onOpen: opened.add,
      viewport: const Size(640, 320),
    );
    expect(tester.getSize(viewport).height, lessThan(bounds.height));
    expect(tester.takeException(), isNull);
  });

  for (final placement in ['timeline', 'details', 'repost']) {
    testWidgets('single photos align with the text in $placement', (
      tester,
    ) async {
      const viewport = Size(320, 760);
      for (final (width, height) in [(900, 1200), (1600, 900), (900, 6000)]) {
        final post = _post(
          'original',
          text: 'photo caption',
          photos: [
            FeedPhoto(
              id: 'single-photo',
              thumbnailPath: 'single-photo',
              width: width,
              height: height,
            ),
          ],
        );
        final card = placement == 'repost'
            ? _post('repost', text: '', original: post)
            : post;
        await mount(
          tester,
          [card],
          onOpen: (_) {},
          viewport: viewport,
          details: placement == 'details',
        );
        final body = find.text(post.text);
        final photo = find.byKey(const ValueKey('single-photo'));
        final text = tester.widget<Text>(body);
        final style = text.textSpan?.style ?? text.style;
        final frame = tester.getRect(photo);
        expect(frame.left, closeTo(tester.getTopLeft(body).dx, .01));
        expect(frame.right, closeTo(tester.getTopRight(body).dx, .01));
        expect(style?.fontWeight, FontWeight.w500);
        expect(style?.fontFamily, 'RobotoFlex');
        if (height == 6000) {
          expect(frame.height, lessThan(viewport.height * .6));
        } else {
          expect(frame.width / frame.height, closeTo(width / height, .01));
        }

        await mount(
          tester,
          [card],
          onOpen: (_) {},
          viewport: const Size(640, 320),
          details: placement == 'details',
        );
        final landscape = tester.getSize(photo);
        expect(landscape.height, lessThanOrEqualTo(128));
        expect(landscape.width, lessThanOrEqualTo(300));
        expect(landscape.aspectRatio > 1, width > height);
        expect(tester.takeException(), isNull);
      }
    });
  }

  testWidgets(
    'a one-line author header sits slightly above the avatar center',
    (tester) async {
      final original = _post(
        'original',
        name: 'original author',
        nearby: false,
      );
      final repost = _post(
        'repost',
        text: '',
        original: original,
        nearby: false,
      );
      await mount(tester, [repost], onOpen: (_) {});
      final lines = find.byType(FeedPostAuthorLine);
      final avatars = find.byType(FeedPostAuthorAvatar);
      for (var index = 0; index < 2; index++) {
        final line = lines.at(index);
        final name = find.descendant(
          of: line,
          matching: find.byType(FeedPostAuthorName),
        );
        final time = find.descendant(
          of: line,
          matching: find.byType(FeedTimestamp),
        );
        final row = find.descendant(of: line, matching: find.byType(Row));
        expect(_baseline(tester, time), closeTo(_baseline(tester, name), .01));
        expect(
          tester.getCenter(avatars.at(index)).dy - tester.getCenter(row).dy,
          inInclusiveRange(.5, 4),
        );
      }
    },
  );

  testWidgets('details reuse the location and action layout of the timeline', (
    tester,
  ) async {
    final post = _post('author', coordinates: (latitude: 1, longitude: 2));
    final name = find.text(post.authorName!);
    final location = find.text('location');
    final menu = find.byTooltip('post options');
    final follow = find.byType(PrimaryIconButton);
    final footer = find.byType(FeedPostFooter);
    final like = find.byIcon(Icons.favorite);
    await mount(tester, [post], onOpen: (_) {});
    final locationStyle = tester.widget<Text>(location).style;
    final locationOffset =
        tester.getTopLeft(location) - tester.getTopLeft(name);
    final menuLeft = tester.getTopLeft(menu).dx;
    final followLeft = tester.getTopLeft(follow).dx;
    final likeInset = tester.getTopLeft(like).dx - tester.getTopLeft(footer).dx;

    await mount(tester, [post], onOpen: (_) {}, details: true);
    expect(tester.widget<Text>(location).style, locationStyle);
    expect(
      tester.getTopLeft(location) - tester.getTopLeft(name),
      locationOffset,
    );
    expect(tester.getTopLeft(menu).dx, menuLeft);
    expect(tester.getTopLeft(follow).dx, followLeft);
    expect(
      tester.getTopLeft(like).dx - tester.getTopLeft(footer).dx,
      likeInset,
    );
    expect(
      tester.getTopLeft(find.text(post.text)).dx,
      tester.getTopLeft(find.byType(FeedPostAuthorAvatar)).dx,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('long names and large counters fit on a compact card at 200%', (
    tester,
  ) async {
    final post = _post('author', name: 'очень длинное имя автора публикации');
    await mount(
      tester,
      [post],
      onOpen: (_) {},
      scale: 2,
      locale: const Locale('ru'),
    );
    final avatar = find.byType(FeedPostAuthorAvatar);
    final text = find.text(post.text);
    final footer = find.byType(FeedPostFooter);
    final share = find.byIcon(Icons.share_outlined);
    final like = find.byIcon(Icons.favorite);
    final name = find.text(post.authorName!);
    final date = find.text(
      MaterialLocalizations.of(tester.element(name))
          .formatCompactDate(post.createdAt.toLocal()),
    );
    final follow = find.byType(PrimaryIconButton);
    expect(
      tester.getTopLeft(text).dx,
      greaterThan(tester.getTopRight(avatar).dx),
    );
    expect(tester.getRect(footer).contains(tester.getCenter(share)), isTrue);
    expect(
      (tester.getCenter(share).dy - tester.getCenter(like).dy).abs(),
      lessThan(24),
    );
    expect(find.text('12к'), findsOneWidget);
    expect(_baseline(tester, date), closeTo(_baseline(tester, name), .01));
    expect(
      tester
          .renderObject<RenderBox>(date)
          .getMaxIntrinsicWidth(double.infinity),
      lessThanOrEqualTo(tester.getSize(date).width + .5),
    );
    expect(
      tester.getTopRight(date).dx,
      lessThanOrEqualTo(tester.getTopLeft(follow).dx),
    );
    expect(tester.getTopRight(name).dx, lessThan(tester.getTopLeft(date).dx));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'author line centers beside the avatar only when there is no location',
    (tester) async {
      final posts = [
        _post(
          'exact',
          name: 'first',
          coordinates: (latitude: 1, longitude: 2),
          repostedBy: (username: 'reposter', authorId: null),
        ),
        _post('nearby', name: 'second'),
        _post('none', name: 'third', nearby: false),
      ];
      await mount(
        tester,
        posts,
        onOpen: (_) {},
        viewport: const Size(360, 760),
      );
      for (final (index, post) in posts.indexed) {
        final card = find.byKey(ValueKey(post.id));
        final avatar = find.descendant(
          of: card,
          matching: find.byType(FeedPostAuthorAvatar),
        );
        final name = find.text(post.authorName!);
        final follow = find.descendant(
          of: card,
          matching: find.byType(PrimaryIconButton),
        );
        final menu = find.descendant(
          of: card,
          matching: find.byTooltip('post options'),
        );
        if (index < 2) {
          expect(
            tester.getTopLeft(name).dy,
            closeTo(tester.getTopLeft(avatar).dy, .01),
          );
        } else {
          final authorLine = find.descendant(
            of: card,
            matching: find.byType(FeedPostAuthorLine),
          );
          expect(
            tester.getCenter(authorLine).dy,
            closeTo(tester.getCenter(avatar).dy, .01),
          );
        }
        expect(tester.getTopLeft(follow).dy, tester.getTopLeft(avatar).dy);
        expect(tester.getTopLeft(menu).dy, tester.getTopLeft(avatar).dy);
        expect(tester.getTopLeft(menu).dx, tester.getTopRight(follow).dx);
        expect(
          tester
              .getTopRight(
                find.descendant(
                  of: card,
                  matching: find.byIcon(Icons.more_vert),
                ),
              )
              .dx,
          348,
        );
        final label = index == 0
            ? find.text('location')
            : find.text('near you');
        if (index < 2) {
          final leading = index == 0 ? find.byIcon(Icons.place_rounded) : label;
          expect(
            tester.getTopLeft(leading).dx,
            tester.getTopLeft(name).dx - (index == 0 ? 3 : 0),
          );
          expect(
            tester.getTopLeft(label).dy - tester.getBottomLeft(name).dy,
            lessThan(5),
          );
        }
      }
      final exact = find.widgetWithText(TextButton, 'location');
      expect(
        tester.widget<TextButton>(exact).style!.overlayColor!.resolve({
          WidgetState.pressed,
        }),
        Colors.transparent,
      );
      expect(
        tester.widget<Text>(find.text('location')).style!.fontWeight,
        FontWeight.w700,
      );
      final first = find.byKey(const ValueKey('post-exact'));
      final heart = find.descendant(
        of: first,
        matching: find.byIcon(Icons.favorite),
      );
      final count = find.descendant(of: first, matching: find.text('12k'));
      expect(
        tester.getTopLeft(heart).dx,
        tester.getTopLeft(find.text('first')).dx,
      );
      expect(
        tester.getCenter(count).dy,
        closeTo(tester.getCenter(heart).dy, .01),
      );
      expect(tester.getTopLeft(count).dx - tester.getTopRight(heart).dx, 5);
      expect(tester.widget<Icon>(heart).size, 22);
      expect(
        tester.widget<Text>(count).style,
        isA<TextStyle>()
            .having((style) => style.fontSize, 'size', 14)
            .having((style) => style.fontWeight, 'weight', FontWeight.w600),
      );
    },
  );

  testWidgets('plain addresses and linked words open their URLs from a post', (
    tester,
  ) async {
    const launcher = MethodChannel('plugins.flutter.io/url_launcher');
    final urls = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(launcher, (call) async {
      urls.add(call.arguments['url'] as String);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));
    final opened = <String>[];
    await mount(tester, [
      _post('first', text: 'example.com'),
      _post(
        'second',
        text: 'article',
        links: [
          (start: 0, end: 7, url: Uri.parse('https://example.com/article')),
        ],
      ),
    ], onOpen: opened.add);

    for (final label in ['example.com', 'article']) {
      final text = find.text(label);
      final colors = Theme.of(tester.element(text)).colorScheme;
      final span = tester.widget<Text>(text).textSpan! as TextSpan;
      expect(span.children!.single.style!.color, colors.primary);
      await tester.tapAt(tester.getTopLeft(text) + const Offset(8, 8));
      await tester.pumpAndSettle();
    }
    expect(urls, ['https://example.com', 'https://example.com/article']);
    expect(opened, isEmpty);
  });

  testWidgets('the location opens the map and a stale tap cannot reopen it', (
    tester,
  ) async {
    const launcher = MethodChannel('plugins.flutter.io/url_launcher');
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(launcher, (
      call,
    ) async {
      calls.add(call);
      return true;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        launcher,
        null,
      ),
    );
    final post = _post('author', coordinates: (latitude: 1, longitude: 2));
    final opened = <String>[];
    await mount(tester, [post], onOpen: opened.add);
    final location = find.widgetWithText(TextButton, 'location');
    final staleTap = tester.widget<TextButton>(location).onPressed!;
    await tester.tap(location);
    await tester.pumpAndSettle();
    expect(calls, hasLength(1));
    expect(calls.single.arguments['url'], 'geo:1.0,2.0?q=1.0,2.0');
    actions.friendshipRemoved(post.authorId);
    staleTap();
    await tester.pumpAndSettle();
    expect(calls, hasLength(1));
    expect(find.text('near you'), findsOneWidget);
    expect(opened, isEmpty);
  });

  testWidgets('the tapped duplicate avatar flies on push and on pop', (
    tester,
  ) async {
    const path = 'avatars/feed-hero.png';
    final posts = [
      _post('same', id: 'one', avatarPath: path),
      _post('same', id: 'two', avatarPath: path),
    ];
    final router = RootStackRouter.build(
      routes: [
        NamedRouteDef(
          name: AuthGateRoute.name,
          path: '/',
          builder: (_, _) => const AutoRouter(),
          children: [
            NamedRouteDef(
              name: 'FeedFixture',
              path: '',
              builder: (_, _) => Scaffold(
                body: Builder(
                  builder: (context) => ListView(
                    children: [
                      for (final post in posts)
                        FeedPostCard(
                          post: post,
                          timeline: timeline,
                          visible: ModalRoute.isCurrentOf(context) == true,
                          onOpenPost: (_) {},
                        ),
                    ],
                  ),
                ),
              ),
            ),
            NamedRouteDef(
              name: ViewedProfileRoute.name,
              path: 'profile',
              builder: (_, _) {
                final snapshot = ProfileAvatarHero.snapshotFor('same')!;
                return Scaffold(
                  body: Center(
                    child: ProfileAvatarHero(
                      avatarStoragePath: snapshot.avatarStoragePath,
                      child: const UserAvatar(size: 176),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router.config(
          navigatorObservers: createAppNavigatorObservers,
        ),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
      ),
    );
    await tester.pumpAndSettle();
    final avatars = find.byType(FeedPostAuthorAvatar);
    final midpoint =
        (tester.getCenter(avatars.first).dy +
            tester.getCenter(avatars.last).dy) /
        2;
    await tester.tap(avatars.last);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    final flight = find.byKey(const ValueKey('profile-photo-flight-clip'));
    expect(flight, findsOneWidget);
    expect(tester.getCenter(flight).dy, greaterThan(midpoint));
    await tester.pumpAndSettle();
    router.innerRouterOf<StackRouter>(AuthGateRoute.name)!.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(flight, findsOneWidget);
    await tester.pumpAndSettle();
    expect(avatars, findsNWidgets(2));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    router.dispose();
  });

  testWidgets(
    'blank card space opens the post while author and menu use their own targets',
    (tester) async {
      final opened = <String>[];
      final post = _post('viewer');
      await mount(tester, [post], onOpen: opened.add);
      await tester.tap(find.byType(FeedPostAuthorAvatar));
      await tester.tap(find.text(post.authorName!));
      await tester.tap(find.byTooltip('post options'));
      await tester.pumpAndSettle();
      expect(opened, isEmpty);
      expect(find.byType(ProfileActionSheetContent), findsOneWidget);
      await tester.tapAt(const Offset(30, 100));
      await tester.pumpAndSettle();
      final origin = tester.getTopLeft(find.byType(FeedPostCard));
      await tester.tapAt(origin + const Offset(6, 20));
      expect(opened, [post.id]);
    },
  );

  testWidgets('a tap on an unloaded photo stays inside the feed card', (
    tester,
  ) async {
    final opened = <String>[];
    final post = _post(
      'viewer',
      photos: const [FeedPhoto(id: 'photo', thumbnailPath: 'photo')],
    );
    await mount(tester, [post], onOpen: opened.add);
    await tester.tap(find.byIcon(Icons.image_outlined));
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
  });

  testWidgets(
    'unfollow requires confirmation and preserves the button while pending',
    (tester) async {
      await mount(tester, [_post('author')], onOpen: (_) {});
      final button = find.byType(PrimaryIconButton);
      final size = tester.getSize(button);
      expect(tester.widget<PrimaryIconButton>(button).muted, isTrue);
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(repository.writes, isEmpty);
      await tester.tap(find.text('cancel'));
      await tester.pumpAndSettle();
      expect(repository.writes, isEmpty);

      await tester.tap(button);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(FilledButton),
        ),
      );
      await tester.pumpAndSettle();
      expect(repository.writes, hasLength(1));
      expect(tester.getSize(button), size);
      expect(tester.widget<PrimaryIconButton>(button).muted, isTrue);
      expect(tester.widget<PrimaryIconButton>(button).busy, isTrue);
      await tester.tap(button);
      expect(repository.writes, hasLength(1));
      repository.writes.single.complete((
        version: 1,
        following: false,
        canFollow: true,
      ));
      await tester.pumpAndSettle();
      expect(tester.getSize(button), size);
      expect(tester.widget<PrimaryIconButton>(button).muted, isFalse);
    },
  );
}

double _baseline(WidgetTester tester, Finder text) {
  final paragraph = tester.renderObject<RenderBox>(text);
  return tester.getTopLeft(text).dy +
      paragraph.getDryBaseline(
        BoxConstraints.tight(paragraph.size),
        TextBaseline.alphabetic,
      )!;
}

FeedPost _post(
  String author, {
  String? id,
  String name = 'author name',
  bool nearby = true,
  FeedCoordinates? coordinates,
  String? avatarPath,
  FeedRepostAttribution? repostedBy,
  List<FeedPhoto> photos = const [],
  String text = 'short post',
  List<FeedLinkRange> links = const [],
  FeedPost? original,
  FeedReaction reaction = (version: 0, liked: true, likes: 12000),
  FeedDelivery? delivery,
}) => FeedPost(
  id: id ?? 'post-$author',
  authorId: author,
  authorName: name,
  text: text,
  links: links,
  createdAt: DateTime.utc(2020, 7, 31),
  nearby: nearby,
  coordinates: coordinates,
  avatarPath: avatarPath,
  repostedBy: repostedBy,
  photos: photos,
  reaction: reaction,
  isRepost: original != null,
  original: original,
  delivery: delivery,
  commentCount: 452100000,
  viewCount: 10000000000,
  follow: (version: 0, following: true, canFollow: true),
);

class _Posts extends MockFeedRepository
    implements IFeedPostRepository, IFeedPublicationRepository {
  final writes = <Completer<FeedFollowState>>[];
  late final postRead = Completer<FeedPost?>();
  final postReads = <String>[];
  final reactionWrites = <(String, FeedPostAction, int)>[];
  Completer<({int version, bool liked})>? pendingReaction;
  final galleryPosts = <String>[];

  @override
  Future<Uint8List> downloadPhoto(
    FeedPhoto photo, {
    required FeedPost post,
    required AccountSessionSnapshot account,
    required bool Function() stillNeeded,
  }) async {
    galleryPosts.add(post.id);
    throw StateError('The test uses the cached preview');
  }

  @override
  Future<FeedPost?> getPost(String id, AccountSessionSnapshot account) {
    postReads.add(id);
    return postRead.future;
  }

  @override
  Future<({int version, bool liked})> act(
    FeedDelivery delivery,
    FeedPostAction action,
    int version,
    String requestId,
    AccountSessionSnapshot account,
  ) async {
    reactionWrites.add((delivery.id, action, version));
    if (pendingReaction case final pending?) return pending.future;
    return (version: version + 1, liked: action == FeedPostAction.like);
  }

  @override
  Future<FeedFollowState> setFollow(
    String authorId,
    FeedFollowState current,
    String requestId,
    AccountSessionSnapshot account,
  ) {
    final write = Completer<FeedFollowState>();
    writes.add(write);
    return write.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
