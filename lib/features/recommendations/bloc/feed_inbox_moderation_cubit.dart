import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:yap_chat/core/services/services.dart';
import 'package:yap_chat/repositories/feed/feed.dart';

enum FeedModerationDetailsStatus { loading, ready, unavailable, failed }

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

  Future<void> load() {
    if (!_active) return Future.value();
    return _pending ??= _read().whenComplete(() => _pending = null);
  }

  Future<void> _read() async {
    if (networkAvailable?.call() == false) {
      _show(FeedModerationDetailsStatus.failed);
      return;
    }
    _show(FeedModerationDetailsStatus.loading);
    try {
      final details = await repository.getInboxModeration(decisionId, account);
      _show(
        details == null
            ? FeedModerationDetailsStatus.unavailable
            : FeedModerationDetailsStatus.ready,
        details: details,
      );
    } on PostgrestException catch (error) {
      _show(
        const {'42501', 'PT401', 'PT403', 'PT404', 'PT410'}.contains(error.code)
            ? FeedModerationDetailsStatus.unavailable
            : FeedModerationDetailsStatus.failed,
      );
    } catch (_) {
      _show(FeedModerationDetailsStatus.failed);
    }
  }

  void _show(
    FeedModerationDetailsStatus status, {
    FeedInboxModerationDetails? details,
  }) {
    if (_active) emit((status: status, details: details));
  }
}
