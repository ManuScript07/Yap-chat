import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:yap_chat/core/services/services.dart';
import 'package:yap_chat/repositories/feed/feed.dart';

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
});

class FeedInboxModerationCubit extends Cubit<FeedModerationDetailsState> {
  FeedInboxModerationCubit({
    required this.repository,
    required this.decisionId,
    required this.account,
    required this.isCurrent,
    this.networkAvailable,
  }) : super((status: FeedModerationDetailsStatus.loading, details: null));

  final IFeedInboxModerationRepository repository;
  final String decisionId;
  final AccountSessionSnapshot account;
  final bool Function() isCurrent;
  final bool? Function()? networkAvailable;
  Future<void>? _pending;

  bool get _active => !isClosed && isCurrent();

  Future<void> load({Duration minimumFeedback = Duration.zero}) {
    if (!_active) return Future.value();
    return _pending ??= _read(minimumFeedback)
        .whenComplete(() => _pending = null);
  }

  Future<void> _read(Duration minimumFeedback) async {
    final retrying = state.status == FeedModerationDetailsStatus.failed;
    emit((
      status: retrying
          ? FeedModerationDetailsStatus.retrying
          : FeedModerationDetailsStatus.loading,
      details: null,
    ));
    final feedback = retrying && minimumFeedback > Duration.zero
        ? Future<void>.delayed(minimumFeedback)
        : null;
    final result = await _fetch();
    if (feedback != null) await feedback;
    if (_active) emit(result);
  }

  Future<FeedModerationDetailsState> _fetch() async {
    const failed = (status: FeedModerationDetailsStatus.failed, details: null);
    if (networkAvailable?.call() == false) {
      return failed;
    }
    try {
      final details = await repository.getInboxModeration(decisionId, account);
      return (
        status: details == null
            ? FeedModerationDetailsStatus.unavailable
            : FeedModerationDetailsStatus.ready,
        details: details,
      );
    } on PostgrestException catch (error) {
      if (const {
        '42501',
        'PT401',
        'PT403',
        'PT404',
        'PT410',
        'PGRST202',
      }.contains(error.code)) {
        return (status: FeedModerationDetailsStatus.unavailable, details: null);
      }
      return failed;
    } catch (_) {
      return failed;
    }
  }
}
