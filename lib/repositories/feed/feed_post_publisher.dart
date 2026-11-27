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

typedef FeedPublicationJob = ({
  String operationId,
  FeedSubmission submission,
  FeedPublicationPhase phase,
  bool cancelling,
});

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
    this._apiReadyGeneration,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    _accounts.generationChanges.addListener(_wake);
    _online?.addListener(_connectionChanged);
    _apiReadyGeneration?.addListener(_apiRecovered);
    _wake();
  }

  static const maxPhotos = 3;
  static const maxPhotoBytes = 5 * 1024 * 1024;
  static const _maxJobs = 8;
  static const _maxDrafts = 24;
  static const _processingBudget = Duration(minutes: 2);
  static const _uuid = Uuid();
  static final _fileId = RegExp(r'^[a-f0-9-]{36}$');
  final AccountSessionController _accounts;
  final IFeedSubmissionRepository _repository;
  final Future<Directory> Function() _supportDirectory;
  final String _environment;
  final ValueListenable<bool?>? _online;
  final ValueListenable<int>? _apiReadyGeneration;
  final DateTime Function() _now;
  final _events = StreamController<FeedPostDelivery>.broadcast();
  final _queueChanges = StreamController<AccountSessionSnapshot>.broadcast();
  Timer? _timer;
  Future<void>? _run;
  _PublicationAttempt? _activeAttempt;
  AccountSessionSnapshot? _recoveredAccount;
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
    () async => (await _read(await _directory(account.userId))).draftFor(key),
  );

  Future<FeedComposerState> loadComposer(
    AccountSessionSnapshot account,
    String key,
  ) => _accounts.commit(account, () async {
    final manifest = await _read(await _directory(account.userId));
    final draft = manifest.draftFor(key);
    FeedPublicationJob? pending;
    FeedPublicationJob? retry;
    for (final job in manifest.jobs) {
      if (key.startsWith('edit:')
          ? job.data.draftKey != key
          : job.data.isEditable) {
        continue;
      }
      if (!job.unresolved) continue;
      final attempt = _activeAttempt;
      final phase = job.phase(
        online: _online?.value != false,
        now: _now(),
        activePhase: attempt != null && attempt.matches(account, job)
            ? attempt.phase
            : null,
      );
      final view = (
        operationId: job.operationId,
        submission: job.data,
        phase: phase,
        cancelling: job.cancelling,
      );
      if (job.stopped) {
        retry ??= view;
      } else {
        pending = view;
        break;
      }
    }
    return (
      draft: draft,
      pending: pending,
      retry: pending == null ? retry : null,
    );
  });

  Future<void> saveDraft(
    AccountSessionSnapshot account,
    FeedSubmission draft,
  ) => _edit(account, (state) {
    if (!state.drafts.containsKey(draft.draftKey) &&
        state.drafts.length >= _maxDrafts) {
      throw const FeedSubmissionRejected('drafts_full');
    }
    state.removeParkedDraft(draft.draftKey);
    state.drafts[draft.draftKey] = draft;
  });

  Future<void> discardDraft(AccountSessionSnapshot account, String key) =>
      _edit(account, (state) {
        state.removeParkedDraft(key);
        state.drafts.remove(key);
      });

  Future<void> enqueue(
    AccountSessionSnapshot account,
    FeedSubmission submission,
  ) async {
    await _edit(account, (state) {
      state.removeParkedDraft(submission.draftKey);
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
      if (index < 0) return;
      final job = state.jobs[index];
      if (!job.stopped || !job.unresolved) return;
      if (!job.data.isEditable &&
          state.jobs.any(
            (other) => other != job && !other.data.isEditable && !other.stopped,
          )) {
        throw const FeedSubmissionRejected('queue_busy');
      }
      state.jobs[index] = _PublishJob(
        job.data,
        operationId: job.operationId,
        cancelling: job.cancelling,
        next: job.next,
        earlyRetryUsed: job.earlyRetryUsed,
      );
    });
    _notifyQueue(account);
    _wake();
  }

  Future<void> requestCancellation(
    AccountSessionSnapshot account,
    String operationId,
  ) async {
    var requested = false;
    await _edit(account, (state) {
      final index = state.jobs.indexWhere(
        (job) => job.operationId == operationId,
      );
      if (index < 0) return;
      final job = state.jobs[index];
      if (!job.unresolved || job.data.isEditable || job.cancelling) return;
      state.jobs[index] = _PublishJob(
        job.data,
        operationId: operationId,
        cancelling: true,
        earlyRetryUsed: job.earlyRetryUsed,
      );
      requested = true;
    });
    if (!requested || !_current(account)) return;
    final attempt = _activeAttempt;
    if (attempt != null &&
        attempt.operationId == operationId &&
        attempt.belongsTo(account)) {
      attempt.interrupted = true;
    }
    _notifyQueue(account);
    _wake();
  }

  Future<void> deletePost(AccountSessionSnapshot account, String id) =>
      _repository.deletePost(id, account);

  void _connectionChanged() {
    if (!_closed && _accounts.userId != null) {
      _notifyQueue(_accounts.capture());
    }
    _wake();
  }

  void _apiRecovered() {
    if (_closed ||
        _accounts.userId == null ||
        _online?.value == false ||
        _activeAttempt != null) {
      return;
    }
    _recoveredAccount = _accounts.capture();
    _wake();
  }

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
      final recovered = _recoveredAccount;
      _recoveredAccount = null;
      final jobs = (await _read(dir)).jobs.where((job) => !job.stopped).toList()
        ..sort((a, b) => a.wakeAt.compareTo(b.wakeAt));
      if (jobs.isEmpty || !_current(account)) return;
      final job = jobs.first;
      final now = _now();
      if (recovered != null && _current(recovered)) {
        final candidate = jobs
            .where((item) => item.canRetryEarly(now))
            .firstOrNull;
        if (candidate != null) {
          await _accelerateRetry(account, candidate);
          continue;
        }
      }
      final delay = job.wakeAt.difference(now);
      if (delay > Duration.zero) {
        _schedule(delay);
        return;
      }
      if (job.processingDeadline case final deadline?
          when !deadline.isAfter(now)) {
        await _edit(account, (state) {
          final index = state.jobs.indexWhere(
            (current) =>
                current.operationId == job.operationId && !current.cancelling,
          );
          if (index >= 0) state.jobs[index] = job.advance(stopped: true);
        });
        _notifyQueue(account);
        continue;
      }
      await _deliver(account, dir, job);
    }
  }

  Future<void> _accelerateRetry(
    AccountSessionSnapshot account,
    _PublishJob candidate,
  ) => _edit(account, (state) {
    final index = state.jobs.indexWhere(
      (job) =>
          job.operationId == candidate.operationId &&
          job.cancelling == candidate.cancelling &&
          job.next == candidate.next,
    );
    final now = _now();
    if (index < 0 ||
        _online?.value == false ||
        !state.jobs[index].canRetryEarly(now)) {
      return;
    }
    // Consume the acceleration durably before sending, even across restarts.
    state.jobs[index] = state.jobs[index].advance(
      next: now,
      transportBackoff: false,
      earlyRetryUsed: true,
    );
  });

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
    var restoreDraft = false;
    var renewId = false;
    final attempt = _PublicationAttempt(account, job.operationId);
    _activeAttempt = attempt;
    try {
      if (job.cancelling) {
        final result = await _repository.cancelSubmission(job.data.id, account);
        post = result.post;
        restoreDraft = renewId = !result.wasPublished;
        if (result.wasPublished && post == null) {
          failure = 'publication_no_longer_available';
        }
      } else {
        post = await _repository.submitPost(
          job.data,
          (photo) => photoFile(dir, photo),
          account,
          onPhase: (phase) {
            if (!_current(account)) throw const StaleAccountSessionException();
            if (attempt.interrupted) throw const FeedSubmissionInterrupted();
            final previous =
                attempt.phase ??
                job.phase(online: _online?.value != false, now: _now());
            attempt.phase = phase;
            if (previous != phase) _notifyQueue(account);
          },
        );
      }
    } on FeedPhotosProcessing {
      final delay = Duration(
        seconds: (2 << job.polls.clamp(0, 3)).clamp(2, 15),
      );
      final now = _now();
      next = job.advance(
        processingSince: job.processingSince ?? now,
        polls: job.polls + 1,
        next: now.add(delay),
        transportBackoff: false,
      );
    } on StaleAccountSessionException {
      return;
    } on FeedSubmissionInterrupted {
      return;
    } catch (error) {
      final code = error is FeedSubmissionRejected
          ? error.code
          : error is PostgrestException
          ? error.message
          : 'submission_failed';
      final rateLimited =
          (error is StorageException && error.statusCode == '429') ||
          error is PostgrestException &&
              {
                '429',
                '42901',
                'PT429',
                'media_capacity_exceeded',
              }.contains(error.code);
      // A per-account hourly cap needs a new window. Release the queue and
      // restore the draft instead of keeping its editor blocked by retries.
      final automatic =
          code != 'post_hourly_rate_limited' &&
          (rateLimited || _transient(error));
      final tries = job.attempts + 1;
      if (automatic && tries < OutboxRetryPolicy.maxAutomaticAttempts) {
        final delay = OutboxRetryPolicy.delayAfterFailure(
          attempts: tries,
          operationId: job.data.id,
          rateLimited: rateLimited,
        );
        final serverDelay = _mediaRetryDelay(error);
        next = job.advance(
          attempts: tries,
          next: _now().add(serverDelay > delay ? serverDelay : delay),
          transportBackoff:
              !rateLimited && AppConnectionStatus.isConnectionFailure(error),
        );
      } else {
        failure = job.cancelling ? 'cancellation_failed' : code;
        retryable = automatic || job.cancelling;
        if (retryable) {
          final now = _now();
          final serverDelay = _mediaRetryDelay(error);
          final rateLimitFloor = OutboxRetryPolicy.delayAfterFailure(
            attempts: 1,
            operationId: job.operationId,
            rateLimited: true,
          );
          next = job.advance(
            attempts: tries,
            stopped: true,
            transportBackoff: false,
            next: rateLimited
                ? now.add(
                    serverDelay > rateLimitFloor ? serverDelay : rateLimitFloor,
                  )
                : now,
          );
        } else {
          restoreDraft = true;
          renewId =
              code == 'photo_reservation_expired' ||
              code == 'feed_submission_cancelled';
        }
      }
    } finally {
      _activeAttempt = null;
    }
    if (!_current(account)) return;
    var settled = false;
    await _edit(account, (state) {
      final index = state.jobs.indexWhere(
        (item) =>
            item.operationId == job.operationId && item.data.id == job.data.id,
      );
      if (index < 0) return;
      final current = state.jobs[index];
      // A known successful publish wins. A late error or pending result
      // cannot replace an already persisted cancellation intent.
      if (current.cancelling != job.cancelling && post == null) return;
      settled = true;
      state.jobs.removeAt(index);
      if (next != null) state.jobs.insert(index, next);
      if (restoreDraft) {
        final draft = renewId
            ? job.data.withNewPublicationId(_uuid.v4())
            : job.data;
        if (state.drafts.containsKey(job.data.draftKey) ||
            state.drafts.length >= _maxDrafts) {
          state.jobs.add(_PublishJob(draft, stopped: true));
        } else {
          state.drafts[draft.draftKey] = draft;
        }
      }
    });
    if (!settled || !_current(account)) return;
    if (post != null ||
        failure != null ||
        restoreDraft ||
        next?.phase(online: true, now: _now()) !=
            job.phase(online: true, now: _now())) {
      _notifyQueue(account);
    }
    if (_current(account) && (post != null || failure != null)) {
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
    _online?.removeListener(_connectionChanged);
    _apiReadyGeneration?.removeListener(_apiRecovered);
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
      jobs.any((job) => job.unresolved && !job.data.isEditable);

  FeedSubmission? draftFor(String key) =>
      drafts[key] ??
      jobs
          .where((job) => !job.unresolved && job.data.draftKey == key)
          .firstOrNull
          ?.data;

  void removeParkedDraft(String key) =>
      jobs.removeWhere((job) => !job.unresolved && job.data.draftKey == key);

  List<FeedDraftPhoto> get photos => [
    for (final draft in drafts.values) ...draft.photos,
    for (final job in jobs) ...job.data.photos,
  ];

  Map<String, Object> toJson() => {
    'drafts': drafts.map((key, data) => MapEntry(key, data.toJson())),
    'jobs': jobs.map((job) => job.toJson()).toList(),
  };
}

class _PublicationAttempt {
  _PublicationAttempt(this.account, this.operationId);

  final AccountSessionSnapshot account;
  final String operationId;
  FeedPublicationPhase? phase;
  bool interrupted = false;

  bool belongsTo(AccountSessionSnapshot other) =>
      account.userId == other.userId && account.generation == other.generation;

  bool matches(AccountSessionSnapshot other, _PublishJob job) =>
      belongsTo(other) && operationId == job.operationId;
}

class _PublishJob {
  _PublishJob(
    this.data, {
    String? operationId,
    this.attempts = 0,
    this.polls = 0,
    this.processingSince,
    this.cancelling = false,
    this.transportBackoff = false,
    this.earlyRetryUsed = false,
    DateTime? next,
    this.stopped = false,
  }) : operationId = operationId ?? data.id,
       next = next ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

  factory _PublishJob.fromJson(Map<String, dynamic> json) => _PublishJob(
    FeedSubmission.fromJson(json['data'] as Map<String, dynamic>),
    operationId: json['operationId'] as String?,
    attempts: json['attempts'] as int,
    polls: json['polls'] as int,
    processingSince: DateTime.tryParse(
      json['processingSince'] as String? ?? '',
    ),
    cancelling: json['cancelling'] == true,
    transportBackoff: json['transportBackoff'] == true,
    earlyRetryUsed: json['earlyRetryUsed'] == true,
    next: DateTime.parse(json['next'] as String),
    stopped: json['stopped'] == true,
  );

  final FeedSubmission data;
  final String operationId;
  final int attempts, polls;
  final DateTime? processingSince;
  final DateTime next;
  final bool stopped, cancelling;
  final bool transportBackoff, earlyRetryUsed;
  bool get unresolved =>
      !stopped || cancelling || attempts > 0 || processingSince != null;

  DateTime? get processingDeadline =>
      processingSince?.add(FeedPostPublisher._processingBudget);

  DateTime get wakeAt {
    final deadline = processingDeadline;
    return deadline != null && deadline.isBefore(next) ? deadline : next;
  }

  bool canRetryEarly(DateTime now) =>
      !stopped && transportBackoff && !earlyRetryUsed && wakeAt.isAfter(now);

  FeedPublicationPhase phase({
    required bool online,
    required DateTime now,
    FeedPublicationPhase? activePhase,
  }) {
    if (cancelling) {
      if (stopped) return FeedPublicationPhase.cancellationPaused;
      if (!online) return FeedPublicationPhase.cancellationOffline;
      return next.isAfter(now)
          ? FeedPublicationPhase.cancellationBackoff
          : FeedPublicationPhase.cancelling;
    }
    if (stopped) return FeedPublicationPhase.paused;
    if (!online) return FeedPublicationPhase.offline;
    if (activePhase != null) return activePhase;
    if (next.isAfter(now) && (attempts > 0 || processingSince == null)) {
      return FeedPublicationPhase.backingOff;
    }
    if (processingSince != null) return FeedPublicationPhase.processing;
    return FeedPublicationPhase.queued;
  }

  _PublishJob advance({
    int? attempts,
    int? polls,
    DateTime? processingSince,
    DateTime? next,
    bool? stopped,
    bool? transportBackoff,
    bool? earlyRetryUsed,
  }) => _PublishJob(
    data,
    operationId: operationId,
    attempts: attempts ?? this.attempts,
    polls: polls ?? this.polls,
    processingSince: processingSince ?? this.processingSince,
    next: next ?? this.next,
    stopped: stopped ?? this.stopped,
    cancelling: cancelling,
    transportBackoff: transportBackoff ?? this.transportBackoff,
    earlyRetryUsed: earlyRetryUsed ?? this.earlyRetryUsed,
  );

  Map<String, Object> toJson() => {
    'data': data.toJson(),
    if (operationId != data.id) 'operationId': operationId,
    'attempts': attempts,
    'polls': polls,
    if (processingSince != null)
      'processingSince': processingSince!.toIso8601String(),
    if (cancelling) 'cancelling': true,
    if (transportBackoff) 'transportBackoff': true,
    if (earlyRetryUsed) 'earlyRetryUsed': true,
    'next': next.toIso8601String(),
    'stopped': stopped,
  };
}
