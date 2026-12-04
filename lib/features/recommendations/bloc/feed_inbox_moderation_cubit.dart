import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:yap_chat/repositories/feed/feed.dart';

import 'feed_inbox_cubit.dart';

enum FeedModerationDetailsStatus {
  loading,
  retrying,
  ready,
  unavailable,
  failed,
}

typedef FeedModerationDetailsState = ({
  FeedModerationDetailsStatus status,
  FeedInboxModerationDetails? details,
  bool verified,
});

class FeedInboxModerationCubit extends Cubit<FeedModerationDetailsState> {
  FeedInboxModerationCubit({required this.inbox, required this.decisionId})
    : super((
        status: FeedModerationDetailsStatus.loading,
        details: null,
        verified: false,
      ));

  final FeedInboxCubit inbox;
  final String decisionId;
  Future<void>? _pending;

  bool get _active => !isClosed && inbox.active;

  Future<void> load({Duration minimumFeedback = Duration.zero}) {
    if (!_active) return Future.value();
    return _pending ??= _read(minimumFeedback)
        .whenComplete(() => _pending = null);
  }

  Future<void> _read(Duration minimumFeedback) async {
    final retrying = state.status == FeedModerationDetailsStatus.failed;
    if (retrying) {
      emit((
        status: FeedModerationDetailsStatus.retrying,
        details: null,
        verified: false,
      ));
    } else if (state.details == null) {
      final cached = await inbox.readCachedModeration(decisionId);
      if (!_active) return;
      if (cached != null) {
        emit((
          status: FeedModerationDetailsStatus.ready,
          details: cached,
          verified: false,
        ));
      }
    }
    final feedback = retrying && minimumFeedback > Duration.zero
        ? Future<void>.delayed(minimumFeedback)
        : null;
    final result = await _fetch();
    if (feedback != null) await feedback;
    if (_active &&
        (result.status != FeedModerationDetailsStatus.failed ||
            state.details == null)) {
      emit(result);
    }
  }

  Future<FeedModerationDetailsState> _fetch() async {
    const failed = (
      status: FeedModerationDetailsStatus.failed,
      details: null,
      verified: false,
    );
    if (inbox.networkAvailable?.call() == false) {
      return failed;
    }
    try {
      final details = await inbox.refreshModeration(decisionId);
      return (
        status: details == null
            ? FeedModerationDetailsStatus.unavailable
            : FeedModerationDetailsStatus.ready,
        details: details,
        verified: details != null,
      );
    } on PostgrestException catch (error) {
      if (error.code == 'PGRST202' && state.details == null) {
        return (
          status: FeedModerationDetailsStatus.unavailable,
          details: null,
          verified: false,
        );
      }
      return failed;
    } catch (_) {
      return failed;
    }
  }
}
