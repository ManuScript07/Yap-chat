import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import 'package:yap_chat/core/services/services.dart';

import 'feed_post.dart';
import 'feed_repository.dart';
import 'feed_submission.dart';

typedef FeedPostDelivery = ({
  AccountSessionSnapshot account,
  String operationId,
  FeedSubmission submission,
  FeedPost? post,
  String? failure,
  bool retryable,
});

typedef FeedPublicationJob = ({String operationId, FeedSubmission submission});

typedef FeedComposerState = ({
  FeedSubmission? draft,
  FeedPublicationJob? pending,
  FeedPublicationJob? retry,
});

/// A persistent account-scoped queue, independent of any composer route.
class FeedPostPublisher {
  FeedPostPublisher({
    required this._accounts,
    required this._repository,
    required this._supportDirectory,
    required this._environment,
    this._online,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    _accounts.generationChanges.addListener(_wake);
    _online?.addListener(_wake);
    _wake();
  }

  static const maxPhotos = 3;
  static const maxPhotoBytes = 5 * 1024 * 1024;
  static const _maxJobs = 8;
  static const _maxDrafts = 24;
  static const _uuid = Uuid();
  static final _fileId = RegExp(r'^[a-f0-9-]{36}$');
  final AccountSessionController _accounts;
  final IFeedSubmissionRepository _repository;
  final Future<Directory> Function() _supportDirectory;
  final String _environment;
  final ValueListenable<bool?>? _online;
  final DateTime Function() _now;
  final _events = StreamController<FeedPostDelivery>.broadcast();
  final _queueChanges = StreamController<AccountSessionSnapshot>.broadcast();
  Timer? _timer;
  Future<void>? _run;
  bool _rerun = false;
  bool _closed = false;

  Stream<FeedPostDelivery> get deliveries => _events.stream;
  Stream<AccountSessionSnapshot> get queueChanges => _queueChanges.stream;

  Future<Directory> directoryFor(AccountSessionSnapshot account) async {
    final directory = await _directory(account.userId);
    _accounts.ensureCurrent(account);
    return directory;
  }

  Future<Directory> _directory(String user) async {
    final root = await _supportDirectory();
    return Directory(
      p.join(
        root.path,
        'feed-drafts',
        base64Url.encode(utf8.encode(_environment)),
        base64Url.encode(utf8.encode(user)),
      ),
    );
  }

  static File photoFile(Directory directory, FeedDraftPhoto photo) {
    if (!_fileId.hasMatch(photo.id)) {
      throw const FormatException('Invalid photo ID');
    }
    return File(p.join(directory.path, '${photo.id}.image'));
  }

  Future<FeedDraftPhoto> stagePhoto(
    AccountSessionSnapshot account,
    File source,
  ) => _accounts.commit(account, () async {
    final bytes = await source.length();
    if (bytes < 8 || bytes > maxPhotoBytes) {
      throw const FeedSubmissionRejected('photo_size');
    }
    final header = await source.openRead(0, 8).first;
    final mime = switch (header) {
      [255, 216, 255, ...] => 'image/jpeg',
      [137, 80, 78, 71, 13, 10, 26, 10] => 'image/png',
      _ => throw const FeedSubmissionRejected('photo_type'),
    };
    final photo = FeedDraftPhoto(_uuid.v4(), mime, bytes);
    final dir = await _directory(account.userId);
    await dir.create(recursive: true);
    await source.copy(photoFile(dir, photo).path);
    return photo;
  });

  Future<FeedSubmission?> loadDraft(
    AccountSessionSnapshot account,
    String key,
  ) => _accounts.commit(
    account,
    () async => (await _read(await _directory(account.userId))).drafts[key],
  );

  Future<FeedComposerState> loadComposer(
    AccountSessionSnapshot account,
    String key,
  ) => _accounts.commit(account, () async {
    final manifest = await _read(await _directory(account.userId));
    final draft = manifest.drafts[key];
    FeedPublicationJob? pending;
    FeedPublicationJob? retry;
    for (final job in manifest.jobs) {
      if (key.startsWith('edit:')
          ? job.data.draftKey != key
          : job.data.isEditable) {
        continue;
      }
      if (!job.stopped) {
        pending = job.publication;
        break;
      }
      if (draft == null && job.data.draftKey == key && job.canRetry) {
        retry ??= job.publication;
      }
    }
    return (draft: draft, pending: pending, retry: retry);
  });

  Future<void> saveDraft(
    AccountSessionSnapshot account,
    FeedSubmission draft,
  ) => _edit(account, (state) {
    if (!state.drafts.containsKey(draft.draftKey) &&
        state.drafts.length >= _maxDrafts) {
      throw const FeedSubmissionRejected('drafts_full');
    }
    state.drafts[draft.draftKey] = draft;
  });

  Future<void> discardDraft(AccountSessionSnapshot account, String key) =>
      _edit(account, (state) => state.drafts.remove(key));

  Future<void> enqueue(
    AccountSessionSnapshot account,
    FeedSubmission submission,
  ) async {
    await _edit(account, (state) {
      if (state.jobs.any((job) => job.data.id == submission.id)) return;
      if (!submission.isEditable && state.hasActiveCreation) {
        throw const FeedSubmissionRejected('queue_busy');
      }
      if (submission.originalId != null &&
          submission.text.isEmpty &&
          state.jobs.any(
            (job) =>
                job.data.text.isEmpty &&
                job.data.originalId == submission.originalId,
          )) {
        throw const FeedSubmissionRejected('plain_repost_already_exists');
      }
      if (state.jobs.length >= _maxJobs ||
          (submission.isEditable &&
              state.jobs.any((job) => job.data.editId == submission.editId))) {
        throw const FeedSubmissionRejected('queue_busy');
      }
      state.jobs.add(_PublishJob(submission));
      state.drafts.remove(submission.draftKey);
    });
    _notifyQueue(account);
    _wake();
  }

  Future<void> retry(
    AccountSessionSnapshot account,
    String submissionId,
  ) async {
    await _edit(account, (state) {
      final index = state.jobs.indexWhere((job) => job.data.id == submissionId);
      if (index < 0 || !state.jobs[index].canRetry) return;
      final submission = state.jobs[index].data;
      if (!submission.isEditable && state.hasActiveCreation) {
        throw const FeedSubmissionRejected('queue_busy');
      }
      state.jobs[index] = _PublishJob(
        submission,
        operationId: state.jobs[index].operationId,
      );
    });
    _notifyQueue(account);
    _wake();
  }

  Future<void> deletePost(AccountSessionSnapshot account, String id) =>
      _repository.deletePost(id, account);

  void _wake() {
    _timer?.cancel();
    _timer = null;
    if (_closed || _accounts.userId == null || _online?.value == false) return;
    if (_run != null) {
      _rerun = true;
      return;
    }
    final account = _accounts.capture();
    _run = _drain(account)
        .catchError((Object _, StackTrace _) {
          if (_current(account)) _schedule(const Duration(seconds: 30));
        })
        .whenComplete(() {
          _run = null;
          if (_rerun) {
            _rerun = false;
            _wake();
          }
        });
  }

  bool _current(AccountSessionSnapshot account) =>
      !_closed && _accounts.isCurrent(account);

  void _notifyQueue(AccountSessionSnapshot account) {
    if (_current(account)) _queueChanges.add(account);
  }

  Future<void> _drain(AccountSessionSnapshot account) async {
    final dir = await _directory(account.userId);
    while (_current(account) && _online?.value != false) {
      final jobs = (await _read(dir)).jobs.where((job) => !job.stopped).toList()
        ..sort((a, b) => a.next.compareTo(b.next));
      if (jobs.isEmpty || !_current(account)) return;
      final job = jobs.first;
      final delay = job.next.difference(_now());
      if (delay > Duration.zero) {
        _schedule(delay);
        return;
      }
      await _deliver(account, dir, job);
    }
  }

  void _schedule(Duration delay) {
    _timer?.cancel();
    _timer = Timer(delay, _wake);
  }

  Future<void> _deliver(
    AccountSessionSnapshot account,
    Directory dir,
    _PublishJob job,
  ) async {
    FeedPost? post;
    String? failure;
    _PublishJob? next;
    var retryable = false;
    try {
      post = await _repository.submitPost(
        job.data,
        (photo) => photoFile(dir, photo),
        account,
      );
    } on FeedPhotosProcessing {
      final delay = Duration(
        seconds: (2 << job.polls.clamp(0, 3)).clamp(2, 15),
      );
      next = _PublishJob(
        job.data,
        operationId: job.operationId,
        renewals: job.renewals,
        polls: job.polls + 1,
        next: _now().add(delay),
      );
    } on StaleAccountSessionException {
      return;
    } catch (error) {
      final code = error is FeedSubmissionRejected
          ? error.code
          : error is PostgrestException
          ? error.message
          : 'submission_failed';
      final rateLimited =
          error is PostgrestException &&
          {
            '429',
            '42901',
            'PT429',
            'media_capacity_exceeded',
          }.contains(error.code);
      // A per-account hourly cap needs a new window. Release the queue and
      // restore the draft instead of keeping its editor blocked by retries.
      retryable =
          code != 'post_hourly_rate_limited' &&
          (rateLimited || _transient(error));
      final tries = job.attempts + 1;
      if (code == 'photo_reservation_expired' &&
          job.data.photos.isNotEmpty &&
          job.renewals == 0) {
        next = _PublishJob(
          job.data.renewExpiredUpload(_uuid.v4()),
          operationId: job.operationId,
          renewals: 1,
        );
      } else if (retryable && tries < OutboxRetryPolicy.maxAutomaticAttempts) {
        final delay = OutboxRetryPolicy.delayAfterFailure(
          attempts: tries,
          operationId: job.data.id,
          rateLimited: rateLimited,
        );
        final serverDelay = _mediaRetryDelay(error);
        next = _PublishJob(
          job.data,
          operationId: job.operationId,
          attempts: tries,
          renewals: job.renewals,
          polls: job.polls,
          next: _now().add(serverDelay > delay ? serverDelay : delay),
        );
      } else {
        failure = code;
        if (retryable) {
          next = _PublishJob(
            job.data,
            operationId: job.operationId,
            attempts: tries,
            renewals: job.renewals,
            stopped: true,
          );
        }
      }
    }
    if (!_current(account)) return;
    await _edit(account, (state) {
      state.jobs.removeWhere((item) => item.data.id == job.data.id);
      if (next != null) state.jobs.add(next);
      if (failure != null && !retryable) {
        if (state.drafts.containsKey(job.data.draftKey) ||
            state.drafts.length >= _maxDrafts) {
          state.jobs.add(
            _PublishJob(job.data, operationId: job.operationId, stopped: true),
          );
        } else {
          state.drafts[job.data.draftKey] = job.data;
        }
      }
    });
    if (_current(account) && (post != null || failure != null)) {
      _notifyQueue(account);
      _events.add((
        account: account,
        operationId: job.operationId,
        submission: job.data,
        post: post,
        failure: failure,
        retryable: retryable,
      ));
    }
  }

  static Duration _mediaRetryDelay(Object error) {
    if (error is! PostgrestException ||
        error.code != 'media_capacity_exceeded') {
      return Duration.zero;
    }
    Object? details = error.details;
    if (details is String) {
      try {
        details = jsonDecode(details);
      } on FormatException {
        return Duration.zero;
      }
    }
    return switch (details) {
      {'retry_after_seconds': final int seconds}
          when seconds > 0 && seconds <= 300 =>
        Duration(seconds: seconds),
      _ => Duration.zero,
    };
  }

  static bool _transient(Object error) => switch (error) {
    TimeoutException() || SocketException() || HttpException() => true,
    StorageException(:final statusCode) =>
      statusCode == null ||
          (int.tryParse(statusCode) ?? 0) >= 500 ||
          statusCode == '408' ||
          statusCode == '429',
    PostgrestException(:final code) =>
      code == null ||
          code.startsWith('08') ||
          code.startsWith('PT5') ||
          code.startsWith('PGRST0') ||
          code == '57014',
    _ => error.runtimeType.toString() == 'ClientException',
  };

  Future<void> _edit(
    AccountSessionSnapshot account,
    void Function(_Manifest) change,
  ) => _accounts.commit(account, () async {
    final dir = await _directory(account.userId);
    final manifest = await _read(dir);
    final previous = manifest.photos;
    change(manifest);
    await dir.create(recursive: true);
    final target = _manifest(dir);
    final temp = File('${target.path}.tmp');
    await temp.writeAsString(jsonEncode(manifest.toJson()), flush: true);
    await temp.rename(target.path);
    final retained = manifest.photos.map((photo) => photo.id).toSet();
    for (final photo in previous.where(
      (photo) => !retained.contains(photo.id),
    )) {
      try {
        await photoFile(dir, photo).delete();
      } on FileSystemException {
        /* Logout retries cleanup. */
      }
    }
  });

  static File _manifest(Directory dir) => File(p.join(dir.path, 'posts.json'));

  static Future<_Manifest> _read(Directory dir) async {
    final file = _manifest(dir);
    if (!await file.exists()) return _Manifest({}, []);
    return _Manifest.fromJson(
      jsonDecode(await file.readAsString()) as Map<String, dynamic>,
    );
  }

  Future<void> clearUser(String userId) async {
    final dir = await _directory(userId);
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  Future<void> dispose() async {
    _closed = true;
    _timer?.cancel();
    _accounts.generationChanges.removeListener(_wake);
    _online?.removeListener(_wake);
    await _run;
    await _queueChanges.close();
    await _events.close();
  }
}

class _Manifest {
  _Manifest(this.drafts, this.jobs);

  factory _Manifest.fromJson(Map<String, dynamic> json) => _Manifest(
    {
      for (final entry in (json['drafts'] as Map<String, dynamic>).entries)
        entry.key: FeedSubmission.fromJson(entry.value as Map<String, dynamic>),
    },
    [
      for (final job in json['jobs'] as List<dynamic>)
        _PublishJob.fromJson(job as Map<String, dynamic>),
    ],
  );

  final Map<String, FeedSubmission> drafts;
  final List<_PublishJob> jobs;

  bool get hasActiveCreation =>
      jobs.any((job) => !job.stopped && !job.data.isEditable);

  List<FeedDraftPhoto> get photos => [
    for (final draft in drafts.values) ...draft.photos,
    for (final job in jobs) ...job.data.photos,
  ];

  Map<String, Object> toJson() => {
    'drafts': drafts.map((key, data) => MapEntry(key, data.toJson())),
    'jobs': jobs.map((job) => job.toJson()).toList(),
  };
}

class _PublishJob {
  _PublishJob(
    this.data, {
    String? operationId,
    this.attempts = 0,
    this.polls = 0,
    this.renewals = 0,
    DateTime? next,
    this.stopped = false,
  }) : operationId = operationId ?? data.id,
       next = next ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

  factory _PublishJob.fromJson(Map<String, dynamic> json) => _PublishJob(
    FeedSubmission.fromJson(json['data'] as Map<String, dynamic>),
    operationId: json['operationId'] as String?,
    attempts: json['attempts'] as int,
    polls: json['polls'] as int,
    renewals: json['renewals'] as int? ?? 0,
    next: DateTime.parse(json['next'] as String),
    stopped: json['stopped'] == true,
  );

  final FeedSubmission data;
  final String operationId;
  FeedPublicationJob get publication =>
      (operationId: operationId, submission: data);
  final int attempts, polls, renewals;
  final DateTime next;
  final bool stopped;
  bool get canRetry => stopped && attempts > 0;

  Map<String, Object> toJson() => {
    'data': data.toJson(),
    if (operationId != data.id) 'operationId': operationId,
    'attempts': attempts,
    'polls': polls,
    'renewals': renewals,
    'next': next.toIso8601String(),
    'stopped': stopped,
  };
}
