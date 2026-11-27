import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image/image.dart' as image;
import 'package:yap_chat/core/services/services.dart';
import 'package:yap_chat/features/recommendations/recommendations.dart';
import 'package:yap_chat/features/recommendations/view/feed_composer_text.dart';
import 'package:yap_chat/l10n/app_localizations.dart';
import 'package:yap_chat/repositories/repositories.dart';
import 'package:yap_chat/ui/ui.dart';

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;
  for (final completion in [
    'background',
    'reopened',
    'immediate',
    'accessible',
    'cancelled',
  ]) {
    final staleDraft = completion == 'reopened';
    final accessible = completion == 'accessible';
    final immediate = completion == 'immediate' || accessible;
    final cancelled = completion == 'cancelled';
    testWidgets(
      'publishing preserves the location choice with $completion delivery',
      (tester) async {
        tester.view.physicalSize = completion == 'background'
            ? const Size(640, 680)
            : const Size(640, 390);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        if (accessible) {
          tester.platformDispatcher.accessibilityFeaturesTestValue =
              const FakeAccessibilityFeatures(accessibleNavigation: true);
          addTearDown(
            tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
          );
        }
        final accounts = AccountSessionController(initialUserId: 'viewer');
        final location = _Location();
        final previewDirectory = completion == 'background'
            ? Directory.systemTemp.createTempSync('feed-composer-preview-')
            : null;
        if (previewDirectory != null) {
          addTearDown(() => previewDirectory.deleteSync(recursive: true));
        }
        final publisher = _Publisher(
          staleDraft
              ? FeedSubmission(
                  id: 'draft',
                  text: 'saved draft',
                  language: 'en',
                  locationRequested: true,
                  location: (latitude: 1, longitude: 2),
                  locationCapturedAt: DateTime.now().subtract(
                    const Duration(minutes: 31),
                  ),
                )
              : null,
          finishOnEnqueue: immediate,
          previewDirectory: previewDirectory,
        );
        addTearDown(publisher.changes.close);
        addTearDown(publisher.results.close);
        String? openedPost;
        await tester.pumpWidget(
          MultiRepositoryProvider(
            providers: [
              RepositoryProvider<AccountSessionController>.value(
                value: accounts,
              ),
              RepositoryProvider<FeedPostPublisher>.value(value: publisher),
              RepositoryProvider<ILocationRepository>.value(value: location),
              RepositoryProvider<IFeedRepository>.value(
                value: const MockFeedRepository(),
              ),
            ],
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (_, child) => FeedPublishingFeedback(
                openPost: (id) => openedPost = id,
                child: child!,
              ),
              home: const Scaffold(body: SizedBox.shrink()),
            ),
          ),
        );
        final navigator = tester.state<NavigatorState>(find.byType(Navigator));
        void open() => unawaited(
          navigator.push<void>(
            MaterialPageRoute(builder: (_) => const FeedComposerPage()),
          ),
        );
        open();
        final text = find.byType(TextField);
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(text).enabled, isTrue);
        await tester.enterText(text, 'a publication');
        final toggles = find.byType(SettingsToggleRow);
        final attach = toggles.at(0);
        final audience = toggles.at(1);
        final publish = find.widgetWithText(FilledButton, 'publish');
        if (completion == 'immediate') {
          final messenger = tester.binding.defaultBinaryMessenger;
          for (final channel in const [
            MethodChannel('native_adaptive_toolbox/menu'),
            MethodChannel('com.yapchat.app/selection_menu'),
          ]) {
            messenger.setMockMethodCallHandler(channel, (_) async => false);
            addTearDown(
              () => messenger.setMockMethodCallHandler(channel, null),
            );
          }
          final editable = tester.state<EditableTextState>(
            find.byType(EditableText),
          );
          final controller =
              editable.widget.controller as FeedComposerTextController;
          const selected = TextSelection(baseOffset: 2, extentOffset: 13);
          Future<void> showMenu({TextSelection selection = selected}) async {
            editable.widget.focusNode.requestFocus();
            await tester.pump();
            editable.userUpdateTextEditingValue(
              controller.value.copyWith(selection: selection),
              SelectionChangedCause.longPress,
            );
            await tester.pump();
            editable.showToolbar();
            await tester.pumpAndSettle();
            final more = find.byTooltip('more');
            expect(more, findsOneWidget);
            await tester.tap(more);
            await tester.pumpAndSettle();
          }

          await showMenu();
          final labels = {
            'bold': const TextStyle(fontWeight: FontWeight.bold),
            'italic': const TextStyle(fontStyle: FontStyle.italic),
            'underline': const TextStyle(decoration: TextDecoration.underline),
            'strikethrough': const TextStyle(
              decoration: TextDecoration.lineThrough,
            ),
            'monospace': const TextStyle(fontFamily: 'monospace'),
          };
          for (final entry in labels.entries) {
            expect(
              tester.widget<Text>(find.text(entry.key)).style,
              entry.value,
            );
          }
          await tester.tap(find.text('bold'));
          await tester.pumpAndSettle();
          expect(controller.styles.single.style, FeedTextStyle.bold);

          final dialog = find.byType(AppActionDialog);
          final address = find.descendant(of: dialog, matching: text);
          final saveLink = find.descendant(
            of: dialog,
            matching: find.byType(FilledButton),
          );
          Future<void> openLinkDialog({
            TextSelection selection = selected,
          }) async {
            await showMenu(selection: selection);
            await tester.tap(find.text('link'));
            await tester.pumpAndSettle();
            expect(dialog, findsOneWidget);
          }

          await openLinkDialog();
          await tester.enterText(address, 'javascript:alert(1)');
          await tester.tap(saveLink);
          await tester.pumpAndSettle();
          expect(find.text('enter a valid web address'), findsOneWidget);
          await tester.enterText(address, 'https://example.com/article');
          await tester.tap(saveLink);
          await tester.pumpAndSettle();
          expect(controller.text, 'a publication');
          expect(controller.selection, selected);
          expect(
            controller.linkAt(2),
            Uri.parse('https://example.com/article'),
          );

          await openLinkDialog(
            selection: const TextSelection.collapsed(offset: 5),
          );
          expect(
            tester.widget<TextField>(address).controller!.text,
            'https://example.com/article',
          );
          await tester.enterText(address, 'https://example.com/updated');
          await tester.tap(saveLink);
          await tester.pumpAndSettle();
          expect(
            controller.linkAt(2),
            Uri.parse('https://example.com/updated'),
          );

          await openLinkDialog();
          await tester.tap(find.text('remove link'));
          await tester.pumpAndSettle();
          expect(controller.links, isEmpty);
          expect(controller.text, 'a publication');
        }
        if (completion == 'background') {
          final controller = tester.widget<TextField>(text).controller!;
          controller.text = 'x' * (feedPostTextLimit + 1);
          await tester.pumpAndSettle();
          final count = tester.widget<Text>(
            find.text('${feedPostTextLimit + 1}/$feedPostTextLimit'),
          );
          expect(count.style?.color, AppColors.inputError);
          expect(count.style?.fontWeight, FontWeight.w700);
          expect(tester.widget<FilledButton>(publish).onPressed, isNull);
          await tester.enterText(text, 'a publication');
          await tester.pump();
          final publishLabel = tester.element(find.text('publish'));
          expect(
            DefaultTextStyle.of(publishLabel).style.color,
            Theme.of(publishLabel).colorScheme.onPrimary,
          );
          final photoIcon = find.byIcon(Icons.add_photo_alternate_rounded);
          final counter = find.text('13/$feedPostTextLimit');
          final editableField = find.byType(EditableText);
          void expectContentEdges() {
            final left = tester.getTopLeft(editableField).dx;
            final right = tester.getTopRight(editableField).dx;
            expect(tester.getTopLeft(photoIcon).dx, left);
            expect(tester.getTopRight(counter).dx, right);
            // Compare the painted glyph edges using the Material Icons bearings.
            final photoInkLeft = left + 3.375;
            final locationInkLeft =
                tester.getTopLeft(find.byIcon(Icons.location_on_rounded)).dx +
                5.3125;
            final audienceInkLeft =
                tester.getTopLeft(find.byIcon(Icons.people_rounded)).dx +
                1.3125;
            expect(locationInkLeft, closeTo(photoInkLeft, .1));
            expect(audienceInkLeft, closeTo(photoInkLeft, .1));
            for (final toggle in [attach, audience]) {
              final switchControl = find.descendant(
                of: toggle,
                matching: find.byType(Switch),
              );
              expect(tester.getTopRight(switchControl).dx, right);
              expect(
                tester.widget<Switch>(switchControl).padding,
                EdgeInsets.zero,
              );
            }
          }

          expectContentEdges();
          tester.view.physicalSize = const Size(680, 640);
          tester.view.viewPadding = const FakeViewPadding(left: 24, right: 12);
          tester.view.padding = const FakeViewPadding(left: 24, right: 12);
          await tester.pumpAndSettle();
          expectContentEdges();
          tester.view.physicalSize = const Size(640, 680);
          tester.view.resetViewPadding();
          tester.view.resetPadding();
          await tester.pumpAndSettle();

          tester.view.viewPadding = const FakeViewPadding(bottom: 24);
          tester.view.padding = const FakeViewPadding(bottom: 24);
          await tester.pump();
          final initialButtonBottom = tester.getBottomRight(publish).dy;
          final form = find.byType(ListView).first;
          final formSize = tester.getSize(form);
          for (final inset in [12.0, 24.0, 198.0, 208.0, 210.0]) {
            tester.view.viewInsets = FakeViewPadding(bottom: inset);
            await tester.pump();
            expect(tester.getSize(form), formSize);
            expect(
              tester.getBottomRight(publish).dy,
              initialButtonBottom - (inset > 24 ? inset - 24 : 0),
            );
          }
          final keyboardButtonBottom = tester.getBottomRight(publish).dy;
          tester.view.resetPadding();
          await tester.pump();
          expect(tester.getBottomRight(publish).dy, keyboardButtonBottom);
          tester.view.resetViewInsets();
          tester.view.resetViewPadding();
          await tester.pumpAndSettle();

          const picker = MethodChannel('plugins.flutter.io/image_picker');
          final messenger = tester.binding.defaultBinaryMessenger;
          final directory = publisher.directory;
          final stagedPhoto = FeedPostPublisher.photoFile(
            directory,
            _Publisher.photo,
          );
          stagedPhoto.writeAsBytesSync(
            image.encodePng(image.Image(width: 100, height: 60)),
          );
          FeedPostPublisher.photoFile(
            directory,
            _Publisher.portrait,
          ).writeAsBytesSync(
            image.encodePng(image.Image(width: 60, height: 100)),
          );
          var nextPhoto = 'horizontal.png';
          messenger.setMockMethodCallHandler(picker, (call) async {
            expect(call.method, 'pickMultiImage');
            return [nextPhoto];
          });
          addTearDown(() => messenger.setMockMethodCallHandler(picker, null));
          double audienceTop() => tester.getTopLeft(audience).dy;
          final emptyTop = audienceTop();
          final previews = find.byType(PhotoReorderHandle);
          Future<void> pickPhoto(int expected) => tester.runAsync(() async {
            await tester.tap(find.byIcon(Icons.add_photo_alternate_rounded));
            for (var attempt = 0; attempt < 100; attempt++) {
              await tester.pump();
              if (previews.evaluate().length == expected) return;
              await Future<void>.delayed(const Duration(milliseconds: 10));
            }
            fail('photo preview did not open');
          });
          await pickPhoto(1);
          const previewHeight = 276.0;
          expect(audienceTop(), emptyTop);
          await tester.pump(const Duration(milliseconds: 100));
          expect(
            audienceTop(),
            allOf(greaterThan(emptyTop), lessThan(emptyTop + previewHeight)),
          );
          await tester.pumpAndSettle();
          expect(audienceTop(), emptyTop + previewHeight);
          expect(tester.getSize(previews).width, 460);

          nextPhoto = 'portrait.png';
          await pickPhoto(2);
          await tester.pumpAndSettle();
          final horizontal = find.descendant(
            of: find.byKey(const ValueKey(_Publisher.photoId)),
            matching: previews,
          );
          final portrait = find.descendant(
            of: find.byKey(const ValueKey(_Publisher.portraitId)),
            matching: previews,
          );
          expect(tester.getSize(horizontal).height, 232);
          expect(
            tester.getSize(horizontal).width,
            closeTo(232 * 100 / 60, .01),
          );
          expect(tester.getSize(portrait), const Size(139.2, 232));

          tester.view.physicalSize = const Size(680, 640);
          await tester.pumpAndSettle();
          expect(tester.getSize(horizontal).height, 164);
          expect(
            tester.getSize(horizontal).width,
            closeTo(164 * 100 / 60, .01),
          );
          expect(tester.getSize(portrait).height, 164);
          expect(tester.getSize(portrait).width, closeTo(164 * .60, .01));
          final carousel = tester.widget<ReorderableListView>(
            find.byType(ReorderableListView),
          );
          expect(carousel.proxyDecorator, photoReorderProxy);
          carousel.onReorderItem!(1, 0);
          await tester.pumpAndSettle();
          expect(
            tester.getTopLeft(portrait).dx,
            lessThan(tester.getTopLeft(horizontal).dx),
          );
          final horizontalStart = tester.getTopLeft(horizontal).dx;
          await tester.tap(
            find.descendant(
              of: portrait,
              matching: find.byType(PhotoRemoveButton),
            ),
          );
          await tester.pump();
          expect(tester.getTopLeft(horizontal).dx, horizontalStart);
          await tester.pump(const Duration(milliseconds: 140));
          expect(portrait, findsOneWidget);
          final middle = tester.getTopLeft(horizontal).dx;
          expect(middle, lessThan(horizontalStart));
          await tester.pumpAndSettle();
          expect(portrait, findsNothing);
          expect(tester.getTopLeft(horizontal).dx, lessThan(middle));
          tester.view.physicalSize = const Size(640, 680);
          await tester.pumpAndSettle();

          await tester.tap(find.byType(PhotoRemoveButton));
          await tester.pump();
          expect(audienceTop(), emptyTop + previewHeight);
          await tester.pump(const Duration(milliseconds: 100));
          expect(
            audienceTop(),
            allOf(greaterThan(emptyTop), lessThan(emptyTop + previewHeight)),
          );
          await tester.pumpAndSettle();
          expect(audienceTop(), emptyTop);
        }
        tester.widget<SettingsToggleRow>(audience).onChanged!(true);
        await tester.pump();
        if (!staleDraft) {
          tester.widget<SettingsToggleRow>(attach).onChanged!(true);
          await tester.pump();
          expect(location.requests, 1);
          tester.widget<SettingsToggleRow>(attach).onChanged!(false);
          await tester.pump();
          location.pending.complete(_point());
          await tester.pump();
          expect(tester.widget<SettingsToggleRow>(attach).value, isFalse);
        }
        tester.widget<FilledButton>(publish).onPressed!();
        if (staleDraft) {
          expect(location.requests, 1);
          expect(publisher.submission.isCompleted, isFalse);
          location.pending.complete(_point());
        }
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        expect(publisher.submission.isCompleted, isTrue);
        final sent = await publisher.submission.future;
        expect(sent.friendsOnly, isTrue);
        expect(
          sent.location,
          staleDraft ? (latitude: 51.0, longitude: 4.0) : null,
        );
        if (staleDraft) expect(sent.hasFreshLocation(DateTime.now()), isTrue);
        if (!immediate) {
          expect(tester.widget<TextField>(text).enabled, isFalse);
          final cancel = find.widgetWithText(FilledButton, 'cancel');
          expect(cancel, findsOneWidget);
          expect(publish, findsNothing);
          expect(
            find.descendant(
              of: cancel,
              matching: find.byType(CircularProgressIndicator),
            ),
            findsOneWidget,
          );
          final queuedStatus = find.byKey(
            const ValueKey(FeedPublicationPhase.queued),
          );
          expect(queuedStatus, findsOneWidget);
          if (cancelled) {
            tester.view.physicalSize = const Size(680, 640);
            tester.view.viewPadding = const FakeViewPadding(
              left: 24,
              right: 12,
            );
            tester.view.padding = const FakeViewPadding(left: 24, right: 12);
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 240));
            final footerEdge = tester.getBottomRight(queuedStatus);
            final contentRight = tester
                .getTopRight(find.byType(EditableText))
                .dx;
            expect(footerEdge.dx, contentRight);
            expect(tester.getBottomRight(cancel).dx, contentRight);
            expect(footerEdge.dy, 640 - 12);
            await tester.ensureVisible(audience);
            await tester.pump();
            expect(tester.getBottomRight(queuedStatus), footerEdge);
            final audienceSwitch = find.descendant(
              of: audience,
              matching: find.byType(Switch),
            );
            expect(tester.getTopRight(audienceSwitch).dx, contentRight);
            tester.view.resetViewPadding();
            tester.view.resetPadding();
            tester.view.physicalSize = const Size(280, 520);
            tester.platformDispatcher.textScaleFactorTestValue = 1.5;
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 240));
            final buttonEdge = tester.getBottomRight(cancel);
            final anchor = tester.getBottomRight(queuedStatus);
            expect(anchor.dx, buttonEdge.dx);
            expect(tester.widget<Text>(queuedStatus).textAlign, TextAlign.end);
            final previousHeight = tester.getSize(queuedStatus).height;
            publisher.changePhase(
              accounts.capture(),
              FeedPublicationPhase.offline,
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 90));
            final offlineStatus = find.byKey(
              const ValueKey(FeedPublicationPhase.offline),
            );
            expect(tester.getBottomRight(queuedStatus), anchor);
            expect(tester.getBottomRight(offlineStatus), anchor);
            expect(
              tester.getSize(offlineStatus).height,
              greaterThan(previousHeight),
            );
            expect(tester.getBottomRight(cancel), buttonEdge);
            await tester.pumpAndSettle();
            expect(tester.getBottomRight(offlineStatus), anchor);
            expect(tester.getBottomRight(cancel), buttonEdge);

            publisher.changePhase(
              accounts.capture(),
              FeedPublicationPhase.paused,
            );
            await tester.pumpAndSettle();
            expect(cancel.hitTestable(), findsOneWidget);
            expect(
              find.widgetWithText(FilledButton, 'try again').hitTestable(),
              findsOneWidget,
            );
            publisher.changePhase(
              accounts.capture(),
              FeedPublicationPhase.offline,
            );
            await tester.pumpAndSettle();

            final confirm = find.widgetWithText(FilledButton, 'yes');
            await tester.tap(cancel);
            await tester.pumpAndSettle();
            expect(find.text('cancel sending?'), findsOneWidget);
            expect(publisher.cancelledId, isNull);
            await tester.tap(find.widgetWithText(TextButton, 'no'));
            await tester.pumpAndSettle();
            expect(publisher.cancelledId, isNull);
            expect(offlineStatus, findsOneWidget);
            await tester.tap(cancel);
            await tester.pumpAndSettle();
            await tester.tap(confirm);
            await tester.pumpAndSettle();
            expect(publisher.cancelledId, sent.id);
            expect(
              find.byKey(
                const ValueKey(FeedPublicationPhase.cancellationOffline),
              ),
              findsOneWidget,
            );
            expect(cancel.hitTestable(), findsNothing);
            publisher.changePhase(
              accounts.capture(),
              FeedPublicationPhase.cancellationPaused,
            );
            await tester.pumpAndSettle();
            await tester.tap(
              find.widgetWithText(FilledButton, 'retry cancellation'),
            );
            await tester.pumpAndSettle();
            expect(publisher.retriedId, sent.id);
            publisher.confirmCancellation(accounts.capture());
            await tester.pumpAndSettle();
            expect(tester.widget<TextField>(text).enabled, isTrue);
            expect(tester.widget<TextField>(text).controller!.text, sent.text);
            expect(find.text('post published'), findsNothing);
            return;
          }
          final audienceSwitch = find.descendant(
            of: audience,
            matching: find.byType(Switch),
          );
          final sendingSwitch = tester.widget<Switch>(audienceSwitch);
          expect(sendingSwitch.value, isTrue);
          expect(sendingSwitch.onChanged, isNull);
          final colors = Theme.of(tester.element(audienceSwitch)).colorScheme;
          expect(
            sendingSwitch.trackColor!.resolve({
              WidgetState.disabled,
              WidgetState.selected,
            }),
            colors.outline.withValues(alpha: .32),
          );
          expect(
            sendingSwitch.thumbColor!.resolve({WidgetState.disabled}),
            colors.outline,
          );
          unawaited(navigator.maybePop());
          await tester.pump();
          await tester.pump(const Duration(seconds: 1));
          expect(text, findsNothing);
          if (staleDraft) {
            open();
            await tester.pump();
            await tester.pump(const Duration(seconds: 1));
            expect(tester.widget<TextField>(text).controller!.text, sent.text);
            expect(tester.widget<TextField>(text).enabled, isFalse);
            expect(tester.widget<SettingsToggleRow>(audience).value, isTrue);
            expect(tester.widget<SettingsToggleRow>(attach).value, isTrue);
            unawaited(
              showDialog<void>(
                context: tester.element(text),
                builder: (_) => const AlertDialog(content: Text('overlay')),
              ),
            );
            await tester.pump();
            await tester.pump(const Duration(milliseconds: 300));
          }
          publisher.finish(accounts.capture());
          if (staleDraft) {
            await tester.pump();
            expect(find.text('overlay'), findsOneWidget);
            navigator.pop();
          }
        }
        await tester.pumpAndSettle();
        expect(text, findsNothing);
        final success = find.text('post published');
        expect(success, findsOneWidget);
        if (immediate) {
          if (accessible) {
            await tester.pump(const Duration(seconds: 4));
            await tester.pumpAndSettle();
            expect(success, findsOneWidget);
          }
          await tester.tap(find.widgetWithText(TextButton, 'open'));
          await tester.pumpAndSettle();
          expect(openedPost, sent.id);
        } else {
          await tester.pump(const Duration(seconds: 3));
          await tester.pumpAndSettle();
          expect(openedPost, isNull);
        }
        expect(success, findsNothing);
        open();
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(text).controller!.text, isEmpty);
        expect(tester.widget<TextField>(text).enabled, isTrue);
        expect(tester.widget<SettingsToggleRow>(audience).value, isFalse);
        expect(tester.widget<SettingsToggleRow>(attach).value, isFalse);
        if (completion == 'immediate') {
          publisher.results.add((
            account: accounts.capture(),
            operationId: sent.id,
            submission: sent,
            post: null,
            failure: 'submission_failed',
            retryable: true,
          ));
          await tester.pumpAndSettle();
          await tester.tap(find.widgetWithText(TextButton, 'try again'));
          await tester.pumpAndSettle();
          expect(publisher.retriedId, sent.id);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
}

Position _point() => Position(
  latitude: 51,
  longitude: 4,
  timestamp: DateTime.now(),
  accuracy: 5,
  altitude: 0,
  altitudeAccuracy: 1,
  heading: 0,
  headingAccuracy: 1,
  speed: 0,
  speedAccuracy: 1,
);

class _Location implements ILocationRepository {
  final pending = Completer<Position>();
  var requests = 0;
  @override
  Future<Position> getCurrentPosition() {
    requests++;
    return pending.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Publisher implements FeedPostPublisher {
  _Publisher(
    this.draft, {
    required this.finishOnEnqueue,
    Directory? previewDirectory,
  }) : directory = previewDirectory ?? Directory.systemTemp;

  final bool finishOnEnqueue;
  FeedSubmission? draft;
  FeedSubmission? pending;
  FeedPublicationPhase phase = FeedPublicationPhase.queued;
  String? cancelledId;
  String? retriedId;
  final submission = Completer<FeedSubmission>();
  final changes = StreamController<AccountSessionSnapshot>.broadcast();
  final results = StreamController<FeedPostDelivery>.broadcast();
  final Directory directory;
  static const photoId = '10000000-0000-4000-8000-000000000001';
  static const portraitId = '10000000-0000-4000-8000-000000000002';
  static const photo = FeedDraftPhoto(photoId, 'image/png', 8);
  static const portrait = FeedDraftPhoto(portraitId, 'image/png', 8);

  @override
  Stream<AccountSessionSnapshot> get queueChanges => changes.stream;

  @override
  Stream<FeedPostDelivery> get deliveries => results.stream;

  void finish(AccountSessionSnapshot account) {
    final sent = pending!;
    pending = null;
    changes.add(account);
    results.add((
      account: account,
      operationId: sent.id,
      submission: sent,
      post: FeedPost(
        id: sent.id,
        authorId: account.userId,
        authorName: 'viewer',
        text: sent.text,
        createdAt: DateTime.now(),
      ),
      failure: null,
      retryable: false,
    ));
  }

  @override
  Future<Directory> directoryFor(AccountSessionSnapshot account) async =>
      directory;

  @override
  Future<FeedDraftPhoto> stagePhoto(
    AccountSessionSnapshot account,
    File source,
  ) async => source.path == 'portrait.png' ? portrait : photo;

  @override
  Future<FeedComposerState> loadComposer(
    AccountSessionSnapshot account,
    String key,
  ) async {
    final job = pending == null
        ? null
        : (
            operationId: pending!.id,
            submission: pending!,
            phase: phase,
            cancelling: cancelledId != null,
          );
    final paused =
        phase == FeedPublicationPhase.paused ||
        phase == FeedPublicationPhase.cancellationPaused;
    return (
      draft: draft,
      pending: paused ? null : job,
      retry: paused ? job : null,
    );
  }

  @override
  Future<void> saveDraft(
    AccountSessionSnapshot account,
    FeedSubmission draft,
  ) async {
    this.draft = draft;
  }

  @override
  Future<void> requestCancellation(
    AccountSessionSnapshot account,
    String operationId,
  ) async {
    cancelledId = operationId;
    changePhase(account, FeedPublicationPhase.cancellationOffline);
  }

  void changePhase(AccountSessionSnapshot account, FeedPublicationPhase phase) {
    this.phase = phase;
    changes.add(account);
  }

  void confirmCancellation(AccountSessionSnapshot account) {
    draft = pending;
    pending = null;
    changes.add(account);
  }

  @override
  Future<void> retry(
    AccountSessionSnapshot account,
    String submissionId,
  ) async {
    retriedId = submissionId;
  }

  @override
  Future<void> enqueue(
    AccountSessionSnapshot account,
    FeedSubmission data,
  ) async {
    pending = data;
    draft = null;
    changes.add(account);
    submission.complete(data);
    if (finishOnEnqueue) finish(account);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
