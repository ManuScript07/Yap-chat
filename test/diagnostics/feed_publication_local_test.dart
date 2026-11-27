import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as image;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import 'package:yap_chat/core/core.dart';
import 'package:yap_chat/repositories/feed/feed.dart';

void main() {
  test(
    'local publication handles photo uploads, removed originals and the hourly cap',
    () async {
      final (
        :client,
        :admin,
        :user,
        :email,
        :password,
        :accounts,
        :repository,
      ) = await _openLocalFeed();
      final account = accounts.capture();
      const uuid = Uuid();
      final directory = await Directory.systemTemp.createTemp('feed-media-');
      addTearDown(() => directory.delete(recursive: true));
      final files = <String, File>{};

      Future<FeedDraftPhoto> stage(
        int width,
        int height, {
        bool jpeg = false,
      }) async {
        final pixels = image.Image(width: width, height: height);
        image.fill(pixels, color: image.ColorRgb8(12, 68, 164));
        final bytes = jpeg ? image.encodeJpg(pixels) : image.encodePng(pixels);
        final id = uuid.v4();
        files[id] = await File('${directory.path}/$id')
            .writeAsBytes(bytes, flush: true);
        return FeedDraftPhoto(
          id,
          jpeg ? 'image/jpeg' : 'image/png',
          bytes.length,
        );
      }

      final landscape = await stage(96, 64, jpeg: true);
      final portrait = await stage(64, 96);
      final square = await stage(80, 80);
      final submission = FeedSubmission(
        id: uuid.v4(),
        text: 'local media publication',
        language: 'en',
        photos: [portrait, square, landscape],
        location: (latitude: 41.0, longitude: 13.0),
        locationCapturedAt: DateTime.now().toUtc(),
      );
      File photoFile(FeedDraftPhoto photo) => files[photo.id]!;
      Future<FeedPost> publish() =>
          repository.submitPost(submission, photoFile, account);

      await expectLater(publish(), throwsA(isA<FeedPhotosProcessing>()));
      final deadline = DateTime.now().add(const Duration(seconds: 40));
      FeedPost? published;
      do {
        await Future<void>.delayed(const Duration(seconds: 2));
        try {
          published = await publish();
        } on FeedPhotosProcessing {
          // The local worker processes the three reservations asynchronously.
        }
      } while (published == null && DateTime.now().isBefore(deadline));
      expect(
        published,
        isNotNull,
        reason: 'the local media worker must be running',
      );
      addTearDown(() => repository.deletePost(submission.id, account));

      final reopened = (await repository.getPost(submission.id, account))!;
      expect(reopened.id, published!.id);
      expect(reopened.photos.map((photo) => photo.id), [
        for (final photo in submission.photos) uuid.v5(submission.id, photo.id),
      ]);
      expect(reopened.photos.map((photo) => (photo.width, photo.height)), [
        (64, 96),
        (80, 80),
        (96, 64),
      ]);
      for (final photo in reopened.photos) {
        final thumbnail = await repository.downloadThumbnail(
          photo,
          post: reopened,
          account: account,
          stillNeeded: () => true,
        );
        final full = await repository.downloadPhoto(
          photo,
          post: reopened,
          account: account,
          stillNeeded: () => true,
        );
        expect(image.decodeImage(thumbnail), isNotNull);
        final decoded = image.decodeImage(full)!;
        expect((decoded.width, decoded.height), (photo.width, photo.height));
      }
      expect((await publish()).id, reopened.id);

      final stale = FeedSubmission(
        id: uuid.v4(),
        text: 'stale location',
        language: 'en',
        location: submission.location,
        locationCapturedAt: DateTime.now().subtract(
          const Duration(minutes: 31),
        ),
      );
      await expectLater(
        repository.submitPost(stale, photoFile, account),
        throwsA(
          isA<FeedSubmissionRejected>().having(
            (error) => error.code,
            'code',
            'post_location_expired',
          ),
        ),
      );
      expect(await repository.getPost(stale.id, account), isNull);

      final photo = reopened.photos.first;
      final bucket = admin.storage.from('feed-media');
      final path = photo.path!;
      final folder = path.substring(0, path.lastIndexOf('/'));
      expect(await bucket.list(path: folder), hasLength(2));
      await repository.deletePost(reopened.id, account);
      expect(await repository.getPost(reopened.id, account), isNull);
      await expectLater(
        client.storage.from('feed-media').download(path),
        throwsA(isA<StorageException>()),
      );
      final cleanupDeadline = DateTime.now().add(const Duration(seconds: 25));
      var remaining = await bucket.list(path: folder);
      while (remaining.isNotEmpty && DateTime.now().isBefore(cleanupDeadline)) {
        await Future<void>.delayed(const Duration(seconds: 1));
        remaining = await bucket.list(path: folder);
      }
      expect(
        remaining,
        isEmpty,
        reason: 'the media worker must clean up both files',
      );

      final publisher = FeedPostPublisher(
        accounts: accounts,
        repository: repository,
        supportDirectory: () async => directory,
        environment: 'local',
      );
      addTearDown(publisher.dispose);

      Future<void> expectStoppedRepost(String original, String reason) async {
        final draft = FeedSubmission(
          id: uuid.v4(),
          text: 'saved caption',
          language: 'en',
          originalId: original,
        );
        final delivery = publisher.deliveries.first.timeout(
          const Duration(seconds: 6),
        );
        await publisher.enqueue(account, draft);
        final rejected = await delivery;
        expect(rejected.failure, reason);
        expect(rejected.retryable, isFalse);
        expect(await repository.getPost(draft.id, account), isNull);
        expect(
          (await publisher.loadDraft(account, draft.draftKey))?.text,
          draft.text,
        );
        expect(
          (await publisher.loadComposer(account, draft.draftKey)).pending,
          isNull,
        );
      }

      await expectStoppedRepost(reopened.id, 'post_not_found');
      // The deleted publication still occupies one slot in the hourly window.
      FeedPost? visibleOriginal;
      for (var index = 0; index < 11; index++) {
        visibleOriginal = await repository.submitPost(
          FeedSubmission(
            id: uuid.v4(),
            text: 'local hourly quota fixture $index',
            language: 'en',
          ),
          photoFile,
          account,
        );
      }
      await expectStoppedRepost(
        visibleOriginal!.id,
        'post_hourly_rate_limited',
      );
      if (const bool.fromEnvironment(
        'FEED_PUBLICATION_LOCAL_HOURLY_LIMIT_DISABLED',
      )) {
        await admin.auth.admin.updateUserById(
          user.id,
          attributes: AdminUserAttributes(
            appMetadata: const {'feed_lab_enforce_hourly_limit': false},
          ),
        );
        await client.auth.signInWithPassword(email: email, password: password);
        final next = FeedSubmission(
          id: uuid.v4(),
          text: 'local repost above hourly quota',
          language: 'en',
          originalId: visibleOriginal.id,
        );
        expect(
          (await repository.submitPost(next, photoFile, account)).id,
          next.id,
        );
      }
    },
    skip: !const bool.fromEnvironment('FEED_PUBLICATION_LOCAL_TEST'),
    timeout: const Timeout(Duration(seconds: 90)),
  );
  test(
    'local outbox cancels uploaded photos after an offline restart and reconciles a committed post',
    () async {
      final transport = _HoldPublicationResponse();
      final (
        :client,
        :accounts,
        :repository,
        admin: _,
        user: _,
        email: _,
        password: _,
      ) = await _openLocalFeed(
        transport: transport,
      );
      final account = accounts.capture();
      const uuid = Uuid();
      final directory = await Directory.systemTemp.createTemp(
        'feed-cancellation-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final online = ValueNotifier<bool?>(true);
      addTearDown(online.dispose);
      FeedPostPublisher open() => FeedPostPublisher(
        accounts: accounts,
        repository: repository,
        supportDirectory: () async => directory,
        environment: 'isolated-cancellation',
        online: online,
      );

      final first = open();
      final source = await File('${directory.path}/selected.png')
          .writeAsBytes(image.encodePng(image.Image(width: 32, height: 24)));
      final photo = await first.stagePhoto(account, source);
      final submission = FeedSubmission(
        id: uuid.v4(),
        text: 'draft with an uploaded photo',
        language: 'en',
        photos: [photo],
      );

      Future<Map<String, dynamic>> status() => client
          .rpc<Map<String, dynamic>>(
            'get_feed_photo_status',
            params: {'requested_post': submission.id},
          )
          .timeout(const Duration(seconds: 3));

      try {
        await first.enqueue(account, submission);
        await _waitUntil(() async {
          try {
            final photos = (await status())['photos'] as List<dynamic>;
            return photos.length == 1 && photos.single['state'] == 'queued';
          } on PostgrestException catch (error) {
            if (error.code != 'PT404') rethrow;
            return false;
          }
        });
        online.value = false;
        await first.requestCancellation(account, submission.id);
        expect(
          (await first.loadComposer(account, 'new')).pending?.phase,
          FeedPublicationPhase.cancellationOffline,
        );
      } finally {
        await first.dispose();
      }

      final reopened = open();
      addTearDown(reopened.dispose);
      online.value = true;
      await _waitUntil(
        () async => (await reopened.loadDraft(account, 'new')) != null,
      );
      final restored = (await reopened.loadDraft(account, 'new'))!;
      expect(restored.id, isNot(submission.id));
      expect(restored.text, submission.text);
      expect(restored.photos.single.id, photo.id);
      expect(
        await FeedPostPublisher.photoFile(
          await reopened.directoryFor(account),
          photo,
        ).exists(),
        isTrue,
      );
      expect((await status())['state'], 'cancelled');
      expect(await repository.getPost(submission.id, account), isNull);
      await expectLater(
        repository.submitPost(submission, (_) => source, account),
        throwsA(
          isA<FeedSubmissionRejected>().having(
            (error) => error.code,
            'code',
            'feed_submission_cancelled',
          ),
        ),
      );

      final committed = FeedSubmission(
        id: uuid.v4(),
        text: 'already visible',
        language: 'en',
      );
      final receipt = reopened.deliveries.first.timeout(
        const Duration(seconds: 5),
      );
      try {
        await reopened.enqueue(account, committed);
        await transport.committed.future.timeout(const Duration(seconds: 5));
        await reopened.requestCancellation(account, committed.id);
        expect(
          (await reopened.loadComposer(account, 'new')).pending?.cancelling,
          isTrue,
        );
      } finally {
        transport.dropResponse.complete();
      }
      expect((await receipt).post?.id, committed.id);
      expect(transport.publicationRequests, 1);
      expect(await reopened.loadDraft(account, 'new'), isNull);
      expect(
        (await repository.getPost(committed.id, account))?.id,
        committed.id,
      );
    },
    skip: !const bool.fromEnvironment('FEED_CANCELLATION_LOCAL_TEST'),
    timeout: const Timeout(Duration(seconds: 30)),
  );

  test(
    'local API confirmation advances a transport retry without a new ID',
    () async {
      final transport = _FirstPublicationOffline();
      final (
        :client,
        :accounts,
        admin: _,
        user: _,
        email: _,
        password: _,
        repository: _,
      ) = await _openLocalFeed(
        transport: transport,
      );
      final connection = AppConnectionStatus(
        accountSessionController: accounts,
      );
      addTearDown(connection.dispose);
      final repository = FeedRepository(
        client: client,
        accounts: accounts,
        connection: connection,
      );
      final account = accounts.capture();
      final directory = await Directory.systemTemp.createTemp('feed-recovery-');
      addTearDown(() => directory.delete(recursive: true));
      final publisher = FeedPostPublisher(
        accounts: accounts,
        repository: repository,
        supportDirectory: () async => directory,
        environment: 'isolated-recovery',
        online: connection.networkAvailability,
        apiReadyGeneration: connection.apiReadyGeneration,
        now: () => DateTime.utc(2026, 11, 27),
      );
      addTearDown(publisher.dispose);

      final draft = FeedSubmission(
        id: const Uuid().v4(),
        text: 'recovery fixture',
        language: 'en',
      );
      await publisher.enqueue(account, draft);
      await _waitUntil(
        () async =>
            (await publisher.loadComposer(account, 'new')).pending?.phase ==
            FeedPublicationPhase.backingOff,
      );
      connection.reportNetworkAvailability(false);
      connection.reportNetworkAvailability(true);
      expect(transport.publications, 1);
      final receipt = publisher.deliveries.first.timeout(
        const Duration(seconds: 5),
      );
      // An ordinary post lookup supplies evidence. The retry clock remains frozen.
      expect(await repository.getPost(draft.id, account), isNull);
      expect((await receipt).post?.id, draft.id);
      expect(transport.publications, 2);
      expect((await repository.getPost(draft.id, account))?.id, draft.id);
    },
    skip: !const bool.fromEnvironment('FEED_CANCELLATION_LOCAL_TEST'),
    timeout: const Timeout(Duration(seconds: 30)),
  );
}

const _publishPath = '/rest/v1/rpc/publish_feed_post';

Future<
  ({
    SupabaseClient admin,
    SupabaseClient client,
    User user,
    String email,
    String password,
    AccountSessionController accounts,
    FeedRepository repository,
  })
>
_openLocalFeed({http.Client? transport}) async {
  final previousOverrides = HttpOverrides.current;
  HttpOverrides.global = _RealHttp();
  addTearDown(() => HttpOverrides.global = previousOverrides);

  final env = Platform.environment;
  final url = Uri.parse(env['FEED_LAB_API_URL']!);
  expect(url.host, anyOf('127.0.0.1', 'localhost', '::1'));
  const authOptions = AuthClientOptions(autoRefreshToken: false);
  final admin = SupabaseClient(
    url.toString(),
    env['FEED_LAB_SERVICE_ROLE_KEY']!,
    authOptions: authOptions,
  );
  addTearDown(admin.dispose);
  final client = SupabaseClient(
    url.toString(),
    env['FEED_LAB_ANON_KEY']!,
    authOptions: authOptions,
    httpClient: transport,
  );
  addTearDown(client.dispose);

  const uuid = Uuid();
  final email = 'feed-media-${uuid.v4()}@example.com';
  final password = uuid.v4();
  final user = (await admin.auth.admin.createUser(
    AdminUserAttributes(
      email: email,
      password: password,
      emailConfirm: true,
      appMetadata: const {'feed_lab_enforce_hourly_limit': true},
    ),
  )).user!;
  addTearDown(() => admin.auth.admin.deleteUser(user.id));
  await client.auth.signInWithPassword(email: email, password: password);
  final accounts = AccountSessionController(initialUserId: user.id);
  final repository = FeedRepository(client: client, accounts: accounts);
  return (
    admin: admin,
    client: client,
    user: user,
    email: email,
    password: password,
    accounts: accounts,
    repository: repository,
  );
}

Future<void> _waitUntil(Future<bool> Function() ready) async {
  final deadline = DateTime.now().add(const Duration(seconds: 6));
  do {
    if (await ready()) return;
    await Future<void>.delayed(const Duration(milliseconds: 150));
  } while (DateTime.now().isBefore(deadline));
  throw StateError('Expected local publication state was not reached');
}

class _RealHttp extends HttpOverrides {}

class _HoldPublicationResponse extends http.BaseClient {
  late final _client = http.Client();
  final committed = Completer<void>();
  final dropResponse = Completer<void>();
  var publicationRequests = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _client.send(request);
    if (request.url.path != _publishPath) return response;
    publicationRequests++;
    if (response.statusCode >= 300 || committed.isCompleted) return response;
    await response.stream.drain<void>();
    committed.complete();
    await dropResponse.future;
    throw http.ClientException('Simulated lost publication response');
  }

  @override
  void close() => _client.close();
}

class _FirstPublicationOffline extends http.BaseClient {
  late final _client = http.Client();
  var publications = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (request.url.path == _publishPath && ++publications == 1) {
      throw http.ClientException('Simulated failed transport');
    }
    return _client.send(request);
  }

  @override
  void close() => _client.close();
}
