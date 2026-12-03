import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:yap_chat/core/core.dart';
import 'package:yap_chat/features/profile/widgets/widgets.dart';
import 'package:yap_chat/features/recommendations/bloc/bloc.dart';
import 'package:yap_chat/repositories/feed/feed.dart';
import 'package:yap_chat/ui/ui.dart';

import 'feed_pagination_retry.dart';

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
      PrimaryHeaderGeometry.horizontalPadding,
      0,
      PrimaryHeaderGeometry.horizontalPadding,
      16 + MediaQuery.paddingOf(context).bottom,
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          header: true,
          child: Text(
            context.l10n.feedModerationTitle,
            style: context.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (notice case final notice?)
          BlocBuilder<FeedInboxModerationCubit, FeedModerationDetailsState>(
            builder: (context, state) => AnimatedSize(
              alignment: AlignmentDirectional.topCenter,
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              child: switch (state.status) {
                FeedModerationDetailsStatus.loading => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Center(child: feedPaginationIndicator()),
                ),
                FeedModerationDetailsStatus.ready => _Details(
                  details: state.details!,
                ),
                FeedModerationDetailsStatus.unavailable => _unavailable(
                  context,
                ),
                FeedModerationDetailsStatus.failed ||
                FeedModerationDetailsStatus.retrying => _RetryDetails(
                  notice: notice,
                  retrying:
                      state.status == FeedModerationDetailsStatus.retrying,
                ),
              },
            ),
          )
        else
          _unavailable(context),
      ],
    ),
  );

  Widget _unavailable(BuildContext context) =>
      Text(context.l10n.feedModerationUnavailable, style: _bodyStyle(context));
}

class _RetryDetails extends StatelessWidget {
  const _RetryDetails({required this.notice, required this.retrying});

  final FeedInboxItem notice;
  final bool retrying;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        notice.kind == FeedInboxKind.postModerated
            ? context.l10n.feedInboxPostModerated
            : context.l10n.feedInboxCommentModerated,
        style: _bodyStyle(context),
      ),
      Text(_date(context, notice.occurredAt), style: _metadataStyle(context)),
      const SizedBox(height: 8),
      Text(context.l10n.feedModerationFailed, style: _bodyStyle(context)),
      const SizedBox(height: 8),
      Align(
        child: FeedPaginationRetry(
          label: context.l10n.feedRetry,
          retrying: retrying,
          onPressed: () => context.read<FeedInboxModerationCubit>().load(
            minimumFeedback: PullRefresh.minimumFeedbackDuration,
          ),
        ),
      ),
    ],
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
          Text(excerpt, style: _bodyStyle(context)),
          const SizedBox(height: 12),
        ],
        for (final (label, value) in fields)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: _metadataStyle(context)),
                Text(value, style: _bodyStyle(context)),
              ],
            ),
          ),
      ],
    );
  }
}

TextStyle _bodyStyle(BuildContext context) =>
    (context.textTheme.bodyMedium ?? const TextStyle())
        .merge(AppTextStyles.feedPostBody)
        .copyWith(fontWeight: FontWeight.w600, height: 1.2);

TextStyle _metadataStyle(BuildContext context) =>
    AppTextStyles.metadata.copyWith(
      color: context.colorScheme.onSurfaceVariant,
      fontSize: context.textTheme.labelMedium?.fontSize,
      fontWeight: FontWeight.w500,
    );

String _date(BuildContext context, DateTime value) {
  final format = MaterialLocalizations.of(context);
  final local = value.toLocal();
  final time = format.formatTimeOfDay(
    TimeOfDay.fromDateTime(local),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
  return '${format.formatCompactDate(local)} · $time';
}
