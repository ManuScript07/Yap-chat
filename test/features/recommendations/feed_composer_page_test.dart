import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:yap_chat/core/services/services.dart';
import 'package:yap_chat/features/recommendations/recommendations.dart';
import 'package:yap_chat/l10n/app_localizations.dart';
import 'package:yap_chat/repositories/repositories.dart';
import 'package:yap_chat/ui/ui.dart';

void main() {
  GoogleFonts.config.allowRuntimeFetching = false;
  for (final completion in ['background', 'reopened', 'immediate']) {
    final staleDraft = completion == 'reopened';
    testWidgets(
      'publishing preserves the location choice and closes on $completion success',
      (tester) async {
        tester.view.physicalSize = const Size(640, 390);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final accounts = AccountSessionController(initialUserId: 'viewer');
        final location = _Location();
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
          finishOnEnqueue: completion == 'immediate',
        );
        addTearDown(publisher.changes.close);
        addTearDown(publisher.results.close);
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
        if (completion != 'immediate') {
          expect(tester.widget<TextField>(text).enabled, isFalse);
          expect(find.byType(CircularProgressIndicator), findsOneWidget);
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
        open();
        await tester.pumpAndSettle();
        expect(tester.widget<TextField>(text).controller!.text, isEmpty);
        expect(tester.widget<TextField>(text).enabled, isTrue);
        expect(tester.widget<SettingsToggleRow>(audience).value, isFalse);
        expect(tester.widget<SettingsToggleRow>(attach).value, isFalse);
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
  _Publisher(this.draft, {required this.finishOnEnqueue});

  final bool finishOnEnqueue;
  FeedSubmission? draft;
  FeedSubmission? pending;
  final submission = Completer<FeedSubmission>();
  final changes = StreamController<AccountSessionSnapshot>.broadcast();
  final results = StreamController<FeedPostDelivery>.broadcast();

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
      Directory.systemTemp;

  @override
  Future<FeedComposerState> loadComposer(
    AccountSessionSnapshot account,
    String key,
  ) async => (
    draft: draft,
    pending: pending == null
        ? null
        : (operationId: pending!.id, submission: pending!),
    retry: null,
  );

  @override
  Future<void> saveDraft(
    AccountSessionSnapshot account,
    FeedSubmission draft,
  ) async {
    this.draft = draft;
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
