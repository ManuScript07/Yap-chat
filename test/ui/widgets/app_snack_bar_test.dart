import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yap_chat/ui/ui.dart';

void main() {
  testWidgets('the whole snackbar moves and fades in and out', (tester) async {
    final context = await _page(tester);
    showAppSnackBar(
      context,
      message: 'saved',
      duration: const Duration(seconds: 1),
    );
    await tester.pump();
    final opacity = _motionFor('saved');
    double alpha() => tester.widget<FadeTransition>(opacity).opacity.value;
    double top() => tester.getTopLeft(find.text('saved')).dy;

    final start = top();
    expect(alpha(), 0);
    await tester.pump(const Duration(milliseconds: 90));
    expect(alpha(), allOf(greaterThan(0), lessThan(1)));
    final intermediate = top();
    expect(intermediate, lessThan(start));
    await tester.pump(const Duration(milliseconds: 171));
    expect(alpha(), 1);
    final resting = top();
    expect(resting, lessThan(intermediate));

    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 111));
    expect(alpha(), allOf(greaterThan(0), lessThan(1)));
    expect(top(), greaterThan(resting));
    await tester.pump(const Duration(milliseconds: 110));
    expect(find.text('saved'), findsNothing);
  });

  testWidgets('queued notices stay in order and the new action fires once', (
    tester,
  ) async {
    final context = await _page(tester);
    showAppSnackBar(context, message: 'first');
    await tester.pumpAndSettle();
    final standardHeight = tester.getSize(find.byType(SnackBar)).height;
    showAppSnackBar(context, message: 'next');
    await tester.pump(const Duration(milliseconds: 60));
    var count = 0;
    showAppSnackBar(
      context,
      message: 'latest',
      actionLabel: 'open',
      onActionPressed: () => count++,
    );
    await tester.pumpAndSettle();
    expect(find.text('first'), findsNothing);
    expect(find.text('next'), findsOneWidget);
    expect(find.text('latest'), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('next'), findsNothing);
    expect(find.text('latest'), findsOneWidget);
    expect(
      tester.getSize(find.byType(SnackBar)).height,
      lessThanOrEqualTo(standardHeight + 4),
    );
    final open = find.text('open');
    expect(
      DefaultTextStyle.of(tester.element(open)).style.fontWeight,
      FontWeight.w700,
    );
    await tester.tap(open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(count, 1);
    expect(find.text('latest'), findsNothing);
  });

  testWidgets('large text and reduced motion keep the action reachable', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 480);
    addTearDown(tester.view.reset);
    final context = await _page(tester, scale: 2.2, disableAnimations: true);
    var opened = false;
    showAppSnackBar(
      context,
      message: 'the post has been published and can now be opened',
      actionLabel: 'open',
      onActionPressed: () => opened = true,
    );
    await tester.pumpAndSettle();
    final open = find.widgetWithText(TextButton, 'open');
    expect(open, findsOneWidget);
    expect(
      tester.getRect(open).overlaps(Offset.zero & const Size(320, 480)),
      isTrue,
      reason: 'action rect: ${tester.getRect(open)}',
    );
    expect(open.hitTestable(), findsOneWidget);
    expect(_motionFor('open'), findsNothing);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(opened, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the publishing notice stays above navigation and swipes away', (
    tester,
  ) async {
    const navigation = ValueKey('bottom-navigation');
    final context = await _page(
      tester,
      bottomNavigationBar: const SizedBox(key: navigation, height: 60),
    );
    showAppSnackBar(
      context,
      message: 'published',
      bottomMargin: 4,
      dismissDirection: DismissDirection.horizontal,
      actionLabel: 'open',
      onActionPressed: () => fail('a swipe must not activate the action'),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getBottomLeft(find.byType(SnackBar)).dy,
      lessThanOrEqualTo(tester.getTopLeft(find.byKey(navigation)).dy),
    );
    final notice = find.text('published');
    await tester.drag(notice, const Offset(-560, 0));
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
  });

  testWidgets('a downward swipe travels past the system navigation inset', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 640);
    tester.view.viewPadding = const FakeViewPadding(bottom: 24);
    tester.view.padding = const FakeViewPadding(bottom: 24);
    addTearDown(tester.view.reset);
    const navigation = ValueKey('bottom-navigation');
    final context = await _page(
      tester,
      bottomNavigationBar: const SizedBox(key: navigation, height: 62),
    );
    showAppSnackBar(context, message: 'saved');
    await tester.pumpAndSettle();
    final notice = find.text('saved');
    final rest = tester.getTopLeft(notice).dy;
    final gesture = await tester.startGesture(tester.getCenter(notice));
    await gesture.moveBy(const Offset(0, 24));
    await tester.pump(const Duration(milliseconds: 16));
    await gesture.moveBy(const Offset(0, 30));
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.getTopLeft(notice).dy, greaterThan(rest));
    await gesture.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 70));
    expect(
      tester.getTopLeft(notice).dy,
      greaterThan(tester.getTopLeft(find.byKey(navigation)).dy),
    );
    await tester.pump(const Duration(milliseconds: 140));
    expect(tester.getTopLeft(notice).dy, greaterThanOrEqualTo(640));
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
  });
}

Finder _motionFor(String text) => find.ancestor(
  of: find.text(text),
  matching: find.byWidgetPredicate(
    (widget) =>
        widget is FadeTransition &&
        widget.child is SlideTransition &&
        (widget.child as SlideTransition).child is SnackBar,
  ),
);

Future<BuildContext> _page(
  WidgetTester tester, {
  double scale = 1,
  bool disableAnimations = false,
  Widget? bottomNavigationBar,
}) async {
  late BuildContext context;
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          disableAnimations: disableAnimations,
        ),
        child: child!,
      ),
      home: Scaffold(
        bottomNavigationBar: bottomNavigationBar,
        body: Builder(
          builder: (value) {
            context = value;
            return const SizedBox();
          },
        ),
      ),
    ),
  );
  return context;
}
