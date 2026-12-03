import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:yap_chat/core/core.dart';
import 'package:yap_chat/features/profile/widgets/widgets.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/repositories/feed/feed.dart';
import 'package:yap_chat/ui/ui.dart';

Future<void> showFeedInboxModeration(
  BuildContext context, {
  required IFeedInboxModerationRepository repository,
  required FeedInboxItem notice,
  required String decisionId,
  required AccountSessionController accounts,
  required FeedInboxCubit inbox,
}) async {
  final account = inbox.account;
  bool isCurrent() => inbox.active && accounts.isCurrent(account);

  await showProfileActionSheet<void>(
    context,
    builder: (_) => ValueListenableBuilder(
      valueListenable: accounts.generationChanges,
      builder: (context, _, _) => isCurrent()
          ? BlocProvider(
              create: (_) => FeedInboxModerationCubit(
                repository: repository,
                decisionId: decisionId,
                account: account,
                isCurrent: isCurrent,
                networkAvailable: inbox.networkAvailable,
              )..load(),
              child: _ModerationSheet(notice: notice),
            )
          : const _ModerationSheet(),
    ),
  );
}

class _ModerationSheet extends StatelessWidget {
  const _ModerationSheet({this.notice});

  final FeedInboxItem? notice;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      20,
      0,
      20,
      20 + MediaQuery.paddingOf(context).bottom,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          header: true,
          child: Text(
            context.l10n.feedModerationTitle,
            style: context.textTheme.titleLarge,
          ),
        ),
        const SizedBox(height: 16),
        if (notice case final notice?)
          BlocBuilder<FeedInboxModerationCubit, FeedModerationDetailsState>(
            builder: (context, state) => switch (state.status) {
              FeedModerationDetailsStatus.loading => const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Center(
                  child: PullRefreshIndicator(
                    opacity: 1,
                    progress: 1,
                    spinning: true,
                    size: 24,
                    strokeWidth: 3,
                  ),
                ),
              ),
              FeedModerationDetailsStatus.ready => _Details(
                details: state.details!,
              ),
              FeedModerationDetailsStatus.unavailable => Text(
                context.l10n.feedModerationUnavailable,
              ),
              FeedModerationDetailsStatus.failed => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    notice.kind == FeedInboxKind.postModerated
                        ? context.l10n.feedInboxPostModerated
                        : context.l10n.feedInboxCommentModerated,
                  ),
                  Text(
                    _date(context, notice.occurredAt),
                    style: context.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  Text(context.l10n.feedModerationFailed),
                  const SizedBox(height: 8),
                  Align(
                    child: RetryPillButton(
                      label: context.l10n.feedRetry,
                      onPressed: context.read<FeedInboxModerationCubit>().load,
                    ),
                  ),
                ],
              ),
            },
          )
        else
          Text(context.l10n.feedModerationUnavailable),
      ],
    ),
  );
}

class _Details extends StatelessWidget {
  const _Details({required this.details});

  final FeedInboxModerationDetails details;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final material = switch (details.material) {
      FeedModerationMaterial.post => l10n.feedModerationPost,
      FeedModerationMaterial.comment => l10n.feedModerationComment,
      FeedModerationMaterial.repost => l10n.feedModerationRepost,
      FeedModerationMaterial.quote => l10n.feedModerationQuote,
    };
    final state = switch (details.state) {
      FeedModerationState.hidden => l10n.feedModerationHidden,
      FeedModerationState.removed => l10n.feedModerationRemoved,
      FeedModerationState.restored => l10n.feedModerationRestored,
    };
    final reason = switch (details.reason) {
      FeedModerationReason.rulesViolation => l10n.feedModerationRulesViolation,
      FeedModerationReason.spam => l10n.feedModerationSpam,
      FeedModerationReason.harassment => l10n.feedModerationHarassment,
      FeedModerationReason.privacy => l10n.feedModerationPrivacy,
    };
    final fields = [
      (l10n.feedModerationMaterialLabel, material),
      (l10n.feedModerationStateLabel, state),
      (l10n.feedModerationReasonLabel, reason),
      if (details.publishedAt case final publishedAt?)
        (l10n.feedModerationPublishedAt, _date(context, publishedAt)),
      (l10n.feedModerationDecidedAt, _date(context, details.decidedAt)),
      if (details.photoCount case final count? when count > 0)
        (l10n.feedModerationPhotoCount, '$count'),
      (l10n.feedModerationMaterialId, details.materialId),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (details.excerpt case final excerpt?) ...[
          Text(excerpt, style: AppTextStyles.feedPostBody),
          const SizedBox(height: 16),
        ],
        for (final (label, value) in fields)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: context.textTheme.labelMedium?.copyWith(
                    color: context.colorScheme.onSurfaceVariant,
                  ),
                ),
                Text(value, style: context.textTheme.bodyMedium),
              ],
            ),
          ),
      ],
    );
  }
}

String _date(BuildContext context, DateTime value) {
  final format = MaterialLocalizations.of(context);
  final local = value.toLocal();
  final time = format.formatTimeOfDay(
    TimeOfDay.fromDateTime(local),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
  return '${format.formatCompactDate(local)} · $time';
}
