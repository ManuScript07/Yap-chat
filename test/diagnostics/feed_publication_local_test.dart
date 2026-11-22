import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import 'package:yap_chat/core/core.dart';
import 'package:yap_chat/repositories/feed/feed.dart';

void main() {
  test(
    'local Storage processes Flutter uploads and preserves publication order',
    () async {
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
        ),
      )).user!;
      addTearDown(() => admin.auth.admin.deleteUser(user.id));
      await client.auth.signInWithPassword(email: email, password: password);
      final accounts = AccountSessionController(initialUserId: user.id);
      final account = accounts.capture();
      final repository = FeedRepository(client: client, accounts: accounts);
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
        files[id] = await File(
          '${directory.path}/$id',
        ).writeAsBytes(bytes, flush: true);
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
    },
    skip: !const bool.fromEnvironment('FEED_PUBLICATION_LOCAL_TEST'),
    timeout: const Timeout(Duration(seconds: 90)),
  );
}

class _RealHttp extends HttpOverrides {}
