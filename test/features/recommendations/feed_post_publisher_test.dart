import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:yap_chat/core/services/services.dart';
import 'package:yap_chat/repositories/feed/feed.dart';

void main() {
  for (final (serverCode, reason) in [
    ('PT404', 'post_not_found'),
    ('42901', 'post_hourly_rate_limited'),
  ]) {
    test(
      'a repost rejected with $reason restores the draft and releases the queue',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'feed-publisher-test',
        );
        addTearDown(() => directory.delete(recursive: true));
        final accounts = AccountSessionController(initialUserId: 'viewer');
        final account = accounts.capture();
        final remote = _SubmissionRepository(
          firstError: PostgrestException(code: serverCode, message: reason),
        );
        final publisher = FeedPostPublisher(
          accounts: accounts,
          repository: remote,
          environment: 'local',
          supportDirectory: () async => directory,
        );
        addTearDown(publisher.dispose);

        const draft = FeedSubmission(
          id: 'repost',
          originalId: 'original',
          text: 'my quote',
          language: 'en',
        );
        final rejected = publisher.deliveries.first.timeout(
          const Duration(seconds: 5),
        );
        await publisher.enqueue(account, draft);
        final result = await rejected;
        expect(result.failure, reason);
        expect(result.retryable, isFalse);
        final restoredDraft = await publisher.loadDraft(
          account,
          draft.draftKey,
        );
        expect(restoredDraft?.id, draft.id);
        expect(restoredDraft?.text, draft.text);
        expect(
          (await publisher.loadComposer(account, draft.draftKey)).pending,
          isNull,
        );
        expect(remote.sent.map((item) => item.id), [draft.id]);

        final nextDraft = reason == 'post_hourly_rate_limited'
            ? restoredDraft!
            : const FeedSubmission(
                id: 'other',
                text: 'another post',
                language: 'en',
              );
        final next = publisher.deliveries.first.timeout(
          const Duration(seconds: 5),
        );
        await publisher.enqueue(account, nextDraft);
        expect((await next).post?.id, nextDraft.id);
        expect(remote.sent.map((item) => item.id), [draft.id, nextDraft.id]);
      },
    );
  }

  test(
    'a queued post and its photo survive restarting with no duplicate send',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'feed-publisher-test',
      );
      addTearDown(() => directory.delete(recursive: true));
      final online = ValueNotifier<bool?>(false);
      addTearDown(online.dispose);
      final accounts = AccountSessionController(initialUserId: 'viewer');
      final account = accounts.capture();
      final remote = _SubmissionRepository();
      FeedPostPublisher open() => FeedPostPublisher(
        accounts: accounts,
        repository: remote,
        environment: 'local',
        online: online,
        supportDirectory: () async => directory,
      );

      final first = open();
      final jpg = await File('${directory.path}/selected.jpg')
          .writeAsBytes([255, 216, 255, 0, 0, 0, 0, 0, 0]);
      final photo = await first.stagePhoto(account, jpg);
      final draft = FeedSubmission(
        id: 'test-post',
        text: 'hello',
        language: 'en',
        friendsOnly: true,
        photos: [photo],
        links: [(start: 0, end: 5, url: Uri.parse('https://example.com'))],
      );
      await first.saveDraft(account, draft);
      expect((await first.loadDraft(account, 'new'))!.links, draft.links);
      await jpg.delete();
      final accepted = first.enqueue(account, draft);
      final blocked = expectLater(
        first.enqueue(
          account,
          const FeedSubmission(
            id: 'other-post',
            text: 'another publication',
            language: 'en',
            originalId: 'original',
          ),
        ),
        throwsA(
          isA<FeedSubmissionRejected>().having(
            (error) => error.code,
            'code',
            'queue_busy',
          ),
        ),
      );
      await Future.wait([accepted, blocked]);
      await first.enqueue(account, draft);
      await first.dispose();
      expect(remote.sent, isEmpty);

      final second = open();
      addTearDown(second.dispose);
      final reopened = await second.loadComposer(account, 'quote:original');
      expect(reopened.pending?.operationId, draft.id);
      expect(reopened.pending?.submission.photos.single.id, photo.id);
      expect((await second.loadComposer(account, 'edit:post')).pending, isNull);
      final delivered = second.deliveries.first.timeout(
        const Duration(seconds: 5),
      );
      online.value = true;
      final result = await delivered;
      expect(result.operationId, draft.id);
      expect(result.post!.id, draft.id);
      expect(remote.sent.map((item) => item.id), [draft.id]);
      expect(remote.sent.single.friendsOnly, isTrue);
      expect(remote.photoBytes, [255, 216, 255, 0, 0, 0, 0, 0, 0]);
      expect(await second.loadDraft(account, 'new'), isNull);
      expect((await second.loadComposer(account, 'new')).pending, isNull);
      final savedDirectory = await second.directoryFor(account);
      expect(
        await FeedPostPublisher.photoFile(savedDirectory, photo).exists(),
        isFalse,
      );
    },
  );

  test(
    'a permanent location failure restores the draft and does not retry',
    () async {
      final dir = await Directory.systemTemp.createTemp('feed-publisher-test');
      addTearDown(() => dir.delete(recursive: true));
      final accounts = AccountSessionController(initialUserId: 'viewer');
      final remote = _SubmissionRepository(fail: 'post_location_expired');
      final publisher = FeedPostPublisher(
        accounts: accounts,
        repository: remote,
        environment: 'local',
        supportDirectory: () async => dir,
      );
      addTearDown(publisher.dispose);
      final received = publisher.deliveries.first.timeout(
        const Duration(seconds: 5),
      );
      final account = accounts.capture();
      final capture = DateTime.utc(2026, 11, 22, 15);
      final draft = FeedSubmission(
        id: 'test-location',
        text: 'location',
        language: 'en',
        location: (latitude: 10, longitude: 20),
        locationCapturedAt: capture,
      );
      expect(
        draft.hasFreshLocation(capture.add(const Duration(minutes: 30))),
        isTrue,
      );
      expect(
        draft.hasFreshLocation(
          capture.add(const Duration(minutes: 30, milliseconds: 1)),
        ),
        isFalse,
      );
      await publisher.enqueue(account, draft);
      expect((await received).failure, 'post_location_expired');
      final restored = await publisher.loadDraft(account, 'new');
      expect(restored!.locationCapturedAt, capture);
      expect(remote.sent, hasLength(1));
    },
  );

  test(
    'media capacity backoff keeps the same operation and staged file',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'feed-publisher-test',
      );
      addTearDown(() => directory.delete(recursive: true));
      final online = ValueNotifier<bool?>(false);
      addTearDown(online.dispose);
      final accounts = AccountSessionController(initialUserId: 'viewer');
      final account = accounts.capture();
      const bytes = [255, 216, 255, 0, 0, 0, 0, 0, 0];
      final remote = _SubmissionRepository(
        firstError: const PostgrestException(
          message: 'media_temporarily_busy',
          code: 'media_capacity_exceeded',
          details: '{"retry_after_seconds":120}',
        ),
      );
      var now = DateTime.utc(2026, 11, 23);
      final readRetryClock = Completer<void>();
      final publisher = FeedPostPublisher(
        accounts: accounts,
        repository: remote,
        environment: 'local',
        online: online,
        supportDirectory: () async => directory,
        now: () {
          if (remote.sent.isNotEmpty && !readRetryClock.isCompleted) {
            readRetryClock.complete();
          }
          return now;
        },
      );
      addTearDown(publisher.dispose);

      final selected = await File('${directory.path}/selected.jpg')
          .writeAsBytes(bytes);
      final photo = await publisher.stagePhoto(account, selected);
      final draft = FeedSubmission(
        id: 'backoff-post',
        text: 'photo',
        language: 'en',
        photos: [photo],
      );
      await publisher.enqueue(account, draft);
      online.value = true;
      await readRetryClock.future.timeout(const Duration(seconds: 5));
      final pending = await publisher.loadComposer(account, 'new');
      expect(pending.pending?.operationId, draft.id);
      final stagedDirectory = await publisher.directoryFor(account);
      final manifest = jsonDecode(
        await File('${stagedDirectory.path}/posts.json').readAsString(),
      ) as Map;
      final next = (manifest['jobs'] as List).single['next'] as String;
      expect(DateTime.parse(next), now.add(const Duration(minutes: 2)));
      expect(
        await FeedPostPublisher.photoFile(stagedDirectory, photo).exists(),
        isTrue,
      );
      expect(remote.sent, hasLength(1));

      final result = publisher.deliveries.first.timeout(
        const Duration(seconds: 5),
      );
      online.value = false;
      now = now.add(const Duration(minutes: 2));
      online.value = true;
      final delivered = await result;
      expect(delivered.post?.id, draft.id);
      expect(delivered.operationId, draft.id);
      expect(remote.sent.map((item) => item.id), [draft.id, draft.id]);
      expect(remote.photoBytes, bytes);
    },
  );
}

class _SubmissionRepository implements IFeedSubmissionRepository {
  _SubmissionRepository({this.fail, this.firstError});
  final String? fail;
  final Exception? firstError;
  final sent = <FeedSubmission>[];
  final photoBytes = <int>[];

  @override
  Future<FeedPost> submitPost(
    FeedSubmission submission,
    File Function(FeedDraftPhoto) photoFile,
    AccountSessionSnapshot account,
  ) async {
    sent.add(submission);
    if (sent.length == 1 && firstError != null) throw firstError!;
    if (fail case final code?) throw FeedSubmissionRejected(code);
    for (final photo in submission.photos) {
      photoBytes.addAll(await photoFile(photo).readAsBytes());
    }
    return FeedPost(
      id: submission.id,
      authorId: account.userId,
      authorName: 'viewer',
      text: submission.text,
      createdAt: DateTime.utc(2026, 11, 22),
    );
  }

  @override
  Future<void> deletePost(String id, AccountSessionSnapshot account) async {}
}
