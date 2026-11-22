import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import 'package:yap_chat/core/services/services.dart';
import 'package:yap_chat/repositories/feed/feed.dart';

/// A single bounded batch queue for every feed surface of the current account.
class FeedAttentionCubit extends Cubit<Map<String, int>> {
  FeedAttentionCubit(
    this._repository,
    this._account,
    this._isCurrent, {
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now,
       super(const {});

  static const batchDelay = Duration(milliseconds: 2500);
  static const _batchSize = 30;
  static const _queueLimit = 120;
  static const _trackedLimit = 256;
  static const _dwellLimit = 120000;
  final IFeedAttentionRepository _repository;
  final AccountSessionSnapshot _account;
  final bool Function() _isCurrent;
  final DateTime Function() _now;
  final _visibleDeliveries = <String, _AttentionDelivery>{};
  final _pending = <FeedAttentionEvent>[];
  List<FeedAttentionEvent>? _retry;
  Timer? _timer;
  bool _sending = false;
  int _attempts = 0;

  bool get _active => !isClosed && _isCurrent();

  int viewsFor(FeedPost post) => math.max(post.viewCount, state[post.id] ?? 0);

  FeedAttentionVisit visit(FeedDelivery delivery, {required bool opened}) =>
      FeedAttentionVisit._(this, delivery, opened);

  void _sample(
    FeedDelivery delivery, {
    required int continuousMs,
    required int activeMs,
    required double fraction,
    required bool opened,
  }) {
    if (!_active || !delivery.expiresAt.isAfter(_now())) return;
    if (!_visibleDeliveries.containsKey(delivery.id) &&
        _visibleDeliveries.length >= _trackedLimit) {
      _visibleDeliveries.remove(_visibleDeliveries.keys.first);
    }
    final reading = _visibleDeliveries.putIfAbsent(
      delivery.id,
      _AttentionDelivery.new,
    );
    if (reading.rejected) return;
    reading.activeMs = math.min(_dwellLimit, reading.activeMs + activeMs);
    if (!reading.impressed && continuousMs >= 1000) {
      reading.impressed = _enqueue(
        delivery,
        FeedAttentionKind.impression,
        visibleFraction: fraction,
      );
    }
    if (!reading.impressed) return;
    if (opened && !reading.opened) {
      reading.opened = _enqueue(delivery, FeedAttentionKind.openPost);
    }
    _recordDwell(delivery, reading, minimum: 5000);
  }

  void _finish(FeedDelivery delivery) {
    final reading = _visibleDeliveries[delivery.id];
    if (reading != null && reading.impressed && !reading.rejected) {
      _recordDwell(delivery, reading, minimum: 1000);
    }
  }

  void _recordDwell(
    FeedDelivery delivery,
    _AttentionDelivery reading, {
    required int minimum,
  }) {
    if (reading.activeMs - reading.sentMs >= minimum &&
        _enqueue(
          delivery,
          FeedAttentionKind.dwell,
          activeMs: reading.activeMs,
        )) {
      reading.sentMs = reading.activeMs;
    }
  }

  bool _enqueue(
    FeedDelivery delivery,
    FeedAttentionKind kind, {
    double? visibleFraction,
    int? activeMs,
  }) {
    if (!_active ||
        _pending.length >= _queueLimit ||
        !delivery.expiresAt.isAfter(_now())) {
      return false;
    }
    _pending.add(
      FeedAttentionEvent(
        id: const Uuid().v4(),
        delivery: delivery,
        kind: kind,
        visibleFraction: visibleFraction,
        activeMs: activeMs,
      ),
    );
    _schedule();
    return true;
  }

  void _schedule([Duration delay = batchDelay]) {
    if (!_active || _sending || _timer != null) return;
    if (_pending.isEmpty && _retry == null) return;
    _timer = Timer(delay, () {
      _timer = null;
      unawaited(_flush());
    });
  }

  Future<void> _flush() async {
    if (!_active || _sending) return;
    final now = _now();
    _pending.removeWhere((event) => !event.delivery.expiresAt.isAfter(now));
    final retry = _retry;
    _retry = null;
    final List<FeedAttentionEvent> batch;
    if (retry != null) {
      batch = retry
          .where((event) => event.delivery.expiresAt.isAfter(now))
          .toList();
    } else {
      batch = _pending.take(_batchSize).toList();
      _pending.removeRange(0, batch.length);
    }
    if (batch.isEmpty) {
      _attempts = 0;
      _schedule();
      return;
    }
    _sending = true;
    var delay = batchDelay;
    try {
      final counts = await _repository.recordAttention(batch, _account);
      if (_active) _publishCounts(counts);
      _attempts = 0;
    } catch (error) {
      if (_active && _isRetriable(error) && _attempts < 3) {
        _retry = batch;
        _attempts++;
        delay = Duration(seconds: 1 << (_attempts + 1));
      } else {
        _attempts = 0;
        final rejected = batch.map((event) => event.delivery.id).toSet();
        for (final id in rejected) {
          _visibleDeliveries[id]?.rejected = true;
        }
        _pending.removeWhere((event) => rejected.contains(event.delivery.id));
      }
    } finally {
      _sending = false;
      _schedule(delay);
    }
  }

  bool _isRetriable(Object error) =>
      error is TimeoutException ||
      error is IOException ||
      error is PostgrestException &&
          const {
            '429',
            '42901',
            '500',
            '502',
            '503',
            '504',
            'PGRST000',
          }.contains(error.code);

  void _publishCounts(Map<String, int> incoming) {
    if (!incoming.entries.any(
      (entry) => entry.value > (state[entry.key] ?? 0),
    )) {
      return;
    }
    final counts = Map<String, int>.of(state);
    for (final entry in incoming.entries) {
      if (entry.value <= (counts[entry.key] ?? 0)) continue;
      counts.remove(entry.key);
      counts[entry.key] = entry.value;
    }
    while (counts.length > 500) {
      counts.remove(counts.keys.first);
    }
    emit(Map.unmodifiable(counts));
  }

  @override
  Future<void> close() {
    _timer?.cancel();
    _retry = null;
    _pending.clear();
    _visibleDeliveries.clear();
    return super.close();
  }
}

class _AttentionDelivery {
  int activeMs = 0;
  int sentMs = 0;
  bool impressed = false;
  bool opened = false;
  bool rejected = false;
}

/// Tracks one mounted card. Interruptions reset the uninterrupted view timer.
class FeedAttentionVisit {
  FeedAttentionVisit._(this._reporter, this._delivery, this._opened);

  final FeedAttentionCubit _reporter;
  final FeedDelivery _delivery;
  final bool _opened;
  int? _lastMs;
  int _continuousMs = 0;
  double _fraction = 1;

  void sample(int elapsedMs, double fraction) {
    if (fraction < .5) {
      stop();
      return;
    }
    final previous = _lastMs;
    final gap = previous == null ? 0 : elapsedMs - previous;
    // A stalled or suspended viewport provides no evidence of visibility.
    if (gap > 650) stop();
    final active = gap <= 650 ? math.max(0, gap) : 0;
    _lastMs = elapsedMs;
    _continuousMs += active;
    _fraction = math.min(_fraction, fraction);
    _reporter._sample(
      _delivery,
      continuousMs: _continuousMs,
      activeMs: active,
      fraction: _fraction,
      opened: _opened,
    );
  }

  void stop() {
    if (_lastMs == null) return;
    _lastMs = null;
    _continuousMs = 0;
    _fraction = 1;
    _reporter._finish(_delivery);
  }
}
