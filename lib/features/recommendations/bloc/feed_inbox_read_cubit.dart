import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:http/http.dart' show ClientException;
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:yap_chat/core/services/services.dart';
import 'package:yap_chat/repositories/feed/feed.dart';

/// Tracks live page receipts and the last confirmed group count for one account.
class FeedInboxReadCubit extends Cubit<int> {
  FeedInboxReadCubit(
    this._repository,
    this._account, {
    required this._active,
    required this._listBusy,
    required this._clock,
    this._networkAvailable,
    this._networkChanges,
  }) : super(0) {
    _networkChanges?.addListener(_networkChanged);
  }

  static const _receiptLifetime = Duration(minutes: 10);
  static const _maxReceipts = 32;
  static const _maxReceiptAttempts = 3;
  static const _summaryFreshness = Duration(seconds: 30);
  static const _summaryWindow = Duration(minutes: 1);
  static const _summaryWindowBudget = 10;
  static const _summaryBurst = 3;

  final IFeedInboxRepository _repository;
  final AccountSessionSnapshot _account;
  final bool Function() _active, _listBusy;
  final DateTime Function() _clock;
  final bool? Function()? _networkAvailable;
  final Listenable? _networkChanges;
  // Stagger foreground checks while leaving room in the shared read quota.
  final _summaryInterval = Duration(seconds: 90 + Random().nextInt(16));
  final _receipts = <_PageReceipt>[];
  final _summaryRequests = Queue<DateTime>();
  Timer? _wake;
  DateTime? _summaryAt, _summaryPausedUntil, _ackPausedUntil;
  String? _summaryCursor;
  int _partialCount = 0, _summaryRevision = 0;
  bool _badgeVisible = false, _listVisible = false;
  bool _summaryDenied = false;
  bool _acknowledging = false, _scanning = false, _disposed = false;

  bool get _online =>
      !_disposed && _active() && _networkAvailable?.call() != false;
  bool get needsPaintSample =>
      _listVisible && _receipts.any((receipt) => receipt.unseen.isNotEmpty);

  void setBadgeVisible(bool value) {
    if (_badgeVisible == value) return;
    _badgeVisible = value;
    if (!value) _discardSummaryScan();
    pump();
  }

  void setListVisible(bool value) {
    if (_listVisible == value) return;
    _listVisible = value;
    pump();
  }

  void clearPages() {
    _receipts.clear();
    pump();
  }

  void registerPage(
    FeedInboxPage page,
    Map<String, FeedInboxEntry> entries,
    DateTime requestedAt,
  ) {
    final id = page.readReceipt;
    if (id == null || _receipts.any((receipt) => receipt.id == id)) return;
    final unread = page.items.where((item) => item.unread).toSet();
    final expiresAt = requestedAt.add(_receiptLifetime);
    if (unread.isEmpty ||
        !_clock().isBefore(expiresAt) ||
        unread.any((item) => !identical(entries[item.id]?.item, item))) {
      return;
    }
    _receipts.removeWhere((receipt) => !_clock().isBefore(receipt.expiresAt));
    if (_receipts.length >= _maxReceipts) _receipts.removeAt(0);
    _receipts.add(_PageReceipt(id, unread, expiresAt));
  }

  void reportPainted(Set<FeedInboxItem> items) {
    if (!_listVisible || !_active() || _disposed) return;
    var ready = false;
    for (final receipt in _receipts) {
      if (receipt.unseen.isEmpty) continue;
      receipt.unseen.removeAll(items);
      ready = ready || receipt.unseen.isEmpty;
    }
    if (ready) pump();
  }

  void invalidateAccess() {
    _receipts.clear();
    _invalidateSummary();
    if (!_disposed) emit(0);
    pump();
  }

  void _invalidateSummary() {
    _discardSummaryScan();
    _summaryAt = null;
    _summaryDenied = false;
  }

  void _discardSummaryScan() {
    _summaryRevision++;
    _clearSummaryProgress();
  }

  void _clearSummaryProgress() {
    _summaryCursor = null;
    _partialCount = 0;
  }

  void _networkChanged() {
    if (_networkAvailable?.call() == false) _discardSummaryScan();
    pump();
  }

  /// Called when visibility, connectivity or pending list work changes.
  void pump() {
    _wake?.cancel();
    _wake = null;
    if (!_online || _listBusy() || _acknowledging) return;
    if (_listVisible) {
      _drainReceipts();
    } else if (_badgeVisible && !_scanning) {
      _requestSummary();
    }
  }

  void _drainReceipts() {
    final now = _clock();
    _receipts.removeWhere((receipt) => !now.isBefore(receipt.expiresAt));
    DateTime? earliest;
    final pausedUntil = _ackPausedUntil;
    for (final receipt in _receipts) {
      if (receipt.unseen.isNotEmpty) continue;
      if (pausedUntil != null && pausedUntil.isAfter(now)) {
        _schedule(pausedUntil.difference(now));
        return;
      }
      final retryAt = receipt.retryAt;
      if (retryAt == null || !retryAt.isAfter(now)) {
        _acknowledging = true;
        unawaited(_acknowledge(receipt));
        return;
      }
      if (earliest == null || retryAt.isBefore(earliest)) earliest = retryAt;
    }
    if (earliest != null) _schedule(earliest.difference(now));
  }

  Future<void> _acknowledge(_PageReceipt receipt) async {
    receipt.attempts++;
    try {
      final complete = await _repository.markInboxRead(receipt.id, _account);
      if (!_disposed && _active()) _invalidateSummary();
      if (complete) {
        _receipts.remove(receipt);
      } else {
        _retryReceipt(receipt, rateLimited: false);
      }
    } catch (error) {
      final code = error is PostgrestException ? error.code : null;
      final rateLimited = _rateLimited(code);
      if (rateLimited) _ackPausedUntil = _clock().add(_summaryWindow);
      if (rateLimited ||
          error is SocketException ||
          error is HttpException ||
          error is ClientException ||
          error is TimeoutException ||
          code?.startsWith('PT5') == true ||
          code?.startsWith('08') == true ||
          code?.startsWith('PGRST00') == true) {
        // A lost response may have marked events. Refresh the server count.
        if (!_disposed && _active()) _invalidateSummary();
        _retryReceipt(receipt, rateLimited: rateLimited);
      } else {
        if (code == 'PT410' && !_disposed && _active()) _invalidateSummary();
        _receipts.remove(receipt);
      }
    } finally {
      _acknowledging = false;
      pump();
    }
  }

  void _retryReceipt(_PageReceipt receipt, {required bool rateLimited}) {
    final next = _clock().add(
      OutboxRetryPolicy.delayAfterFailure(
        attempts: receipt.attempts,
        operationId: receipt.id,
        rateLimited: rateLimited,
      ),
    );
    if (receipt.attempts >= _maxReceiptAttempts ||
        !next.isBefore(receipt.expiresAt)) {
      _receipts.remove(receipt);
    } else {
      receipt.retryAt = next;
    }
  }

  bool get _canScan =>
      _online &&
      _badgeVisible &&
      !_listVisible &&
      !_listBusy() &&
      !_acknowledging;

  void _requestSummary() {
    final now = _clock();
    final confirmedAt = _summaryAt;
    if (confirmedAt != null &&
        now.difference(confirmedAt) < _summaryFreshness) {
      if (!_summaryDenied) {
        _schedule(confirmedAt.add(_summaryInterval).difference(now));
      }
      return;
    }
    final wait = _summaryDelay(now);
    if (wait > Duration.zero) {
      _schedule(wait);
      return;
    }
    _scanning = true;
    _summaryDenied = false;
    unawaited(_scanSummary(_summaryRevision));
  }

  Duration _summaryDelay(DateTime now) {
    final cutoff = now.subtract(_summaryWindow);
    while (_summaryRequests.isNotEmpty &&
        !_summaryRequests.first.isAfter(cutoff)) {
      _summaryRequests.removeFirst();
    }
    final paused = _summaryPausedUntil?.difference(now) ?? Duration.zero;
    final budget = _summaryRequests.length < _summaryWindowBudget
        ? Duration.zero
        : _summaryRequests.first.add(_summaryWindow).difference(now);
    return paused > budget ? paused : budget;
  }

  Future<void> _scanSummary(int revision) async {
    var continueScan = false;
    try {
      for (var page = 0; page < _summaryBurst; page++) {
        if (!_canScan || revision != _summaryRevision) break;
        final now = _clock();
        if (_summaryDelay(now) > Duration.zero) {
          continueScan = true;
          break;
        }
        final cursor = _summaryCursor;
        _summaryRequests.addLast(now);
        final result = await _repository.getInboxUnread(
          _account,
          cursor: cursor,
        );
        if (!_canScan || revision != _summaryRevision) break;
        if (result.unreadCount < 0 ||
            (result.nextCursor != null && result.nextCursor == cursor)) {
          _clearSummaryProgress();
          continueScan = false;
          break;
        }
        _partialCount = (_partialCount + result.unreadCount).clamp(0, 100);
        _summaryCursor = result.nextCursor;
        if (_summaryCursor == null || _partialCount == 100) {
          emit(_partialCount);
          _summaryAt = _clock();
          _clearSummaryProgress();
          continueScan = false;
          break;
        }
        continueScan = true;
      }
    } on PostgrestException catch (error) {
      continueScan = false;
      if (_disposed || !_active() || revision != _summaryRevision) return;
      if (_rateLimited(error.code)) {
        _summaryPausedUntil = _clock().add(_summaryWindow);
      } else if (_summaryCursor != null && error.code == 'PT410') {
        _invalidateSummary();
        _summaryPausedUntil = _clock().add(_summaryFreshness);
      } else if (const {'42501', 'PT401', 'PT403'}.contains(error.code)) {
        _invalidateSummary();
        _summaryAt = _clock();
        _summaryDenied = true;
        emit(0);
      } else {
        _clearSummaryProgress();
      }
    } catch (_) {
      // Keep the last complete count and start the next check from the head.
      continueScan = false;
      if (revision == _summaryRevision) _clearSummaryProgress();
    } finally {
      _scanning = false;
      if (_listVisible) {
        pump();
      } else if (_canScan && !_summaryDenied) {
        if (revision != _summaryRevision) {
          pump();
        } else {
          final wait = _summaryDelay(_clock());
          final interval = continueScan
              ? const Duration(seconds: 1)
              : _summaryInterval;
          _schedule(wait > interval ? wait : interval);
        }
      }
    }
  }

  void _schedule(Duration delay) {
    _wake?.cancel();
    _wake = Timer(delay, pump);
  }

  static bool _rateLimited(String? code) =>
      const {'42901', 'PT429', '429'}.contains(code);

  @override
  Future<void> close() {
    _disposed = true;
    _wake?.cancel();
    _networkChanges?.removeListener(_networkChanged);
    _receipts.clear();
    return super.close();
  }
}

class _PageReceipt {
  _PageReceipt(this.id, this.unseen, this.expiresAt);

  final String id;
  final Set<FeedInboxItem> unseen;
  final DateTime expiresAt;
  int attempts = 0;
  DateTime? retryAt;
}
